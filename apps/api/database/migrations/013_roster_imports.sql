-- P18a: FR-11 CSV roster import. A preview persists only this batch record; commit is atomic and idempotent per batch.
CREATE TABLE roster_import_batches (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 registration_id uuid NOT NULL REFERENCES registrations,
 team_id uuid NOT NULL REFERENCES teams,
 created_by uuid NOT NULL REFERENCES users,
 content_hash text NOT NULL CHECK(content_hash ~ '^[a-f0-9]{64}$'),
 file_name text,
 delimiter text NOT NULL CHECK(delimiter IN (',',';')),
 registration_version integer NOT NULL CHECK(registration_version>0),
 status text NOT NULL DEFAULT 'PREVIEWED' CHECK(status IN ('PREVIEWED','COMMITTED')),
 rows jsonb NOT NULL CHECK(jsonb_typeof(rows)='array'),
 summary jsonb NOT NULL,
 mode text CHECK(mode IN ('ALL_OR_NOTHING','VALID_ONLY')),
 result jsonb,
 created_at timestamptz NOT NULL DEFAULT now(),
 committed_at timestamptz,
 CHECK((status='COMMITTED')=(result IS NOT NULL AND mode IS NOT NULL AND committed_at IS NOT NULL))
);
CREATE INDEX roster_import_batches_registration_idx ON roster_import_batches(registration_id,created_at DESC);
