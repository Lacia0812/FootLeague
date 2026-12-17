-- P21.U5 Trọng tài nhận / từ chối phân công. Một phản hồi cho mỗi (trận, trọng tài), gắn với giờ đá + tổ trọng tài lúc phản hồi:
-- trận bị dời hoặc đổi tổ thì phản hồi cũ không còn hiệu lực (trọng tài phải phản hồi lại). Không ảnh hưởng quyền điều hành trận.
CREATE TABLE referee_responses (
 match_id uuid NOT NULL REFERENCES matches, user_id uuid NOT NULL REFERENCES users,
 decision text NOT NULL CHECK(decision IN ('ACCEPTED','DECLINED')), reason text CHECK(reason IS NULL OR length(btrim(reason)) BETWEEN 3 AND 300),
 starts_at timestamptz NOT NULL, referee_team_id uuid NOT NULL REFERENCES referee_teams, responded_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(match_id,user_id), CHECK(decision='ACCEPTED' OR reason IS NOT NULL)
);
