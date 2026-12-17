-- P22.12: opening hours per weekday, set by the venue owner. NULL = the single open_minute/close_minute applies every day (unchanged behaviour).
-- Otherwise an array of 7 entries (ISO Monday..Sunday), each {"openMinute":int,"closeMinute":int} or null for a closed day.
-- open_minute/close_minute then hold the envelope (earliest opening, latest closing) for screens that draw one grid for several days.
-- Bookings already made outside new hours are kept; only new holds, reschedules and series sessions are checked.
ALTER TABLE venues ADD COLUMN weekly_hours jsonb CHECK (weekly_hours IS NULL OR (jsonb_typeof(weekly_hours)='array' AND jsonb_array_length(weekly_hours)=7));
