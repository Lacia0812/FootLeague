CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE FUNCTION touch_version() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN NEW.updated_at=clock_timestamp(); NEW.version=OLD.version+1; RETURN NEW; END $$;

CREATE TABLE users (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), email_normalized text NOT NULL UNIQUE,
 display_name text NOT NULL, password_hash text, status text NOT NULL DEFAULT 'PENDING'
 CHECK (status IN ('PENDING','ACTIVE','LOCKED','ANONYMIZED')),
 synthetic boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0),
 CHECK(email_normalized=lower(btrim(email_normalized)) AND length(email_normalized) BETWEEN 3 AND 254),
 CHECK(length(display_name) BETWEEN 2 AND 100)
);
CREATE TABLE auth_sessions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES users,
 refresh_hash text NOT NULL UNIQUE, device_label text NOT NULL, expires_at timestamptz NOT NULL,
 revoked_at timestamptz, created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(expires_at>created_at)
);
CREATE INDEX auth_sessions_user_idx ON auth_sessions(user_id);
CREATE TABLE organizations (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL, synthetic boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0)
);
CREATE TABLE competitions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL REFERENCES organizations,
 name text NOT NULL, slug text NOT NULL UNIQUE, description text,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0),
 UNIQUE(id,organization_id)
);
CREATE TABLE seasons (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), competition_id uuid NOT NULL, organization_id uuid NOT NULL REFERENCES organizations,
 name text NOT NULL, slug text NOT NULL UNIQUE, format text NOT NULL CHECK(format IN ('LEAGUE','GROUP_KNOCKOUT','KNOCKOUT')),
 timezone text NOT NULL DEFAULT 'Asia/Ho_Chi_Minh', start_at timestamptz NOT NULL, end_at timestamptz NOT NULL,
 registration_deadline timestamptz NOT NULL, status text NOT NULL DEFAULT 'DRAFT'
 CHECK(status IN ('DRAFT','REGISTRATION_OPEN','REGISTRATION_LOCKED','SCHEDULED','ONGOING','COMPLETED','ARCHIVED','CANCELLED')),
 is_public boolean NOT NULL DEFAULT false, published_revision integer NOT NULL DEFAULT 0 CHECK(published_revision>=0),
 synthetic boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0),
 FOREIGN KEY(competition_id,organization_id) REFERENCES competitions(id,organization_id),
 CHECK(start_at<end_at AND registration_deadline<=start_at)
);
CREATE INDEX seasons_status_start_idx ON seasons(status,start_at);
CREATE TABLE rule_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons,
 version_no integer NOT NULL CHECK(version_no>0), rules_json jsonb NOT NULL CHECK(jsonb_typeof(rules_json)='object'),
 effective_at timestamptz, locked_at timestamptz, checksum text NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(season_id,version_no), UNIQUE(id,season_id)
);
CREATE TABLE teams (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), name text NOT NULL, search_name text NOT NULL,
 locality text, kit_description text, synthetic boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0)
);
CREATE TABLE team_private_contacts (
 team_id uuid PRIMARY KEY REFERENCES teams, email text, phone text, internal_notes text
);
CREATE TABLE team_managers (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), team_id uuid NOT NULL REFERENCES teams, user_id uuid NOT NULL REFERENCES users,
 starts_at timestamptz NOT NULL DEFAULT now(), ends_at timestamptz, CHECK(ends_at IS NULL OR starts_at<ends_at)
);
CREATE UNIQUE INDEX team_managers_active_unique ON team_managers(team_id,user_id) WHERE ends_at IS NULL;
CREATE TABLE players (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid REFERENCES users, display_name text NOT NULL,
 search_name text NOT NULL, position text, synthetic boolean NOT NULL DEFAULT false,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0)
);
CREATE TABLE player_private_profiles (
 player_id uuid PRIMARY KEY REFERENCES players, birth_date date, email text, phone text, internal_notes text
);
CREATE TABLE team_memberships (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), team_id uuid NOT NULL REFERENCES teams, player_id uuid NOT NULL REFERENCES players,
 starts_at timestamptz NOT NULL, ends_at timestamptz, CHECK(ends_at IS NULL OR starts_at<ends_at)
);
CREATE TABLE registrations (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, team_id uuid NOT NULL REFERENCES teams,
 submitted_by uuid NOT NULL REFERENCES users, decided_by uuid REFERENCES users, reason text,
 status text NOT NULL DEFAULT 'DRAFT' CHECK(status IN ('DRAFT','SUBMITTED','NEEDS_UPDATE','APPROVED','REJECTED','WITHDRAWN')),
 submitted_at timestamptz, locked_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0),
 UNIQUE(season_id,team_id), UNIQUE(id,season_id,team_id), CHECK(status NOT IN ('REJECTED','NEEDS_UPDATE') OR length(btrim(reason))>0 AND reason IS NOT NULL)
);
CREATE TABLE registration_items (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), registration_id uuid NOT NULL REFERENCES registrations,
 player_id uuid NOT NULL REFERENCES players, submission_version integer NOT NULL CHECK(submission_version>0),
 shirt_no integer NOT NULL CHECK(shirt_no BETWEEN 1 AND 99), snapshot jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(registration_id,submission_version,player_id), UNIQUE(registration_id,submission_version,shirt_no)
);
CREATE TABLE season_teams (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, team_id uuid NOT NULL REFERENCES teams,
 registration_id uuid, snapshot jsonb NOT NULL, locked_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(), UNIQUE(season_id,team_id), UNIQUE(id,season_id),
 FOREIGN KEY(registration_id,season_id,team_id) REFERENCES registrations(id,season_id,team_id)
);
CREATE TABLE season_players (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons,
 season_team_id uuid NOT NULL, player_id uuid NOT NULL REFERENCES players,
 shirt_no integer NOT NULL CHECK(shirt_no BETWEEN 1 AND 99), position text,
 eligibility_status text NOT NULL DEFAULT 'APPROVED' CHECK(eligibility_status IN ('APPROVED','SUSPENDED','WITHDRAWN')),
 snapshot jsonb NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
 FOREIGN KEY(season_team_id,season_id) REFERENCES season_teams(id,season_id),
 UNIQUE(season_id,player_id), UNIQUE(season_team_id,shirt_no), UNIQUE(id,season_team_id), UNIQUE(id,season_id)
);
CREATE VIEW public_players AS SELECT id,display_name,position FROM players;
CREATE VIEW public_teams AS SELECT id,name,locality,kit_description FROM teams;

DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['users','organizations','competitions','seasons','teams','players','registrations'] LOOP
 EXECUTE format('CREATE TRIGGER version_stamp BEFORE UPDATE ON %I FOR EACH ROW EXECUTE FUNCTION touch_version()',t);
 END LOOP;
END $$;
