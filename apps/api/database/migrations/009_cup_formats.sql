-- P07: group-stage and knockout formats. Slots may now take the loser of a match (third place),
-- bracket edges record which outcome feeds the target, and the draw keeps its generated plan.
ALTER TABLE match_slots DROP CONSTRAINT match_slots_source_kind_check;
ALTER TABLE match_slots DROP CONSTRAINT match_slots_check1;
ALTER TABLE match_slots ADD CONSTRAINT match_slots_source_kind_check CHECK (source_kind IN ('UNRESOLVED','TEAM','WINNER','LOSER','GROUP_RANK','BYE'));
ALTER TABLE match_slots ADD CONSTRAINT match_slots_source_match_check CHECK ((source_kind IN ('WINNER','LOSER')) = (source_match_id IS NOT NULL));
ALTER TABLE bracket_edges ADD COLUMN outcome text NOT NULL DEFAULT 'WINNER' CHECK (outcome IN ('WINNER','LOSER'));
ALTER TABLE matches ADD COLUMN label text;
ALTER TABLE competition_draws ADD COLUMN plan jsonb;
