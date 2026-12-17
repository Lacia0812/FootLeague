-- P18a-2: FR-32 content (news/charter/sponsors/prizes with DRAFT/PUBLISHED), FR-40 match video links, FR-31 push opt-in (devices, preferences, delivery log).
CREATE TABLE content_items (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons,
 kind text NOT NULL CHECK(kind IN ('NEWS','CHARTER','SPONSOR','PRIZE')),
 status text NOT NULL DEFAULT 'DRAFT' CHECK(status IN ('DRAFT','PUBLISHED','ARCHIVED')),
 title text NOT NULL CHECK(char_length(title) BETWEEN 1 AND 200),
 body text NOT NULL DEFAULT '' CHECK(char_length(body)<=20000),
 link_url text CHECK(link_url IS NULL OR char_length(link_url)<=500),
 logo_url text CHECK(logo_url IS NULL OR char_length(logo_url)<=500),
 position integer NOT NULL DEFAULT 0 CHECK(position BETWEEN 0 AND 1000),
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 created_by uuid NOT NULL REFERENCES users, updated_by uuid REFERENCES users,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), published_at timestamptz,
 CHECK(status<>'PUBLISHED' OR published_at IS NOT NULL)
);
-- At most one live charter per season; replace by editing it.
CREATE UNIQUE INDEX content_one_charter_idx ON content_items(season_id) WHERE kind='CHARTER' AND status<>'ARCHIVED';
CREATE INDEX content_public_idx ON content_items(season_id,kind,published_at DESC) WHERE status='PUBLISHED';
CREATE INDEX content_manage_idx ON content_items(season_id,kind,created_at DESC) WHERE status<>'ARCHIVED';

CREATE TABLE match_videos (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), match_id uuid NOT NULL, season_id uuid NOT NULL,
 kind text NOT NULL CHECK(kind IN ('HIGHLIGHT','FULL')), provider text NOT NULL CHECK(char_length(provider) BETWEEN 1 AND 60),
 url text NOT NULL CHECK(char_length(url)<=500), label text NOT NULL CHECK(char_length(label) BETWEEN 1 AND 120),
 created_by uuid NOT NULL REFERENCES users, created_at timestamptz NOT NULL DEFAULT now(),
 removed_at timestamptz, removed_by uuid REFERENCES users,
 FOREIGN KEY(match_id,season_id) REFERENCES matches(id,season_id)
);
CREATE UNIQUE INDEX match_videos_unique_idx ON match_videos(match_id,url) WHERE removed_at IS NULL;
CREATE INDEX match_videos_match_idx ON match_videos(match_id,created_at) WHERE removed_at IS NULL;

-- Push is strictly opt-in: a device row alone never causes a push; the per-category preference must also be enabled. In-app notifications are independent of both.
CREATE TABLE push_devices (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
 session_id uuid REFERENCES auth_sessions ON DELETE SET NULL,
 platform text NOT NULL CHECK(platform IN ('ANDROID','IOS','WEB')),
 token text NOT NULL CHECK(char_length(token) BETWEEN 16 AND 4096), token_hash text NOT NULL UNIQUE CHECK(token_hash ~ '^[a-f0-9]{64}$'),
 label text CHECK(label IS NULL OR char_length(label)<=80),
 created_at timestamptz NOT NULL DEFAULT now(), last_seen_at timestamptz NOT NULL DEFAULT now(), revoked_at timestamptz
);
CREATE INDEX push_devices_user_idx ON push_devices(user_id) WHERE revoked_at IS NULL;
CREATE TABLE notification_preferences (
 user_id uuid NOT NULL REFERENCES users ON DELETE CASCADE,
 category text NOT NULL CHECK(category IN ('RESULT_CONFIRMED','MATCH_STARTED','SCHEDULE_CHANGE','NEWS')),
 push_enabled boolean NOT NULL DEFAULT false, updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,category)
);
CREATE TABLE push_deliveries (
 notification_id uuid NOT NULL REFERENCES notifications ON DELETE CASCADE, device_id uuid NOT NULL REFERENCES push_devices ON DELETE CASCADE,
 status text NOT NULL CHECK(status IN ('SENT','FAILED')), reason text CHECK(reason IS NULL OR char_length(reason)<=100),
 attempted_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(notification_id,device_id)
);
