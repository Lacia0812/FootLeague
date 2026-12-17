-- P18c (EX-06, EX-07): friendly matchmaking and award voting.
-- Friendly matches live ONLY in friendly_* tables: no column or foreign key points at matches/standings/stats, so they cannot reach official results.

-- ========== EX-06: friendly matchmaking ==========
CREATE TABLE friendly_invitations (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), team_id uuid NOT NULL REFERENCES teams, created_by uuid NOT NULL REFERENCES users,
 area text NOT NULL CHECK(char_length(btrim(area)) BETWEEN 2 AND 80),
 level text NOT NULL CHECK(level IN ('CASUAL','INTERMEDIATE','ADVANCED')),
 window_start date NOT NULL, window_end date NOT NULL,
 notes text CHECK(notes IS NULL OR char_length(notes)<=500),
 contact_name text NOT NULL CHECK(char_length(btrim(contact_name)) BETWEEN 2 AND 100),
 contact_phone text NOT NULL CHECK(contact_phone ~ '^[0-9+() .-]{8,20}$'),
 contact_shared boolean NOT NULL DEFAULT false, -- owner's explicit consent, given only when accepting a request
 status text NOT NULL DEFAULT 'OPEN' CHECK(status IN ('OPEN','MATCHED','CANCELLED','EXPIRED')),
 matched_request_id uuid, close_reason text CHECK(close_reason IS NULL OR char_length(close_reason)<=300),
 version integer NOT NULL DEFAULT 1 CHECK(version>0), created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(window_start<=window_end AND window_end-window_start<=60),
 CHECK((status='MATCHED')=(matched_request_id IS NOT NULL)),
 UNIQUE(id,team_id)
);
CREATE INDEX friendly_invitations_open_idx ON friendly_invitations(window_end,created_at DESC) WHERE status='OPEN';
CREATE INDEX friendly_invitations_team_idx ON friendly_invitations(team_id,created_at DESC);

CREATE TABLE friendly_requests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), invitation_id uuid NOT NULL, invitation_team_id uuid NOT NULL,
 team_id uuid NOT NULL REFERENCES teams, requested_by uuid NOT NULL REFERENCES users,
 proposed_date date NOT NULL, message text CHECK(message IS NULL OR char_length(message)<=300),
 contact_name text NOT NULL CHECK(char_length(btrim(contact_name)) BETWEEN 2 AND 100),
 contact_phone text NOT NULL CHECK(contact_phone ~ '^[0-9+() .-]{8,20}$'),
 share_contact boolean NOT NULL DEFAULT false, -- requester's consent: contact is revealed to the owner only if this request is accepted
 status text NOT NULL DEFAULT 'PENDING' CHECK(status IN ('PENDING','ACCEPTED','DECLINED','WITHDRAWN','EXPIRED')),
 decided_by uuid REFERENCES users, decided_at timestamptz, decision_note text CHECK(decision_note IS NULL OR char_length(decision_note)<=300),
 version integer NOT NULL DEFAULT 1 CHECK(version>0), created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(invitation_id,invitation_team_id) REFERENCES friendly_invitations(id,team_id),
 CHECK(team_id<>invitation_team_id), -- a team can never request its own invitation
 UNIQUE(invitation_id,team_id), UNIQUE(id,invitation_id)
);
CREATE UNIQUE INDEX friendly_one_accepted ON friendly_requests(invitation_id) WHERE status='ACCEPTED'; -- exactly one winner per invitation, enforced by the database
CREATE INDEX friendly_requests_team_idx ON friendly_requests(team_id,created_at DESC);
ALTER TABLE friendly_invitations ADD FOREIGN KEY(matched_request_id,id) REFERENCES friendly_requests(id,invitation_id);

CREATE TABLE friendly_matches (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 invitation_id uuid NOT NULL UNIQUE REFERENCES friendly_invitations, request_id uuid NOT NULL UNIQUE REFERENCES friendly_requests,
 host_team_id uuid NOT NULL REFERENCES teams, guest_team_id uuid NOT NULL REFERENCES teams,
 scheduled_on date NOT NULL, area text NOT NULL, level text NOT NULL,
 host_contact_shared boolean NOT NULL, guest_contact_shared boolean NOT NULL,
 official boolean NOT NULL DEFAULT false CHECK(official=false), -- friendly results never count toward standings or stats
 created_at timestamptz NOT NULL DEFAULT now(), CHECK(host_team_id<>guest_team_id)
);
CREATE INDEX friendly_matches_host_idx ON friendly_matches(host_team_id,scheduled_on);
CREATE INDEX friendly_matches_guest_idx ON friendly_matches(guest_team_id,scheduled_on);
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['friendly_invitations','friendly_requests'] LOOP
  EXECUTE format('CREATE TRIGGER version_stamp BEFORE UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION touch_version()',t);
 END LOOP;
END $$;

-- ========== EX-07: award voting (advisory) ==========
CREATE TABLE award_polls (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, created_by uuid NOT NULL REFERENCES users,
 title text NOT NULL CHECK(char_length(btrim(title)) BETWEEN 3 AND 120), description text CHECK(description IS NULL OR char_length(description)<=500),
 category text NOT NULL CHECK(char_length(btrim(category)) BETWEEN 2 AND 60),
 candidate_type text NOT NULL CHECK(candidate_type IN ('PLAYER','TEAM')),
 status text NOT NULL DEFAULT 'OPEN' CHECK(status IN ('OPEN','CLOSED','CANCELLED')),
 results_visibility text NOT NULL DEFAULT 'AFTER_CLOSE' CHECK(results_visibility IN ('AFTER_CLOSE','LIVE')),
 closes_at timestamptz NOT NULL, closed_at timestamptz, close_reason text CHECK(close_reason IS NULL OR char_length(close_reason)<=300),
 version integer NOT NULL DEFAULT 1 CHECK(version>0), created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(closes_at>created_at), CHECK((status='OPEN')=(closed_at IS NULL)),
 UNIQUE(id,season_id)
);
CREATE INDEX award_polls_season_idx ON award_polls(season_id,created_at DESC);
CREATE TRIGGER version_stamp BEFORE UPDATE ON award_polls FOR EACH ROW EXECUTE FUNCTION touch_version();

CREATE TABLE award_poll_candidates (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), poll_id uuid NOT NULL, season_id uuid NOT NULL,
 season_player_id uuid, season_team_id uuid, label text NOT NULL CHECK(char_length(label) BETWEEN 1 AND 200),
 FOREIGN KEY(poll_id,season_id) REFERENCES award_polls(id,season_id),
 FOREIGN KEY(season_player_id,season_id) REFERENCES season_players(id,season_id),
 FOREIGN KEY(season_team_id,season_id) REFERENCES season_teams(id,season_id),
 CHECK(num_nonnulls(season_player_id,season_team_id)=1), UNIQUE(id,poll_id)
);
CREATE UNIQUE INDEX award_candidate_player_unique ON award_poll_candidates(poll_id,season_player_id) WHERE season_player_id IS NOT NULL;
CREATE UNIQUE INDEX award_candidate_team_unique ON award_poll_candidates(poll_id,season_team_id) WHERE season_team_id IS NOT NULL;

-- One ballot per account per poll: the UNIQUE constraint is the guarantee; the service adds idempotent replay on top. Ballots are final (immutable).
CREATE TABLE award_ballots (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), poll_id uuid NOT NULL, voter_id uuid NOT NULL REFERENCES users, candidate_id uuid NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(candidate_id,poll_id) REFERENCES award_poll_candidates(id,poll_id), FOREIGN KEY(poll_id) REFERENCES award_polls(id),
 UNIQUE(poll_id,voter_id)
);
CREATE INDEX award_ballots_tally_idx ON award_ballots(poll_id,candidate_id);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON award_ballots FOR EACH ROW EXECUTE FUNCTION immutable_row();

-- Aggregate log: lifecycle events with totals only, never a voter -> candidate pair.
CREATE TABLE award_poll_log (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), poll_id uuid NOT NULL REFERENCES award_polls, event text NOT NULL CHECK(event IN ('CREATED','CLOSED','CANCELLED','DEADLINE_REACHED')),
 actor_id uuid REFERENCES users, aggregate jsonb NOT NULL DEFAULT '{}'::jsonb, occurred_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX award_log_terminal_once ON award_poll_log(poll_id) WHERE event IN ('CLOSED','CANCELLED','DEADLINE_REACHED');
CREATE INDEX award_log_poll_idx ON award_poll_log(poll_id,occurred_at);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON award_poll_log FOR EACH ROW EXECUTE FUNCTION immutable_row();
