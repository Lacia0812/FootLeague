-- P21.U10 (chủ dự án 14/12): khán giả xin làm Ban tổ chức trong app; Admin duyệt (tạo tổ chức + cấp ORGANIZER phạm vi ORGANIZATION) hoặc từ chối.
CREATE TABLE organizer_requests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES users,
 org_name text NOT NULL CHECK(length(btrim(org_name)) BETWEEN 3 AND 120), org_slug text NOT NULL CHECK(org_slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 10 AND 1000),
 status text NOT NULL DEFAULT 'PENDING' CHECK(status IN ('PENDING','APPROVED','REJECTED','CANCELLED')),
 decided_by uuid REFERENCES users, decision_reason text, organization_id uuid REFERENCES organizations,
 created_at timestamptz NOT NULL DEFAULT now(), decided_at timestamptz, version integer NOT NULL DEFAULT 1 CHECK(version>0),
 CHECK((status='APPROVED') = (organization_id IS NOT NULL)),
 CHECK(status NOT IN ('APPROVED','REJECTED') OR (decided_by IS NOT NULL AND decided_at IS NOT NULL)),
 CHECK(status<>'REJECTED' OR length(btrim(decision_reason))>=5)
);
CREATE UNIQUE INDEX organizer_requests_one_pending ON organizer_requests(user_id) WHERE status='PENDING';
CREATE UNIQUE INDEX organizer_requests_slug_approved ON organizer_requests(org_slug) WHERE status='APPROVED';
CREATE INDEX organizer_requests_status_idx ON organizer_requests(status,created_at);
