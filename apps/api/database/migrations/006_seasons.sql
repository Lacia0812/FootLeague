ALTER TABLE seasons ADD COLUMN description text CHECK(description IS NULL OR length(description)<=2000);
ALTER TABLE seasons ADD COLUMN location text CHECK(location IS NULL OR length(location)<=200);
ALTER TABLE seasons ADD COLUMN organizer_contact text CHECK(organizer_contact IS NULL OR length(organizer_contact)<=300);
ALTER TABLE seasons ADD COLUMN logo_media_id uuid REFERENCES media_assets;
ALTER TABLE seasons ADD COLUMN search_name text NOT NULL DEFAULT '';
ALTER TABLE seasons ADD COLUMN location_search text NOT NULL DEFAULT '';
UPDATE seasons SET search_name=lower(name);
CREATE INDEX seasons_public_search_idx ON seasons(is_public,status,start_at DESC) WHERE is_public;
ALTER TABLE seasons ADD CONSTRAINT seasons_slug_format CHECK(slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND length(slug)<=80);
ALTER TABLE competitions ADD CONSTRAINT competitions_slug_format CHECK(slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' AND length(slug)<=80) NOT VALID;

-- A season's format and a locked rule version cannot be edited through ordinary writes.
CREATE FUNCTION guard_season_format() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF NEW.format<>OLD.format AND OLD.status<>'DRAFT' THEN RAISE EXCEPTION 'FORMAT_LOCKED' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER season_format_guard BEFORE UPDATE ON seasons FOR EACH ROW EXECUTE FUNCTION guard_season_format();
CREATE FUNCTION guard_locked_rules() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN RAISE EXCEPTION 'RULES_LOCKED' USING ERRCODE='23514'; END IF;
 IF OLD.locked_at IS NOT NULL AND (NEW.rules_json IS DISTINCT FROM OLD.rules_json OR NEW.checksum<>OLD.checksum OR NEW.locked_at IS DISTINCT FROM OLD.locked_at OR NEW.season_id<>OLD.season_id OR NEW.version_no<>OLD.version_no) THEN
  RAISE EXCEPTION 'RULES_LOCKED' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER rule_versions_guard BEFORE UPDATE ON rule_versions FOR EACH ROW EXECUTE FUNCTION guard_locked_rules();
CREATE TRIGGER rule_versions_no_delete BEFORE DELETE ON rule_versions FOR EACH ROW EXECUTE FUNCTION guard_locked_rules();
