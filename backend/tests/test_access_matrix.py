"""TH-01: who may open what. One row per screen's data endpoint, one column
per role; every cell is checked. The rules themselves are in the database
(require_role, row-level security); this is the end-to-end proof that each
role reaches only its own screens, and that no institution sees another's
data."""

import pytest
from test_workflow import approve, file_complaint

API = "/api/v1"

ROLES = ["student_a", "reviewer_a", "manager_a", "worker_a", "admin_a", "operator"]

# Endpoint -> the roles that get 200; every other role gets 403.
MATRIX = {
    "/admin/departments": {"admin_a"},
    "/admin/categories": {"admin_a"},
    "/admin/users": {"admin_a"},
    "/admin/escalations": {"admin_a"},
    "/admin/log-checks": {"admin_a"},
    "/review/queue": {"reviewer_a"},
    "/review/departments": {"reviewer_a"},
    "/moderation/reports": {"reviewer_a"},
    "/manage/complaints": {"manager_a"},
    "/tasks": {"worker_a"},
    "/reports": {"manager_a", "admin_a"},
    "/platform/institutions": {"operator"},
    "/auth/me": set(ROLES),
    "/notifications": set(ROLES),
}

CELLS = [(path, role) for path in MATRIX for role in ROLES]


@pytest.mark.parametrize(("path", "role"), CELLS, ids=[f"{p} as {r}" for p, r in CELLS])
def test_access_matrix(sign_in, world, path, role):
    expected = 200 if role in MATRIX[path] else 403
    assert sign_in(role).get(f"{API}{path}").status_code == expected


def test_signed_out_gets_401(client, world):
    for path in MATRIX:
        assert client.get(f"{API}{path}").status_code == 401, path


def test_no_institution_sees_another(sign_in, world):
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)  # PUBLIC by default: in TUA's feed

    other = sign_in("student_b")
    assert other.get(f"{API}/complaints/{complaint_id}").status_code == 404
    assert other.get(f"{API}/public/complaints/{complaint_id}").status_code == 404
    assert other.get(f"{API}/public/complaints").json()["items"] == []
    assert other.post(f"{API}/public/complaints/{complaint_id}/upvote").status_code == 404
    assert other.get(f"{API}/complaints/{complaint_id}/timeline").status_code == 404

    other_admin = sign_in("admin_b")
    by_status = other_admin.get(f"{API}/reports").json()["by_status"]
    assert by_status == []
    departments = other_admin.get(f"{API}/admin/departments").json()
    assert world["facilities_TUA"] not in [d["department_id"] for d in departments]
