"""Reports and profile counters through the API (S4-02). The figures are
tested in db/tests/0020; these check the endpoints end to end."""

from test_workflow import approve, file_complaint

API = "/api/v1"


def test_reports_for_admin_and_management(sign_in, world):
    approve(sign_in, file_complaint(sign_in, world, location="Hall 3"))
    file_complaint(sign_in, world)  # still waiting for review: not routed

    admin = sign_in("admin_a").get(f"{API}/reports").json()
    assert admin["by_status"] == [
        {"status": "SUBMITTED", "complaints": 1},
        {"status": "APPROVED", "complaints": 1},
    ]
    assert admin["summary"][-1]["row_level"] == 3
    assert admin["summary"][-1]["total"] == "2"
    assert [row["total"] for row in admin["ageing"]] == [2, 0, 0, 0]
    hotspots = [(h["hotspot_rank"], h["location"]) for h in admin["hotspots"]]
    assert hotspots == [(1, "Hall 3"), (1, "Room 204")]  # a tie shares the rank
    assert sum(month["complaints"] for month in admin["monthly"]) == 2

    manager = sign_in("manager_a").get(f"{API}/reports").json()
    assert manager["summary"][-1]["total"] == "1"  # only the routed one

    bad = sign_in("admin_a").get(
        f"{API}/reports", params={"from": "2026-02-01", "to": "2026-01-01"}
    )
    assert (bad.status_code, bad.json()["field"]) == (422, "from")


def test_reports_not_allowed(sign_in, world):
    assert sign_in("student_a").get(f"{API}/reports").status_code == 403
    assert sign_in("reviewer_a").get(f"{API}/reports").status_code == 403


def test_profile_counters(sign_in, world):
    approve(sign_in, file_complaint(sign_in, world))
    file_complaint(sign_in, world)
    counts = sign_in("student_a").get(f"{API}/complaints/mine/counts").json()
    assert counts == {"total": 2, "resolved": 0, "pending": 2}
