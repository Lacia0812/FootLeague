-- P22.27: "sign in with Google". Google's stable account id (sub) is what identifies the person; the email is only used once, to find the account to link.
CREATE TABLE user_identities (
  provider text NOT NULL CHECK (provider IN ('GOOGLE')),
  subject text NOT NULL CHECK (length(subject) BETWEEN 1 AND 255),
  user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (provider, subject),
  UNIQUE (user_id, provider)
);
