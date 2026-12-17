-- P09: lineups. Submitted revisions are immutable, locked ones too; one goalkeeper per lineup, goalkeeper must start.
ALTER TABLE lineup_revisions ADD COLUMN formation text, ADD COLUMN submitted_by uuid REFERENCES users, ADD COLUMN exception_reason text, ADD COLUMN late boolean NOT NULL DEFAULT false;
ALTER TABLE lineup_entries ADD CONSTRAINT lineup_goalkeeper_starts CHECK(NOT goalkeeper OR starter);
CREATE UNIQUE INDEX lineup_one_goalkeeper ON lineup_entries(lineup_revision_id) WHERE goalkeeper;
CREATE FUNCTION guard_lineup_revision() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
 IF TG_OP='DELETE' THEN
  IF OLD.submitted_at IS NOT NULL THEN RAISE EXCEPTION 'LINEUP_LOCKED' USING ERRCODE='23514'; END IF;
  RETURN OLD;
 END IF;
 IF OLD.locked_at IS NOT NULL THEN RAISE EXCEPTION 'LINEUP_LOCKED' USING ERRCODE='23514'; END IF;
 IF OLD.submitted_at IS NOT NULL AND (NEW.submitted_at IS DISTINCT FROM OLD.submitted_at OR NEW.match_id<>OLD.match_id OR NEW.season_team_id<>OLD.season_team_id
    OR NEW.formation IS DISTINCT FROM OLD.formation OR NEW.version_no<>OLD.version_no) THEN RAISE EXCEPTION 'LINEUP_LOCKED' USING ERRCODE='23514'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER lineup_revision_guard BEFORE UPDATE OR DELETE ON lineup_revisions FOR EACH ROW EXECUTE FUNCTION guard_lineup_revision();
CREATE FUNCTION guard_lineup_entry() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE rid uuid;
BEGIN
 rid=COALESCE(OLD.lineup_revision_id,NEW.lineup_revision_id);
 IF EXISTS(SELECT 1 FROM lineup_revisions WHERE id=rid AND (submitted_at IS NOT NULL OR locked_at IS NOT NULL)) THEN RAISE EXCEPTION 'LINEUP_LOCKED' USING ERRCODE='23514'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE TRIGGER lineup_entry_guard BEFORE INSERT OR UPDATE OR DELETE ON lineup_entries FOR EACH ROW EXECUTE FUNCTION guard_lineup_entry();
