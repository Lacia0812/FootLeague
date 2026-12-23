-- P23.05: pay at the counter or by VietQR bank transfer. The QR is built by our server; nobody reconciles automatically, the venue checks its own
-- bank app and records the money. A customer's "I have transferred" is only a claim (never a payment record).
ALTER TABLE venues ADD COLUMN bank_bin text CHECK(bank_bin ~ '^[0-9]{6}$'), ADD COLUMN bank_account_number text CHECK(bank_account_number ~ '^[0-9A-Z]{4,19}$'),
 ADD COLUMN bank_account_name text CHECK(char_length(bank_account_name) BETWEEN 2 AND 60),
 ADD CONSTRAINT venues_bank_all_or_none CHECK(num_nonnulls(bank_bin,bank_account_number,bank_account_name) IN (0,3));
ALTER TABLE bookings ADD COLUMN transfer_reported_at timestamptz, ADD COLUMN transfer_reported_amount bigint CHECK(transfer_reported_amount>0),
 ADD CONSTRAINT bookings_transfer_report_check CHECK((transfer_reported_at IS NULL)=(transfer_reported_amount IS NULL));
CREATE INDEX bookings_transfer_reported_idx ON bookings(venue_id) WHERE transfer_reported_at IS NOT NULL;
ALTER TABLE manual_payment_records DROP CONSTRAINT manual_payment_records_method_check;
ALTER TABLE manual_payment_records ADD CONSTRAINT manual_payment_records_method_check CHECK(method IN ('CASH','BANK_TRANSFER_MANUAL','VIETQR','SIMULATED'));
