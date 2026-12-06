"""The action log through the API (S3-03): timeline, chain checks and the
public receipt check. The rules are tested in db/tests/0016."""

from test_workflow import approve, file_complaint

API = "/api/v1"


def test_timeline_is_filtered_for_the_viewer(sign_in, world):
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)

    student = sign_in("student_a").get(f"{API}/complaints/{complaint_id}/timeline")
    assert student.status_code == 200
    assert [e["action_type"] for e in student.json()] == ["SUBMITTED", "APPROVED"]
    assert all(e["details"] == {} for e in student.json())

    reviewer = sign_in("reviewer_a").get(f"{API}/complaints/{complaint_id}/timeline").json()
    assert [e["action_type"] for e in reviewer] == ["SUBMITTED", "CLAIMED", "APPROVED"]

    outsider = sign_in("worker_a").get(f"{API}/complaints/{complaint_id}/timeline")
    assert outsider.status_code == 404


def test_admin_checks_the_chain(sign_in, world):
    file_complaint(sign_in, world)
    admin = sign_in("admin_a")
    check = admin.post(f"{API}/admin/log-checks")
    assert check.status_code == 200, check.text
    assert check.json()["broken_log_id"] is None and len(check.json()["head_hash"]) == 64
    assert [c["check_id"] for c in admin.get(f"{API}/admin/log-checks").json()] == [
        check.json()["check_id"]
    ]
    assert sign_in("manager_a").post(f"{API}/admin/log-checks").status_code == 403
    assert sign_in("manager_a").get(f"{API}/admin/log-checks").status_code == 403


def test_anyone_with_a_receipt_verifies_it(sign_in, world, client):
    complaint_id = file_complaint(sign_in, world)
    detail = sign_in("student_a").get(f"{API}/complaints/{complaint_id}").json()
    client.cookies.clear()

    good = client.post(
        f"{API}/receipts/verify",
        json={"public_ref": detail["public_ref"], "receipt_hash": detail["receipt_hash"]},
    )
    assert good.status_code == 200, good.text
    assert good.json()["is_unchanged"] is True
    assert "title" not in good.json()

    wrong = client.post(
        f"{API}/receipts/verify",
        json={"public_ref": detail["public_ref"], "receipt_hash": "a" * 64},
    )
    assert wrong.status_code == 404
