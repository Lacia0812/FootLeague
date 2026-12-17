ALTER TABLE teams ADD COLUMN staff jsonb NOT NULL DEFAULT '[]' CHECK(jsonb_typeof(staff)='array' AND jsonb_array_length(staff)<=20);
ALTER TABLE teams ADD COLUMN logo_media_id uuid REFERENCES media_assets;
ALTER TABLE registrations ADD COLUMN draft_roster jsonb NOT NULL DEFAULT '[]' CHECK(jsonb_typeof(draft_roster)='array');
ALTER TABLE registrations ADD COLUMN submission_version integer NOT NULL DEFAULT 0 CHECK(submission_version>=0);
ALTER TABLE registrations ADD COLUMN exception_reason text CHECK(exception_reason IS NULL OR length(btrim(exception_reason))>=5);
ALTER TABLE registrations ADD COLUMN exception_by uuid REFERENCES users;
CREATE UNIQUE INDEX team_memberships_active_unique ON team_memberships(team_id,player_id) WHERE ends_at IS NULL;

-- Suspected same-person pairs wait for an organizer decision before either registration can be approved.
CREATE TABLE identity_reviews (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons,
 player_a uuid NOT NULL REFERENCES players, player_b uuid NOT NULL REFERENCES players,
 status text NOT NULL DEFAULT 'PENDING' CHECK(status IN ('PENDING','SAME','DIFFERENT')),
 evidence text NOT NULL, reason text, decided_by uuid REFERENCES users, decided_at timestamptz,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(player_a<player_b), UNIQUE(season_id,player_a,player_b),
 CHECK((status='PENDING')=(decided_by IS NULL) AND (status='PENDING' OR length(btrim(coalesce(reason,'')))>=5))
);
CREATE INDEX identity_reviews_pending_idx ON identity_reviews(season_id) WHERE status='PENDING';

-- Submitted roster snapshots and approved season rosters never change underneath a reviewer.
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON registration_items FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE FUNCTION guard_registration_lock() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF OLD.locked_at IS NOT NULL THEN RAISE EXCEPTION 'REGISTRATION_LOCKED' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER registration_lock_guard BEFORE UPDATE ON registrations FOR EACH ROW EXECUTE FUNCTION guard_registration_lock();
CREATE FUNCTION guard_season_roster() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_TABLE_NAME='season_teams' THEN
  IF NEW.snapshot IS DISTINCT FROM OLD.snapshot OR NEW.team_id<>OLD.team_id OR NEW.season_id<>OLD.season_id OR NEW.registration_id IS DISTINCT FROM OLD.registration_id
     OR (OLD.locked_at IS NOT NULL AND NEW.locked_at IS DISTINCT FROM OLD.locked_at) THEN RAISE EXCEPTION 'ROSTER_LOCKED' USING ERRCODE='23514'; END IF;
 ELSE
  IF NEW.snapshot IS DISTINCT FROM OLD.snapshot OR NEW.player_id<>OLD.player_id OR NEW.season_team_id<>OLD.season_team_id OR NEW.shirt_no<>OLD.shirt_no THEN RAISE EXCEPTION 'ROSTER_LOCKED' USING ERRCODE='23514'; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER roster_guard BEFORE UPDATE ON season_teams FOR EACH ROW EXECUTE FUNCTION guard_season_roster();
CREATE TRIGGER roster_guard BEFORE UPDATE ON season_players FOR EACH ROW EXECUTE FUNCTION guard_season_roster();
CREATE FUNCTION no_roster_delete() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'ROSTER_LOCKED' USING ERRCODE='23514'; END $$;
CREATE TRIGGER roster_no_delete BEFORE DELETE ON season_players FOR EACH ROW EXECUTE FUNCTION no_roster_delete();
CREATE TRIGGER roster_no_delete BEFORE DELETE ON season_teams FOR EACH ROW EXECUTE FUNCTION no_roster_delete();
