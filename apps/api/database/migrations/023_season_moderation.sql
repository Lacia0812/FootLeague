-- P21.U6 (quyết định chủ dự án 14/12, lệch SRS §3.2 "không xóa lịch sử" — ghi PROGRESS): Admin treo / xóa giải (mùa giải).
-- Treo: ẩn khỏi công khai + chặn mọi thao tác ghi của BTC/QLĐ/trọng tài; mở lại được (trả lại trạng thái công khai cũ).
-- Xóa: xóa mềm — ẩn khỏi mọi danh sách, chặn đọc/ghi với người không phải Admin; dữ liệu và nhật ký vẫn giữ trong DB.
ALTER TABLE seasons ADD COLUMN suspended_at timestamptz, ADD COLUMN suspended_reason text, ADD COLUMN suspended_was_public boolean,
 ADD COLUMN deleted_at timestamptz, ADD COLUMN deleted_reason text;
