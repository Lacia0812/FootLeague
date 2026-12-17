-- P21.S1 Cấu hình xếp lịch theo mùa (ngoài điều lệ đã khóa): ngày thi đấu trong tuần, ca giờ cố định, tối đa trận/ngày,
-- mỗi vòng một tuần. NULL = hành vi cũ (mọi ngày 08:00–21:00, bước 30 phút). Bộ xếp cơ bản, CP-SAT và bộ kiểm tra đều đọc cột này.
ALTER TABLE seasons ADD COLUMN schedule_config jsonb;
