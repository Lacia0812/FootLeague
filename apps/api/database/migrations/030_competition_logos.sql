-- P22.35: competition logo chosen by its organizer. Same rules as profile photos: one small PNG, cropped by the client, stripped of metadata by the API.
-- Kept out of "competitions" so list queries never read image bytes.
CREATE TABLE competition_logos (
  competition_id uuid PRIMARY KEY REFERENCES competitions ON DELETE CASCADE,
  png bytea NOT NULL CHECK (octet_length(png) BETWEEN 60 AND 307200),
  version text NOT NULL CHECK (version ~ '^[a-f0-9]{16}$'),
  updated_at timestamptz NOT NULL DEFAULT now()
);
