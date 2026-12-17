CREATE TABLE stages (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, rule_version_id uuid NOT NULL,
 name text NOT NULL, kind text NOT NULL CHECK(kind IN ('LEAGUE','GROUP','KNOCKOUT')), position integer NOT NULL CHECK(position>=0),
 FOREIGN KEY(rule_version_id,season_id) REFERENCES rule_versions(id,season_id), UNIQUE(id,season_id), UNIQUE(season_id,position)
);
CREATE TABLE groups (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), stage_id uuid NOT NULL, season_id uuid NOT NULL,
 name text NOT NULL, FOREIGN KEY(stage_id,season_id) REFERENCES stages(id,season_id), UNIQUE(stage_id,name), UNIQUE(id,stage_id,season_id)
);
CREATE TABLE group_members (
 group_id uuid NOT NULL, stage_id uuid NOT NULL, season_id uuid NOT NULL, season_team_id uuid NOT NULL,
 PRIMARY KEY(group_id,season_team_id), UNIQUE(stage_id,season_team_id),
 FOREIGN KEY(group_id,stage_id,season_id) REFERENCES groups(id,stage_id,season_id),
 FOREIGN KEY(season_team_id,season_id) REFERENCES season_teams(id,season_id)
);
CREATE TABLE matches (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, stage_id uuid NOT NULL,
 group_id uuid, round_no integer NOT NULL CHECK(round_no>0),
 status text NOT NULL DEFAULT 'DRAFT' CHECK(status IN ('DRAFT','SCHEDULED','LIVE','FINISHED','SUBMITTED','CONFIRMED','POSTPONED','SUSPENDED','ABANDONED')),
 phase text NOT NULL DEFAULT 'NOT_STARTED' CHECK(phase IN ('NOT_STARTED','FIRST_HALF','HALF_TIME','SECOND_HALF','EXTRA_TIME_1','EXTRA_BREAK','EXTRA_TIME_2','SHOOTOUT','ENDED')),
 actual_started_at timestamptz, live_version integer NOT NULL DEFAULT 0 CHECK(live_version>=0), confirmed_revision_id uuid,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), version integer NOT NULL DEFAULT 1 CHECK(version>0),
 FOREIGN KEY(stage_id,season_id) REFERENCES stages(id,season_id),
 FOREIGN KEY(group_id,stage_id,season_id) REFERENCES groups(id,stage_id,season_id), UNIQUE(id,season_id)
);
CREATE INDEX matches_season_stage_round_idx ON matches(season_id,stage_id,round_no);
CREATE TABLE match_slots (
 match_id uuid NOT NULL, season_id uuid NOT NULL, side text NOT NULL CHECK(side IN ('HOME','AWAY')),
 resolved_team_id uuid, source_kind text NOT NULL DEFAULT 'UNRESOLVED' CHECK(source_kind IN ('UNRESOLVED','TEAM','WINNER','GROUP_RANK','BYE')),
 source_match_id uuid, source_group_id uuid REFERENCES groups, source_rank integer CHECK(source_rank>0),
 PRIMARY KEY(match_id,side), UNIQUE(match_id,resolved_team_id),
 FOREIGN KEY(match_id,season_id) REFERENCES matches(id,season_id),
 FOREIGN KEY(resolved_team_id,season_id) REFERENCES season_teams(id,season_id),
 FOREIGN KEY(source_match_id,season_id) REFERENCES matches(id,season_id),
 CHECK(source_match_id IS NULL OR source_match_id<>match_id),
 CHECK((source_kind='WINNER')=(source_match_id IS NOT NULL)),
 CHECK((source_kind='GROUP_RANK')=(source_group_id IS NOT NULL AND source_rank IS NOT NULL)),
 CHECK(source_kind<>'TEAM' OR resolved_team_id IS NOT NULL)
);
CREATE FUNCTION initialize_slots() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN INSERT INTO match_slots(match_id,season_id,side) VALUES(NEW.id,NEW.season_id,'HOME'),(NEW.id,NEW.season_id,'AWAY'); RETURN NEW; END $$;
CREATE TRIGGER matches_slots AFTER INSERT ON matches FOR EACH ROW EXECUTE FUNCTION initialize_slots();
CREATE FUNCTION keep_two_slots() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE m uuid; BEGIN
 m=COALESCE(OLD.match_id,NEW.match_id);
 IF EXISTS(SELECT 1 FROM matches WHERE id=m) AND (SELECT count(*) FROM match_slots WHERE match_id=m)<>2 THEN
 RAISE EXCEPTION 'MATCH_REQUIRES_TWO_SLOTS' USING ERRCODE='23514'; END IF;
 IF TG_OP='UPDATE' AND NEW.match_id<>OLD.match_id AND (SELECT count(*) FROM match_slots WHERE match_id=NEW.match_id)<>2 THEN
 RAISE EXCEPTION 'MATCH_REQUIRES_TWO_SLOTS' USING ERRCODE='23514'; END IF;
 RETURN NULL; END $$;
CREATE CONSTRAINT TRIGGER exactly_two_slots AFTER INSERT OR UPDATE OR DELETE ON match_slots DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION keep_two_slots();

CREATE TABLE role_bindings (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES users,
 role text NOT NULL CHECK(role IN ('ADMIN','ORGANIZER','TEAM_MANAGER','REFEREE','SPECTATOR')),
 scope_type text NOT NULL CHECK(scope_type IN ('SYSTEM','ORGANIZATION','SEASON','TEAM','MATCH')),
 organization_id uuid REFERENCES organizations, season_id uuid REFERENCES seasons, team_id uuid REFERENCES teams, match_id uuid REFERENCES matches,
 created_at timestamptz NOT NULL DEFAULT now(), revoked_at timestamptz,
 CHECK((scope_type='SYSTEM' AND num_nonnulls(organization_id,season_id,team_id,match_id)=0) OR
 (num_nonnulls(organization_id,season_id,team_id,match_id)=1 AND
 ((scope_type='ORGANIZATION' AND organization_id IS NOT NULL) OR (scope_type='SEASON' AND season_id IS NOT NULL) OR
 (scope_type='TEAM' AND team_id IS NOT NULL) OR (scope_type='MATCH' AND match_id IS NOT NULL))))
);
CREATE UNIQUE INDEX role_binding_active_unique ON role_bindings(user_id,role,scope_type,organization_id,season_id,team_id,match_id) NULLS NOT DISTINCT WHERE revoked_at IS NULL;
CREATE TABLE venues (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL REFERENCES organizations, name text NOT NULL, address text, timezone text NOT NULL DEFAULT 'Asia/Ho_Chi_Minh');
CREATE TABLE pitches (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), venue_id uuid NOT NULL REFERENCES venues, name text NOT NULL, status text NOT NULL DEFAULT 'ACTIVE' CHECK(status IN ('ACTIVE','INACTIVE')), UNIQUE(venue_id,name));
CREATE TABLE referee_profiles (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL UNIQUE REFERENCES users, qualification text, active boolean NOT NULL DEFAULT true);
CREATE TABLE referee_teams (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL REFERENCES organizations, name text NOT NULL);
CREATE TABLE referee_team_members (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), referee_team_id uuid NOT NULL REFERENCES referee_teams, referee_id uuid NOT NULL REFERENCES referee_profiles,
 starts_at timestamptz NOT NULL, ends_at timestamptz, CHECK(ends_at IS NULL OR starts_at<ends_at)
);
-- Typed resource registry prevents dangling polymorphic resource IDs.
CREATE TABLE resources (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), kind text NOT NULL CHECK(kind IN ('PITCH','TEAM','REFEREE')),
 pitch_id uuid UNIQUE REFERENCES pitches, team_id uuid UNIQUE REFERENCES teams, referee_id uuid UNIQUE REFERENCES referee_profiles,
 CHECK(num_nonnulls(pitch_id,team_id,referee_id)=1 AND ((kind='PITCH' AND pitch_id IS NOT NULL) OR (kind='TEAM' AND team_id IS NOT NULL) OR (kind='REFEREE' AND referee_id IS NOT NULL)))
);
CREATE TABLE resource_blocks (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), resource_id uuid NOT NULL REFERENCES resources,
 starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL, reason text NOT NULL, hardness text NOT NULL CHECK(hardness IN ('HARD','SOFT')),
 CHECK(starts_at<ends_at AND isfinite(starts_at) AND isfinite(ends_at))
);
CREATE TABLE schedule_versions (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons,
 version_no integer NOT NULL CHECK(version_no>0), input_hash text NOT NULL,
 status text NOT NULL DEFAULT 'DRAFT' CHECK(status IN ('DRAFT','VALIDATED','PUBLISHED','STALE')),
 published_at timestamptz, reason text, created_at timestamptz NOT NULL DEFAULT now(),
 UNIQUE(season_id,version_no), UNIQUE(id,season_id), CHECK(status<>'PUBLISHED' OR published_at IS NOT NULL)
);
CREATE TABLE schedule_assignments (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), schedule_version_id uuid NOT NULL, season_id uuid NOT NULL,
 match_id uuid NOT NULL, starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL,
 pitch_id uuid NOT NULL REFERENCES pitches, referee_team_id uuid NOT NULL REFERENCES referee_teams,
 FOREIGN KEY(schedule_version_id,season_id) REFERENCES schedule_versions(id,season_id),
 FOREIGN KEY(match_id,season_id) REFERENCES matches(id,season_id), UNIQUE(schedule_version_id,match_id),
 CHECK(starts_at<ends_at AND isfinite(starts_at) AND isfinite(ends_at))
);
CREATE INDEX schedule_assignments_time_pitch_idx ON schedule_assignments(starts_at,pitch_id);
ALTER TABLE seasons ADD COLUMN published_schedule_id uuid;
ALTER TABLE seasons ADD FOREIGN KEY(published_schedule_id,id) REFERENCES schedule_versions(id,season_id);
CREATE TABLE resource_reservations (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), resource_id uuid NOT NULL REFERENCES resources,
 assignment_id uuid REFERENCES schedule_assignments, block_id uuid REFERENCES resource_blocks,
 starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL, active boolean NOT NULL DEFAULT true,
 created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(num_nonnulls(assignment_id,block_id)=1),
 CHECK(starts_at<ends_at AND isfinite(starts_at) AND isfinite(ends_at)),
 EXCLUDE USING gist(resource_id WITH =, tstzrange(starts_at,ends_at,'[)') WITH &&) WHERE(active)
);
CREATE TRIGGER version_stamp BEFORE UPDATE ON matches FOR EACH ROW EXECUTE FUNCTION touch_version();
