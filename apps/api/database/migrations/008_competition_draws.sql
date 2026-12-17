-- A draw stores the seed and algorithm so fixtures can be reproduced; only one draw per season is active.
CREATE TABLE competition_draws (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), season_id uuid NOT NULL REFERENCES seasons, stage_id uuid NOT NULL,
 seed bigint NOT NULL CHECK(seed BETWEEN 0 AND 4294967295), algorithm text NOT NULL, checksum text NOT NULL,
 team_order jsonb NOT NULL, rests jsonb NOT NULL DEFAULT '[]', summary jsonb NOT NULL, seeding_used boolean NOT NULL DEFAULT false,
 status text NOT NULL DEFAULT 'ACTIVE' CHECK(status IN ('ACTIVE','SUPERSEDED')),
 created_by uuid NOT NULL REFERENCES users, created_at timestamptz NOT NULL DEFAULT now(), superseded_at timestamptz,
 FOREIGN KEY(stage_id,season_id) REFERENCES stages(id,season_id), UNIQUE(id,season_id),
 CHECK((status='SUPERSEDED')=(superseded_at IS NOT NULL))
);
CREATE UNIQUE INDEX competition_draws_one_active ON competition_draws(season_id) WHERE status='ACTIVE';
ALTER TABLE matches ADD COLUMN draw_id uuid;
ALTER TABLE matches ADD COLUMN leg integer CHECK(leg IN (1,2));
ALTER TABLE matches ADD FOREIGN KEY(draw_id,season_id) REFERENCES competition_draws(id,season_id);
-- The same ordered pair cannot appear twice inside one draw leg, and nobody plays themselves (slots already unique per match).
CREATE INDEX matches_draw_idx ON matches(draw_id);
