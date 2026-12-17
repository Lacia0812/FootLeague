-- P08: scheduling service support. Versions remember the published schedule they were based on and the hash they were validated against.
ALTER TABLE schedule_versions ADD COLUMN base_version_id uuid REFERENCES schedule_versions(id), ADD COLUMN created_by uuid REFERENCES users,
  ADD COLUMN validated_hash text, ADD COLUMN validated_at timestamptz, ADD COLUMN created_reason text;
ALTER TABLE referee_profiles ADD COLUMN organization_id uuid REFERENCES organizations;
ALTER TABLE resource_blocks ADD COLUMN created_by uuid REFERENCES users, ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(), ADD COLUMN cancelled_at timestamptz;
CREATE INDEX resource_blocks_resource_idx ON resource_blocks(resource_id, starts_at);
CREATE INDEX schedule_assignments_match_idx ON schedule_assignments(match_id);
-- At most one published version per season at a time is implied by seasons.published_schedule_id; keep at most one open draft per author-less season to avoid silent forks.
CREATE UNIQUE INDEX schedule_one_open_draft ON schedule_versions(season_id) WHERE status IN ('DRAFT','VALIDATED');
