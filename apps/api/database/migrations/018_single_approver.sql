-- SRS 3.2 (đoạn 222): khi nhân sự ít, Admin bật ngoại lệ "duyệt một người" cho từng mùa, có lý do và audit.
-- NULL = tắt (mặc định: người nộp biên bản không được tự xác nhận). Kết quả được xác nhận theo ngoại lệ được đánh dấu vĩnh viễn.
ALTER TABLE seasons ADD COLUMN single_approver_reason text CHECK (single_approver_reason IS NULL OR length(btrim(single_approver_reason)) >= 5);
ALTER TABLE result_revisions ADD COLUMN single_approver boolean NOT NULL DEFAULT false;
