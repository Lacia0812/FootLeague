-- P21.U5 Cầu thủ báo tham gia trận (có / không / chưa chắc). Cầu thủ có tài khoản liên kết tự báo; quản lý đội hoặc BTC ghi thay.
-- Chỉ là thông tin hỗ trợ lập đội hình: không thay đổi tư cách thi đấu hay luật đội hình.
CREATE TABLE match_availability (
 match_id uuid NOT NULL REFERENCES matches, season_player_id uuid NOT NULL REFERENCES season_players,
 status text NOT NULL CHECK(status IN ('AVAILABLE','UNAVAILABLE','MAYBE')), note text CHECK(note IS NULL OR length(note)<=200),
 set_by uuid NOT NULL REFERENCES users, self_reported boolean NOT NULL, updated_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(match_id,season_player_id)
);
