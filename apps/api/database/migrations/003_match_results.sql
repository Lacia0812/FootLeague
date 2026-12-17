CREATE TABLE lineup_revisions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), match_id uuid NOT NULL, season_team_id uuid NOT NULL,
 version_no integer NOT NULL CHECK(version_no>0), submitted_at timestamptz, locked_at timestamptz,
 created_by uuid NOT NULL REFERENCES users, created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(match_id,season_team_id) REFERENCES match_slots(match_id,resolved_team_id),
 UNIQUE(match_id,season_team_id,version_no), UNIQUE(id,season_team_id)
);
CREATE TABLE lineup_entries (
 lineup_revision_id uuid NOT NULL, season_team_id uuid NOT NULL, season_player_id uuid NOT NULL,
 starter boolean NOT NULL, captain boolean NOT NULL DEFAULT false, goalkeeper boolean NOT NULL DEFAULT false,
 formation_position text, PRIMARY KEY(lineup_revision_id,season_player_id),
 FOREIGN KEY(lineup_revision_id,season_team_id) REFERENCES lineup_revisions(id,season_team_id),
 FOREIGN KEY(season_player_id,season_team_id) REFERENCES season_players(id,season_team_id)
);
CREATE UNIQUE INDEX lineup_one_captain ON lineup_entries(lineup_revision_id) WHERE captain;
CREATE TABLE match_events (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), match_id uuid NOT NULL REFERENCES matches,
 client_event_id uuid NOT NULL, sequence bigint NOT NULL CHECK(sequence>0),
 type text NOT NULL CHECK(type IN ('GOAL','OWN_GOAL','ASSIST','YELLOW_CARD','RED_CARD','SUBSTITUTION')),
 season_team_id uuid NOT NULL, season_player_id uuid NOT NULL, related_player_id uuid,
 period text NOT NULL CHECK(period IN ('FIRST_HALF','SECOND_HALF','EXTRA_TIME_1','EXTRA_TIME_2')),
 minute integer NOT NULL CHECK(minute>=0), added_minute integer NOT NULL DEFAULT 0 CHECK(added_minute>=0),
 occurred_at timestamptz NOT NULL, recorded_by uuid NOT NULL REFERENCES users, created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(match_id,client_event_id), UNIQUE(match_id,sequence), UNIQUE(id,match_id),
 FOREIGN KEY(match_id,season_team_id) REFERENCES match_slots(match_id,resolved_team_id),
 FOREIGN KEY(season_player_id,season_team_id) REFERENCES season_players(id,season_team_id),
 FOREIGN KEY(related_player_id,season_team_id) REFERENCES season_players(id,season_team_id),
 CHECK(related_player_id IS NULL OR related_player_id<>season_player_id)
);
CREATE TABLE event_revisions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), event_id uuid NOT NULL REFERENCES match_events,
 revision_no integer NOT NULL CHECK(revision_no>0), action text NOT NULL CHECK(action IN ('CORRECT','VOID')),
 payload jsonb NOT NULL, reason text NOT NULL CHECK(length(btrim(reason))>0), actor_id uuid NOT NULL REFERENCES users,
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(event_id,revision_no)
);
CREATE TABLE shootout_kicks (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), match_id uuid NOT NULL REFERENCES matches,
 order_no integer NOT NULL CHECK(order_no>0), season_team_id uuid NOT NULL, season_player_id uuid NOT NULL,
 outcome text NOT NULL CHECK(outcome IN ('SCORED','MISSED')), revision integer NOT NULL CHECK(revision>0),
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(match_id,order_no,revision),
 FOREIGN KEY(match_id,season_team_id) REFERENCES match_slots(match_id,resolved_team_id),
 FOREIGN KEY(season_player_id,season_team_id) REFERENCES season_players(id,season_team_id)
);
CREATE TABLE match_reports (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), match_id uuid NOT NULL REFERENCES matches,
 version_no integer NOT NULL CHECK(version_no>0), submitted_by uuid NOT NULL REFERENCES users,
 body jsonb NOT NULL, event_revision_hash text NOT NULL, status text NOT NULL DEFAULT 'SUBMITTED' CHECK(status IN ('SUBMITTED','RETURNED','APPROVED')),
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(match_id,version_no), UNIQUE(id,match_id)
);
CREATE TABLE season_revisions (
 season_id uuid NOT NULL REFERENCES seasons, revision_no integer NOT NULL CHECK(revision_no>=0),
 created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(season_id,revision_no)
);
INSERT INTO season_revisions(season_id,revision_no) SELECT id,published_revision FROM seasons;
CREATE FUNCTION initialize_season_revision() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN INSERT INTO season_revisions(season_id,revision_no) VALUES(NEW.id,0); RETURN NEW; END $$;
CREATE TRIGGER season_revision_zero AFTER INSERT ON seasons FOR EACH ROW EXECUTE FUNCTION initialize_season_revision();
ALTER TABLE seasons ADD CONSTRAINT published_revision_fk FOREIGN KEY(id,published_revision) REFERENCES season_revisions(season_id,revision_no) DEFERRABLE INITIALLY DEFERRED;
CREATE TABLE result_revisions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), match_id uuid NOT NULL, season_id uuid NOT NULL,
 version_no integer NOT NULL CHECK(version_no>0), report_id uuid NOT NULL,
 regular_home integer NOT NULL CHECK(regular_home>=0), regular_away integer NOT NULL CHECK(regular_away>=0),
 extra_home integer NOT NULL DEFAULT 0 CHECK(extra_home>=0), extra_away integer NOT NULL DEFAULT 0 CHECK(extra_away>=0),
 shootout_home integer CHECK(shootout_home>=0), shootout_away integer CHECK(shootout_away>=0),
 decision_home integer CHECK(decision_home>=0), decision_away integer CHECK(decision_away>=0),
 outcome_type text NOT NULL CHECK(outcome_type IN ('PLAYED','ADMINISTRATIVE')),
 winner_id uuid, source_event_revision text NOT NULL, approver_id uuid NOT NULL REFERENCES users,
 reason text NOT NULL CHECK(length(btrim(reason))>0), published_revision integer NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(match_id,version_no), UNIQUE(id,match_id),
 FOREIGN KEY(match_id,season_id) REFERENCES matches(id,season_id),
 FOREIGN KEY(report_id,match_id) REFERENCES match_reports(id,match_id),
 FOREIGN KEY(match_id,winner_id) REFERENCES match_slots(match_id,resolved_team_id),
 FOREIGN KEY(season_id,published_revision) REFERENCES season_revisions(season_id,revision_no),
 CHECK((shootout_home IS NULL)=(shootout_away IS NULL)), CHECK((decision_home IS NULL)=(decision_away IS NULL)),
 CHECK(outcome_type<>'ADMINISTRATIVE' OR decision_home IS NOT NULL)
);
ALTER TABLE matches ADD FOREIGN KEY(confirmed_revision_id,id) REFERENCES result_revisions(id,match_id);
CREATE TABLE standings_snapshots (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL, stage_id uuid NOT NULL, group_id uuid,
 published_revision integer NOT NULL, season_team_id uuid NOT NULL,
 played integer NOT NULL CHECK(played>=0), won integer NOT NULL CHECK(won>=0), drawn integer NOT NULL CHECK(drawn>=0), lost integer NOT NULL CHECK(lost>=0),
 goals_for integer NOT NULL CHECK(goals_for>=0), goals_against integer NOT NULL CHECK(goals_against>=0),
 points integer NOT NULL, point_adjustment integer NOT NULL DEFAULT 0, ranking integer CHECK(ranking>0), criteria jsonb NOT NULL,
 CHECK(played=won+drawn+lost), FOREIGN KEY(season_id,published_revision) REFERENCES season_revisions,
 FOREIGN KEY(stage_id,season_id) REFERENCES stages(id,season_id),
 FOREIGN KEY(group_id,stage_id,season_id) REFERENCES groups(id,stage_id,season_id),
 FOREIGN KEY(season_team_id,season_id) REFERENCES season_teams(id,season_id),
 UNIQUE NULLS NOT DISTINCT(season_id,stage_id,group_id,published_revision,season_team_id)
);
CREATE TABLE player_stats_snapshots (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL, published_revision integer NOT NULL,
 season_player_id uuid NOT NULL, played integer NOT NULL CHECK(played>=0), goals integer NOT NULL CHECK(goals>=0), assists integer NOT NULL CHECK(assists>=0),
 yellow_cards integer NOT NULL CHECK(yellow_cards>=0), red_cards integer NOT NULL CHECK(red_cards>=0),
 FOREIGN KEY(season_id,published_revision) REFERENCES season_revisions,
 FOREIGN KEY(season_player_id,season_id) REFERENCES season_players(id,season_id), UNIQUE(season_id,published_revision,season_player_id)
);
CREATE VIEW official_standings AS SELECT ss.* FROM standings_snapshots ss JOIN seasons s ON s.id=ss.season_id AND s.published_revision=ss.published_revision WHERE s.is_public;
CREATE VIEW official_player_stats AS SELECT ps.* FROM player_stats_snapshots ps JOIN seasons s ON s.id=ps.season_id AND s.published_revision=ps.published_revision WHERE s.is_public;
CREATE TABLE bracket_edges (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons,
 source_match_id uuid, source_group_id uuid REFERENCES groups, source_rank integer CHECK(source_rank>0),
 target_match_id uuid NOT NULL, target_slot text NOT NULL CHECK(target_slot IN ('HOME','AWAY')), resolution_revision integer,
 FOREIGN KEY(source_match_id,season_id) REFERENCES matches(id,season_id), FOREIGN KEY(target_match_id,season_id) REFERENCES matches(id,season_id),
 FOREIGN KEY(target_match_id,target_slot) REFERENCES match_slots(match_id,side), UNIQUE(target_match_id,target_slot),
 CHECK(num_nonnulls(source_match_id,source_group_id)=1), CHECK((source_group_id IS NULL)=(source_rank IS NULL)),
 CHECK(source_match_id IS NULL OR source_match_id<>target_match_id)
);
-- Service must lock season first when modifying a graph; this also serializes DB writes.
CREATE FUNCTION prevent_bracket_cycle() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 PERFORM 1 FROM seasons WHERE id=NEW.season_id FOR UPDATE;
 IF NEW.source_match_id IS NOT NULL AND EXISTS(
 WITH RECURSIVE downstream(id) AS (
 SELECT NEW.target_match_id UNION SELECT e.target_match_id FROM bracket_edges e JOIN downstream d ON e.source_match_id=d.id WHERE e.id<>NEW.id
 ) SELECT 1 FROM downstream WHERE id=NEW.source_match_id) THEN
 RAISE EXCEPTION 'BRACKET_CYCLE' USING ERRCODE='23514'; END IF;
 RETURN NEW; END $$;
CREATE TRIGGER bracket_acyclic BEFORE INSERT OR UPDATE ON bracket_edges FOR EACH ROW EXECUTE FUNCTION prevent_bracket_cycle();

CREATE FUNCTION immutable_row() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'IMMUTABLE_RECORD' USING ERRCODE='23514'; END $$;
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['result_revisions','event_revisions','season_revisions','standings_snapshots','player_stats_snapshots'] LOOP
 EXECUTE format('CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON %I FOR EACH ROW EXECUTE FUNCTION immutable_row()',t);
 END LOOP;
END $$;
CREATE FUNCTION protect_locked_rule() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN IF OLD.locked_at IS NOT NULL THEN RAISE EXCEPTION 'RULE_LOCKED' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW; END $$;
CREATE TRIGGER locked_rule BEFORE UPDATE OR DELETE ON rule_versions FOR EACH ROW EXECUTE FUNCTION protect_locked_rule();
CREATE FUNCTION protect_schedule_version() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN IF OLD.published_at IS NOT NULL THEN RAISE EXCEPTION 'SCHEDULE_IMMUTABLE' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW; END $$;
CREATE TRIGGER published_schedule BEFORE UPDATE OR DELETE ON schedule_versions FOR EACH ROW EXECUTE FUNCTION protect_schedule_version();
CREATE FUNCTION protect_schedule_assignment() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE old_id uuid; new_id uuid; BEGIN
 IF TG_OP<>'INSERT' THEN old_id=OLD.schedule_version_id; END IF;
 IF TG_OP<>'DELETE' THEN new_id=NEW.schedule_version_id; END IF;
 PERFORM 1 FROM schedule_versions WHERE id IN (old_id,new_id) ORDER BY id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM schedule_versions WHERE id IN (old_id,new_id) AND published_at IS NOT NULL) THEN
 RAISE EXCEPTION 'SCHEDULE_IMMUTABLE' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW; END $$;
CREATE TRIGGER published_assignment BEFORE INSERT OR UPDATE OR DELETE ON schedule_assignments FOR EACH ROW EXECUTE FUNCTION protect_schedule_assignment();
