-- P18b (EX-01..EX-05): venue booking. One shared reservation ledger (resource_reservations) now holds league matches, maintenance blocks AND bookings,
-- so ONE exclusion constraint (resource_id, tstzrange) arbitrates every kind of pitch occupation.

-- 1) Roles: venue owner / venue staff, scoped to ONE venue. Normal users and team managers book without any organizer role.
ALTER TABLE role_bindings ADD COLUMN venue_id uuid REFERENCES venues;
ALTER TABLE role_bindings DROP CONSTRAINT role_bindings_role_check, DROP CONSTRAINT role_bindings_scope_type_check, DROP CONSTRAINT role_bindings_check;
ALTER TABLE role_bindings ADD CONSTRAINT role_bindings_role_check CHECK(role IN ('ADMIN','ORGANIZER','TEAM_MANAGER','REFEREE','SPECTATOR','VENUE_OWNER','VENUE_STAFF'));
ALTER TABLE role_bindings ADD CONSTRAINT role_bindings_scope_type_check CHECK(scope_type IN ('SYSTEM','ORGANIZATION','SEASON','TEAM','MATCH','VENUE'));
ALTER TABLE role_bindings ADD CONSTRAINT role_bindings_check CHECK(
 (scope_type='SYSTEM' AND num_nonnulls(organization_id,season_id,team_id,match_id,venue_id)=0) OR
 (num_nonnulls(organization_id,season_id,team_id,match_id,venue_id)=1 AND
 ((scope_type='ORGANIZATION' AND organization_id IS NOT NULL) OR (scope_type='SEASON' AND season_id IS NOT NULL) OR
 (scope_type='TEAM' AND team_id IS NOT NULL) OR (scope_type='MATCH' AND match_id IS NOT NULL) OR (scope_type='VENUE' AND venue_id IS NOT NULL))));
ALTER TABLE role_bindings ADD CONSTRAINT role_bindings_venue_role_scope CHECK((role IN ('VENUE_OWNER','VENUE_STAFF')) = (scope_type='VENUE'));
DROP INDEX role_binding_active_unique;
CREATE UNIQUE INDEX role_binding_active_unique ON role_bindings(user_id,role,scope_type,organization_id,season_id,team_id,match_id,venue_id) NULLS NOT DISTINCT WHERE revoked_at IS NULL;

-- 2) Public booking profile of a venue + the cancellation policy that must be PUBLISHED before any hold is accepted.
ALTER TABLE venues ADD COLUMN area text, ADD COLUMN description text, ADD COLUMN contact_phone text,
 ADD COLUMN amenities text[] NOT NULL DEFAULT '{}',
 ADD COLUMN booking_enabled boolean NOT NULL DEFAULT false,
 ADD COLUMN open_minute integer NOT NULL DEFAULT 360, ADD COLUMN close_minute integer NOT NULL DEFAULT 1380, ADD COLUMN slot_minutes integer NOT NULL DEFAULT 60,
 ADD COLUMN cancellation_policy jsonb, ADD COLUMN policy_version integer NOT NULL DEFAULT 0, ADD COLUMN policy_published_at timestamptz,
 ADD CONSTRAINT venues_hours_check CHECK(open_minute>=0 AND close_minute<=1440 AND open_minute<close_minute),
 ADD CONSTRAINT venues_slot_check CHECK(slot_minutes IN (30,60,90,120)),
 ADD CONSTRAINT venues_booking_policy_check CHECK(NOT booking_enabled OR policy_published_at IS NOT NULL);
CREATE INDEX venues_booking_area_idx ON venues(lower(area)) WHERE booking_enabled;

-- 3) Price rules: time of day / day of week / minimum duration. Amounts are integer VND per hour, computed server-side only.
CREATE TABLE price_rules (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), venue_id uuid NOT NULL REFERENCES venues, pitch_id uuid REFERENCES pitches,
 name text NOT NULL CHECK(char_length(name) BETWEEN 2 AND 80),
 days_of_week smallint[] NOT NULL CHECK(cardinality(days_of_week) BETWEEN 1 AND 7 AND days_of_week <@ ARRAY[1,2,3,4,5,6,7]::smallint[]),
 start_minute integer NOT NULL, end_minute integer NOT NULL, min_duration_minutes integer NOT NULL DEFAULT 0 CHECK(min_duration_minutes BETWEEN 0 AND 600),
 price_per_hour bigint NOT NULL CHECK(price_per_hour BETWEEN 0 AND 100000000), priority integer NOT NULL DEFAULT 0 CHECK(priority BETWEEN 0 AND 1000),
 active boolean NOT NULL DEFAULT true, created_by uuid REFERENCES users, created_at timestamptz NOT NULL DEFAULT now(),
 CHECK(start_minute>=0 AND end_minute<=1440 AND start_minute<end_minute)
);
CREATE INDEX price_rules_venue_idx ON price_rules(venue_id) WHERE active;

-- 4) Bookings. AVAILABLE is the absence of an occupying row; HELD (not expired) and CONFIRMED occupy the slot through the shared reservation.
CREATE TABLE bookings (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), code text NOT NULL UNIQUE,
 venue_id uuid NOT NULL REFERENCES venues, pitch_id uuid NOT NULL REFERENCES pitches, customer_id uuid NOT NULL REFERENCES users,
 contact_name text NOT NULL CHECK(char_length(contact_name) BETWEEN 2 AND 100), contact_phone text NOT NULL CHECK(contact_phone ~ '^[0-9+() .-]{8,20}$'),
 note text CHECK(note IS NULL OR char_length(note)<=300),
 starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL,
 status text NOT NULL CHECK(status IN ('HELD','CONFIRMED','COMPLETED','EXPIRED','CANCELLED','REJECTED','NO_SHOW')),
 expires_at timestamptz, total_amount bigint NOT NULL CHECK(total_amount>=0), currency text NOT NULL DEFAULT 'VND' CHECK(currency='VND'),
 policy_version integer NOT NULL, policy_snapshot jsonb NOT NULL, reschedule_count integer NOT NULL DEFAULT 0,
 cancellation_charge bigint CHECK(cancellation_charge IS NULL OR cancellation_charge>=0), close_reason text,
 confirmed_at timestamptz, confirmed_by uuid REFERENCES users, version integer NOT NULL DEFAULT 1,
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
 CHECK(starts_at<ends_at AND isfinite(starts_at) AND isfinite(ends_at)), CHECK(status<>'HELD' OR expires_at IS NOT NULL)
);
CREATE INDEX bookings_venue_time_idx ON bookings(venue_id,starts_at);
CREATE INDEX bookings_customer_idx ON bookings(customer_id,created_at DESC);
CREATE INDEX bookings_held_idx ON bookings(expires_at) WHERE status='HELD';
CREATE INDEX bookings_pitch_held_idx ON bookings(pitch_id) WHERE status='HELD';

-- Price snapshot taken at hold time (and re-taken when rescheduled: old lines stay, flagged inactive).
CREATE TABLE booking_lines (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), booking_id uuid NOT NULL REFERENCES bookings ON DELETE RESTRICT, pitch_id uuid NOT NULL REFERENCES pitches,
 starts_at timestamptz NOT NULL, ends_at timestamptz NOT NULL, price_rule_id uuid REFERENCES price_rules, rule_name text NOT NULL,
 unit_price_per_hour bigint NOT NULL CHECK(unit_price_per_hour>=0), amount bigint NOT NULL CHECK(amount>=0), active boolean NOT NULL DEFAULT true,
 created_at timestamptz NOT NULL DEFAULT now(), CHECK(starts_at<ends_at)
);
CREATE INDEX booking_lines_booking_idx ON booking_lines(booking_id) WHERE active;

CREATE TABLE booking_status_history (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), booking_id uuid NOT NULL REFERENCES bookings, from_status text, to_status text NOT NULL,
 actor_id uuid REFERENCES users, actor_role text NOT NULL CHECK(actor_role IN ('CUSTOMER','VENUE','SYSTEM')), reason text, metadata jsonb,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX booking_history_booking_idx ON booking_status_history(booking_id,created_at);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON booking_status_history FOR EACH ROW EXECUTE FUNCTION immutable_row();
CREATE TRIGGER no_truncate BEFORE TRUNCATE ON booking_status_history FOR EACH STATEMENT EXECUTE FUNCTION immutable_row();

-- Manual / simulated money records only. There is NO payment gateway; is_demo is pinned to true so every record is labelled demo data.
CREATE TABLE manual_payment_records (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), booking_id uuid NOT NULL REFERENCES bookings,
 kind text NOT NULL CHECK(kind IN ('DEPOSIT','PAYMENT','REFUND')), amount bigint NOT NULL CHECK(amount>0 AND amount<=100000000),
 method text NOT NULL CHECK(method IN ('CASH','BANK_TRANSFER_MANUAL','SIMULATED')), note text CHECK(note IS NULL OR char_length(note)<=300),
 is_demo boolean NOT NULL DEFAULT true CHECK(is_demo), recorded_by uuid NOT NULL REFERENCES users, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX manual_payments_booking_idx ON manual_payment_records(booking_id);
CREATE TRIGGER immutable BEFORE UPDATE OR DELETE ON manual_payment_records FOR EACH ROW EXECUTE FUNCTION immutable_row();

-- 5) Bookings become a third (exclusive) source of a reservation: exactly one of assignment / block / booking, one live reservation per booking.
DO $$ DECLARE c text; BEGIN
 FOR c IN SELECT conname FROM pg_constraint WHERE conrelid='resource_reservations'::regclass AND contype='c' AND pg_get_constraintdef(oid) LIKE '%num_nonnulls%' LOOP
  EXECUTE format('ALTER TABLE resource_reservations DROP CONSTRAINT %I', c);
 END LOOP;
END $$;
ALTER TABLE resource_reservations ADD COLUMN booking_id uuid REFERENCES bookings;
ALTER TABLE resource_reservations ADD CONSTRAINT resource_reservations_one_source CHECK(num_nonnulls(assignment_id,block_id,booking_id)=1);
CREATE UNIQUE INDEX resource_reservations_booking_live ON resource_reservations(booking_id) WHERE active AND booking_id IS NOT NULL;

-- 6) Expiry without a cron: every writer that could collide with a hold calls this first (inside its own transaction).
-- SKIP LOCKED: a hold another transaction is already expiring is simply left to it; the exclusion constraint then waits for that transaction.
CREATE FUNCTION expire_stale_booking_holds(p_pitch uuid DEFAULT NULL) RETURNS integer LANGUAGE plpgsql AS $$
DECLARE n integer;
BEGIN
 WITH stale AS (
   SELECT id FROM bookings WHERE status='HELD' AND expires_at<=clock_timestamp() AND (p_pitch IS NULL OR pitch_id=p_pitch) ORDER BY id FOR UPDATE SKIP LOCKED),
 upd AS (UPDATE bookings b SET status='EXPIRED',close_reason='Hold expired',version=b.version+1,updated_at=clock_timestamp() FROM stale WHERE b.id=stale.id RETURNING b.id),
 rel AS (UPDATE resource_reservations r SET active=false FROM upd WHERE r.booking_id=upd.id AND r.active RETURNING r.id),
 hist AS (INSERT INTO booking_status_history(booking_id,from_status,to_status,actor_role,reason) SELECT id,'HELD','EXPIRED','SYSTEM','Hold expired after 10 minutes' FROM upd RETURNING id)
 SELECT (SELECT count(*) FROM upd) + 0*(SELECT count(*) FROM rel) + 0*(SELECT count(*) FROM hist) INTO n;
 RETURN n;
END $$;
