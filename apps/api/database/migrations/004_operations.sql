CREATE TABLE media_assets (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), owner_id uuid NOT NULL REFERENCES users, storage_key text NOT NULL UNIQUE,
 mime_type text NOT NULL CHECK(mime_type IN ('image/jpeg','image/png','image/webp','application/pdf')),
 byte_size bigint NOT NULL CHECK(byte_size>0), visibility text NOT NULL DEFAULT 'PRIVATE' CHECK(visibility IN ('PRIVATE','PUBLIC')),
 created_at timestamptz NOT NULL DEFAULT now(), CHECK(byte_size<=CASE WHEN mime_type='application/pdf' THEN 10485760 ELSE 5242880 END)
);
CREATE TABLE discipline_decisions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, season_player_id uuid NOT NULL,
 source_result_id uuid REFERENCES result_revisions, reason text NOT NULL,
 status text NOT NULL DEFAULT 'PROPOSED' CHECK(status IN ('PROPOSED','APPROVED','REJECTED','REVIEW_REQUIRED','REVOKED')),
 games integer CHECK(games>0), starts_at timestamptz, ends_at timestamptz, approver_id uuid REFERENCES users,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0),
 FOREIGN KEY(season_player_id,season_id) REFERENCES season_players(id,season_id), UNIQUE(id,season_id),
 CHECK((games IS NOT NULL) OR (starts_at IS NOT NULL AND ends_at IS NOT NULL AND starts_at<ends_at))
);
CREATE TABLE suspension_services (
 decision_id uuid NOT NULL, match_id uuid NOT NULL, season_id uuid NOT NULL,
 decision_version integer NOT NULL CHECK(decision_version>0), result_revision_id uuid NOT NULL,
 PRIMARY KEY(decision_id,match_id), FOREIGN KEY(decision_id,season_id) REFERENCES discipline_decisions(id,season_id),
 FOREIGN KEY(match_id,season_id) REFERENCES matches(id,season_id), FOREIGN KEY(result_revision_id,match_id) REFERENCES result_revisions(id,match_id)
);
CREATE TABLE appeals (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons,
 match_id uuid, discipline_id uuid, submitted_by uuid NOT NULL REFERENCES users,
 body text NOT NULL, status text NOT NULL DEFAULT 'OPEN' CHECK(status IN ('OPEN','IN_REVIEW','ACCEPTED','REJECTED','CLOSED')),
 deadline timestamptz, decision text, decided_by uuid REFERENCES users,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0),
 FOREIGN KEY(match_id,season_id) REFERENCES matches(id,season_id), FOREIGN KEY(discipline_id,season_id) REFERENCES discipline_decisions(id,season_id),
 CHECK(num_nonnulls(match_id,discipline_id)=1)
);
CREATE TABLE appeal_attachments (appeal_id uuid NOT NULL REFERENCES appeals, media_asset_id uuid NOT NULL REFERENCES media_assets, PRIMARY KEY(appeal_id,media_asset_id));
CREATE TABLE follows (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES users,
 competition_id uuid REFERENCES competitions, team_id uuid REFERENCES teams, created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(num_nonnulls(competition_id,team_id)=1), UNIQUE NULLS NOT DISTINCT(user_id,competition_id,team_id)
);
CREATE TABLE notifications (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES users, dedupe_key text NOT NULL,
 event_type text NOT NULL, target_type text NOT NULL, target_id uuid NOT NULL, payload jsonb NOT NULL,
 read_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(user_id,dedupe_key)
);
CREATE INDEX notifications_user_time_idx ON notifications(user_id,created_at DESC);
CREATE TABLE idempotency_records (
 actor_id uuid NOT NULL REFERENCES users, operation text NOT NULL, key uuid NOT NULL,
 request_hash text NOT NULL, response jsonb, response_status integer CHECK(response_status BETWEEN 100 AND 599),
 created_at timestamptz NOT NULL DEFAULT now(), expires_at timestamptz NOT NULL,
 PRIMARY KEY(actor_id,operation,key), CHECK(expires_at>created_at)
);
CREATE TABLE outbox_events (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), aggregate_type text NOT NULL, aggregate_id uuid NOT NULL,
 aggregate_version integer NOT NULL CHECK(aggregate_version>0), sequence bigint NOT NULL CHECK(sequence>0), event_type text NOT NULL,
 payload jsonb NOT NULL, visibility text NOT NULL CHECK(visibility IN ('PUBLIC','PRIVATE')),
 status text NOT NULL DEFAULT 'PENDING' CHECK(status IN ('PENDING','SENT','RETRY')),
 attempts integer NOT NULL DEFAULT 0 CHECK(attempts>=0), next_attempt_at timestamptz NOT NULL DEFAULT now(),
 occurred_at timestamptz NOT NULL DEFAULT now(), sent_at timestamptz,
 UNIQUE(aggregate_type,aggregate_id,sequence)
);
CREATE INDEX outbox_pending_idx ON outbox_events(next_attempt_at) WHERE status IN ('PENDING','RETRY');
CREATE TABLE audit_logs (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), actor_id uuid NOT NULL REFERENCES users, action text NOT NULL,
 object_type text NOT NULL, object_id uuid NOT NULL, before_data jsonb, after_data jsonb,
 reason text NOT NULL CHECK(length(btrim(reason))>0), occurred_at timestamptz NOT NULL DEFAULT now(), request_id uuid NOT NULL
);
CREATE INDEX audit_object_time_idx ON audit_logs(object_type,object_id,occurred_at);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON audit_logs FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON audit_logs FOR EACH STATEMENT EXECUTE FUNCTION immutable_row();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON result_revisions FOR EACH STATEMENT EXECUTE FUNCTION immutable_row();
CREATE TABLE optimization_jobs (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, created_by uuid NOT NULL REFERENCES users,
 input_snapshot jsonb NOT NULL, input_hash text NOT NULL, model_version text NOT NULL, seed integer NOT NULL,
 time_limit_seconds integer NOT NULL DEFAULT 60 CHECK(time_limit_seconds>0), weights jsonb NOT NULL,
 status text NOT NULL DEFAULT 'QUEUED' CHECK(status IN ('QUEUED','RUNNING','OPTIMAL','FEASIBLE','INFEASIBLE','UNKNOWN','MODEL_INVALID','STALE','FAILED')),
 created_at timestamptz NOT NULL DEFAULT now(), finished_at timestamptz
);
CREATE TABLE optimization_candidates (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), job_id uuid NOT NULL REFERENCES optimization_jobs,
 candidate_no integer NOT NULL CHECK(candidate_no>0), schedule jsonb NOT NULL, objective double precision,
 best_bound double precision, runtime_ms bigint NOT NULL CHECK(runtime_ms>=0), hard_violations integer NOT NULL CHECK(hard_violations>=0),
 validated_at timestamptz, UNIQUE(job_id,candidate_no)
);
CREATE TRIGGER version_stamp BEFORE UPDATE ON discipline_decisions FOR EACH ROW EXECUTE FUNCTION touch_version();
CREATE TRIGGER version_stamp BEFORE UPDATE ON appeals FOR EACH ROW EXECUTE FUNCTION touch_version();
-- Index FK lookup paths; PostgreSQL does not create child FK indexes automatically.
DO $$ DECLARE r record; BEGIN
 FOR r IN SELECT c.conrelid::regclass AS tbl,c.conname,
 string_agg(quote_ident(a.attname),',' ORDER BY keys.ord) AS cols
 FROM pg_constraint c CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY keys(attnum,ord)
 JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=keys.attnum
 WHERE c.contype='f' AND c.connamespace='public'::regnamespace GROUP BY c.conrelid,c.conname
 LOOP EXECUTE format('CREATE INDEX %I ON %s (%s)',r.conname||'_lookup',r.tbl,r.cols); END LOOP;
END $$;
