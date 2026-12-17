ALTER TABLE users ADD COLUMN email_verified_at timestamptz;
ALTER TABLE auth_sessions ADD COLUMN platform text NOT NULL DEFAULT 'MOBILE' CHECK(platform IN ('WEB','MOBILE'));
ALTER TABLE auth_sessions ADD COLUMN csrf_hash text;
CREATE TABLE auth_access_tokens (
 token_hash text PRIMARY KEY, session_id uuid NOT NULL REFERENCES auth_sessions,
 expires_at timestamptz NOT NULL
);
CREATE INDEX auth_access_session_idx ON auth_access_tokens(session_id);
CREATE TABLE auth_refresh_history (
 token_hash text PRIMARY KEY, session_id uuid NOT NULL REFERENCES auth_sessions
);
CREATE INDEX auth_refresh_history_session_idx ON auth_refresh_history(session_id);
CREATE TABLE auth_action_tokens (
 token_hash text PRIMARY KEY, user_id uuid NOT NULL REFERENCES users,
 purpose text NOT NULL CHECK(purpose IN ('VERIFY','RESET')),
 expires_at timestamptz NOT NULL, used_at timestamptz
);
CREATE INDEX auth_action_user_idx ON auth_action_tokens(user_id);
CREATE TABLE auth_mail_queue (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES users,
 encrypted_payload text, attempts integer NOT NULL DEFAULT 0,
 next_attempt_at timestamptz NOT NULL DEFAULT now(), sent_at timestamptz,
 expires_at timestamptz NOT NULL
);
CREATE INDEX auth_mail_pending_idx ON auth_mail_queue(next_attempt_at) WHERE sent_at IS NULL;
CREATE INDEX auth_mail_user_idx ON auth_mail_queue(user_id);
CREATE TABLE auth_rate_limits (
 key_hash text PRIMARY KEY, hits integer NOT NULL, resets_at timestamptz NOT NULL
);
