-- P22.26: profile photo chosen by the account owner. One small PNG per user, already cropped by the client and stripped of metadata by the API.
-- Kept out of "users" so account queries never read image bytes; removed together with the account.
CREATE TABLE user_avatars (
  user_id uuid PRIMARY KEY REFERENCES users ON DELETE CASCADE,
  png bytea NOT NULL CHECK (octet_length(png) BETWEEN 60 AND 307200),
  version text NOT NULL CHECK (version ~ '^[a-f0-9]{16}$'),
  updated_at timestamptz NOT NULL DEFAULT now()
);
