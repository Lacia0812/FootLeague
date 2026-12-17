-- Khóa tài khoản có thời hạn (1/3/7 ngày, 1 tháng) hoặc vĩnh viễn (locked_until NULL). Hết hạn thì tự mở khi đăng nhập / admin xem danh sách,
-- ghi audit ACCOUNT_LOCK_EXPIRED với actor là admin đã khóa (audit_logs.actor_id NOT NULL).
ALTER TABLE users ADD COLUMN locked_until timestamptz, ADD COLUMN locked_by uuid REFERENCES users;
