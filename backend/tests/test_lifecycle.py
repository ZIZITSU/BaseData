"""The lifecycle after review through the API (S3-01): verify a fix,
confirm, reopen, re-review, priority, and the scheduler's auto-close. The
rules are tested in db/tests/0014; these check each request end to end."""

from test_workflow import approve, file_complaint, give_skill

from app import worker

API = "/api/v1"


def fixed_complaint(sign_in, world, owner) -> int:
    """A complaint approved, assigned to worker_a and marked fixed."""
    give_skill(owner, world)
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)
    manager = sign_in("manager_a")
    response = manager.post(
        f"{API}/manage/complaints/{complaint_id}/assign",
        json={"worker_id": world["worker_a"], "task_description": "Replace the socket"},
    )
    assert response.status_code == 204, response.text
    mark_fixed(sign_in, start=True)
    return complaint_id


def mark_fixed(sign_in, start: bool = False) -> None:
    worker_browser = sign_in("worker_a")
    order = worker_browser.get(f"{API}/tasks").json()[0]["work_order_id"]
    if start:
        assert worker_browser.post(f"{API}/tasks/{order}/start").status_code == 204
    response = worker_browser.post(f"{API}/tasks/{order}/fixed", data={"note": "Socket replaced"})
    assert response.status_code == 201, response.text


def status_of(owner, complaint_id: int) -> str:
    return owner.execute(
        "SELECT status FROM complaint WHERE complaint_id = %s", (complaint_id,)
    ).fetchone()["status"]


def test_reject_then_accept_the_fix_and_confirm(sign_in, world, owner):
    complaint_id = fixed_complaint(sign_in, world, owner)
    manager = sign_in("manager_a")

    missing = manager.post(f"{API}/complaints/{complaint_id}/resolve", json={"accept": False})
    assert (missing.status_code, missing.json()["field"]) == (422, "note")
    assert (
        sign_in("worker_a")
        .post(f"{API}/complaints/{complaint_id}/resolve", json={"accept": True, "note": "Done"})
        .status_code
        == 403
    )  # only Management verifies

    rejected = manager.post(
        f"{API}/complaints/{complaint_id}/resolve", json={"accept": False, "note": "Still sparks"}
    )
    assert rejected.status_code == 204
    assert status_of(owner, complaint_id) == "IN_PROGRESS"
    assert sign_in("worker_a").get(f"{API}/tasks").json()[0]["status"] == "IN_PROGRESS"

    mark_fixed(sign_in)
    accepted = manager.post(
        f"{API}/complaints/{complaint_id}/resolve",
        json={"accept": True, "note": "New socket fitted"},
    )
    assert accepted.status_code == 204
    detail = sign_in("student_a").get(f"{API}/complaints/{complaint_id}").json()
    assert (detail["status"], detail["resolution_summary"]) == ("RESOLVED", "New socket fitted")

    assert manager.post(f"{API}/complaints/{complaint_id}/confirm").status_code == 403
    assert sign_in("student_a").post(f"{API}/complaints/{complaint_id}/confirm").status_code == 204
    assert status_of(owner, complaint_id) == "CLOSED"
    again = sign_in("student_a").post(f"{API}/complaints/{complaint_id}/confirm")
    assert again.status_code == 409


def test_reopen_within_seven_days(sign_in, world, owner):
    complaint_id = fixed_complaint(sign_in, world, owner)
    sign_in("manager_a").post(
        f"{API}/complaints/{complaint_id}/resolve", json={"accept": True, "note": "Fixed"}
    )
    student = sign_in("student_a")

    no_reason = student.post(f"{API}/complaints/{complaint_id}/reopen", json={})
    assert (no_reason.status_code, no_reason.json()["field"]) == (422, "note")
    assert (
        student.post(
            f"{API}/complaints/{complaint_id}/reopen", json={"reason": "It sparks again"}
        ).status_code
        == 204
    )
    assert status_of(owner, complaint_id) == "APPROVED"

    # Through the state table again, then resolved 8 days ago.
    for step in ("ASSIGNED", "IN_PROGRESS", "AWAITING_VERIFICATION"):
        owner.execute(
            "UPDATE complaint SET status = %s WHERE complaint_id = %s", (step, complaint_id)
        )
    owner.execute(
        "UPDATE complaint SET status = 'RESOLVED', resolved_at = now() - interval '8 days'"
        " WHERE complaint_id = %s",
        (complaint_id,),
    )
    late = student.post(f"{API}/complaints/{complaint_id}/reopen", json={"reason": "Again"})
    assert late.status_code == 409
    assert "within 7 days" in late.json()["detail"]


def test_priority_rules(sign_in, world):
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)

    raised = sign_in("reviewer_a").post(
        f"{API}/complaints/{complaint_id}/priority", json={"priority": "URGENT"}
    )
    assert raised.status_code == 204
    lowered = sign_in("reviewer_a").post(
        f"{API}/complaints/{complaint_id}/priority", json={"priority": "LOW", "note": "Minor"}
    )
    assert lowered.status_code == 403  # BR-12: only Management lowers
    no_note = sign_in("manager_a").post(
        f"{API}/complaints/{complaint_id}/priority", json={"priority": "LOW"}
    )
    assert (no_note.status_code, no_note.json()["field"]) == (422, "note")
    assert (
        sign_in("student_a")
        .post(f"{API}/complaints/{complaint_id}/priority", json={"priority": "HIGH"})
        .status_code
        == 403
    )


def test_re_review_goes_to_a_different_reviewer(sign_in, world, owner):
    complaint_id = file_complaint(sign_in, world)
    reviewer = sign_in("reviewer_a")
    reviewer.post(f"{API}/review/{complaint_id}/claim")
    reviewer.post(
        f"{API}/review/{complaint_id}/decision",
        json={"decision": "DISCARDED", "reason_code": "INSUFFICIENT_DETAIL"},
    )

    student = sign_in("student_a")
    assert (
        student.post(
            f"{API}/complaints/{complaint_id}/re-review", json={"reason": "Photos added"}
        ).status_code
        == 204
    )
    assert status_of(owner, complaint_id) == "SUBMITTED"
    refused = reviewer.post(f"{API}/review/{complaint_id}/claim")
    assert refused.status_code == 409
    assert "different reviewer" in refused.json()["detail"]


def test_the_scheduler_closes_old_resolutions(sign_in, world, owner):
    complaint_id = fixed_complaint(sign_in, world, owner)
    sign_in("manager_a").post(
        f"{API}/complaints/{complaint_id}/resolve", json={"accept": True, "note": "Fixed"}
    )
    owner.execute(
        "UPDATE complaint SET resolved_at = now() - interval '8 days' WHERE complaint_id = %s",
        (complaint_id,),
    )
    worker.run_once()
    assert status_of(owner, complaint_id) == "CLOSED"


def test_overdue_complaints_escalate_to_the_admin(sign_in, world, owner):
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)
    manager = sign_in("manager_a")
    row = manager.get(f"{API}/manage/complaints").json()["complaints"][0]
    assert row["sla_used_pct"] is not None and row["escalation_level"] == 0

    # Unassigned long after its deadline: level 1, then level 2 four
    # working hours after level 1.
    owner.execute(
        "UPDATE complaint SET sla_started_at = now() - interval '60 days',"
        " resolution_due_at = now() - interval '40 days', escalation_level = 1,"
        " escalated_at = now() - interval '30 days' WHERE complaint_id = %s",
        (complaint_id,),
    )
    worker.run_once()

    admin = sign_in("admin_a")
    escalations = admin.get(f"{API}/admin/escalations").json()
    assert [e["complaint_id"] for e in escalations] == [complaint_id]
    assert manager.get(f"{API}/admin/escalations").status_code == 403
