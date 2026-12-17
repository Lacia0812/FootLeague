-- P22.10: weekly recurring bookings. A series is only a grouping: every session is an ordinary booking (own reservation, price snapshot,
-- status, cancellation), so conflicts, policy and history behave exactly as for a single booking.
-- P22.07: expiry (done in SQL, no cron) now also notifies the customer in the same statement.

CREATE TABLE booking_series (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 venue_id uuid NOT NULL REFERENCES venues, pitch_id uuid NOT NULL REFERENCES pitches, customer_id uuid NOT NULL REFERENCES users,
 weeks integer NOT NULL CHECK(weeks BETWEEN 2 AND 12),
 first_starts_at timestamptz NOT NULL, first_ends_at timestamptz NOT NULL CHECK(first_ends_at>first_starts_at),
 created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX booking_series_customer_idx ON booking_series(customer_id, created_at DESC);
CREATE INDEX booking_series_venue_idx ON booking_series(venue_id, created_at DESC);

ALTER TABLE bookings ADD COLUMN series_id uuid REFERENCES booking_series;
CREATE INDEX bookings_series_idx ON bookings(series_id) WHERE series_id IS NOT NULL;

CREATE OR REPLACE FUNCTION expire_stale_booking_holds(p_pitch uuid DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE n integer;
BEGIN
 WITH stale AS (
   SELECT id,status FROM bookings WHERE status IN ('HELD','REQUESTED') AND expires_at<=clock_timestamp() AND (p_pitch IS NULL OR pitch_id=p_pitch) ORDER BY id FOR UPDATE SKIP LOCKED),
 upd AS (UPDATE bookings b SET status='EXPIRED',close_reason=CASE stale.status WHEN 'HELD' THEN 'Hold expired' ELSE 'Venue did not confirm in time' END,
   version=b.version+1,updated_at=clock_timestamp() FROM stale WHERE b.id=stale.id
   RETURNING b.id,stale.status AS from_status,b.customer_id,b.code,b.version,b.venue_id,b.starts_at,b.ends_at),
 rel AS (UPDATE resource_reservations r SET active=false FROM upd WHERE r.booking_id=upd.id AND r.active RETURNING r.id),
 hist AS (INSERT INTO booking_status_history(booking_id,from_status,to_status,actor_role,reason)
   SELECT id,from_status,'EXPIRED','SYSTEM',CASE from_status WHEN 'HELD' THEN 'Hold expired after 10 minutes' ELSE 'Venue did not confirm before the decision deadline' END FROM upd RETURNING id),
 note AS (INSERT INTO notifications(user_id,dedupe_key,event_type,target_type,target_id,payload)
   SELECT upd.customer_id,'booking:'||upd.id||':'||upd.version,'BOOKING_EXPIRED','BOOKING',upd.id,
     jsonb_build_object('code',upd.code,'venueName',v.name,'startsAt',upd.starts_at,'endsAt',upd.ends_at,
       'reason',CASE upd.from_status WHEN 'HELD' THEN 'Hold expired before the request was sent' ELSE 'Venue did not confirm before the decision deadline' END)
   FROM upd JOIN venues v ON v.id=upd.venue_id ON CONFLICT(user_id,dedupe_key) DO NOTHING RETURNING id)
 SELECT (SELECT count(*) FROM upd) + 0*(SELECT count(*) FROM rel) + 0*(SELECT count(*) FROM hist) + 0*(SELECT count(*) FROM note) INTO n;
 RETURN n;
END $$;
