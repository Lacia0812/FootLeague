-- P10: match centre. Events and shootout kicks are append-only (corrections go through event_revisions).
ALTER TABLE matches ADD COLUMN paused_at timestamptz;
ALTER TABLE match_events ADD COLUMN phase text;
ALTER TABLE shootout_kicks ADD COLUMN client_kick_id uuid;
CREATE UNIQUE INDEX shootout_client_kick ON shootout_kicks(match_id, client_kick_id) WHERE client_kick_id IS NOT NULL;
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON match_events FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON shootout_kicks FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE INDEX match_events_match_idx ON match_events(match_id, sequence);
