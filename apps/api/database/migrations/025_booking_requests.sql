-- P22.02 (quyết định chủ dự án 15/12): giữ chỗ 10 phút chỉ để khách điền form; khách bấm Gửi → REQUESTED (vẫn chiếm slot) chờ chủ sân
-- xác nhận tới hạn quyết định (expires_at). Quá hạn → EXPIRED trả slot. Sân bật auto_confirm: Gửi → CONFIRMED ngay (actor SYSTEM).
ALTER TABLE bookings DROP CONSTRAINT bookings_status_check;
ALTER TABLE bookings ADD CONSTRAINT bookings_status_check CHECK(status IN ('HELD','REQUESTED','CONFIRMED','COMPLETED','EXPIRED','CANCELLED','REJECTED','NO_SHOW'));
ALTER TABLE bookings DROP CONSTRAINT bookings_check1;
ALTER TABLE bookings ADD CONSTRAINT bookings_pending_expiry CHECK(status NOT IN ('HELD','REQUESTED') OR expires_at IS NOT NULL);
ALTER TABLE bookings ADD COLUMN submitted_at timestamptz;
CREATE INDEX bookings_requested_idx ON bookings(venue_id,expires_at) WHERE status='REQUESTED';
ALTER TABLE venues ADD COLUMN auto_confirm boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION expire_stale_booking_holds(p_pitch uuid DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE n integer;
BEGIN
 WITH stale AS (
   SELECT id,status FROM bookings WHERE status IN ('HELD','REQUESTED') AND expires_at<=clock_timestamp() AND (p_pitch IS NULL OR pitch_id=p_pitch) ORDER BY id FOR UPDATE SKIP LOCKED),
 upd AS (UPDATE bookings b SET status='EXPIRED',close_reason=CASE stale.status WHEN 'HELD' THEN 'Hold expired' ELSE 'Venue did not confirm in time' END,
   version=b.version+1,updated_at=clock_timestamp() FROM stale WHERE b.id=stale.id RETURNING b.id,stale.status AS from_status),
 rel AS (UPDATE resource_reservations r SET active=false FROM upd WHERE r.booking_id=upd.id AND r.active RETURNING r.id),
 hist AS (INSERT INTO booking_status_history(booking_id,from_status,to_status,actor_role,reason)
   SELECT id,from_status,'EXPIRED','SYSTEM',CASE from_status WHEN 'HELD' THEN 'Hold expired after 10 minutes' ELSE 'Venue did not confirm before the decision deadline' END FROM upd RETURNING id)
 SELECT (SELECT count(*) FROM upd) + 0*(SELECT count(*) FROM rel) + 0*(SELECT count(*) FROM hist) INTO n;
 RETURN n;
END $$;
