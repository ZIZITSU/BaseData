"""Review, assignment, field work and the private thread through the API
(S2-01..S2-05). The rules themselves are tested in db/tests/0011-0013; these
tests check that each screen's requests work end to end, with the right
HTTP status and field for each refusal."""

import io

from PIL import Image
from test_complaints import form, jpeg_with_gps

API = "/api/v1"


def file_complaint(sign_in, world, **changes) -> int:
    response = sign_in("student_a").post(f"{API}/complaints", data=form(world, **changes))
    assert response.status_code == 201, response.text
    return response.json()["complaint_id"]


def approve(sign_in, complaint_id: int, **body) -> None:
    reviewer = sign_in("reviewer_a")
    assert reviewer.post(f"{API}/review/{complaint_id}/claim").status_code == 204
    response = reviewer.post(
        f"{API}/review/{complaint_id}/decision", json={"decision": "APPROVED"} | body
    )
    assert response.status_code == 204, response.text


def give_skill(owner, world, worker: str = "worker_a") -> None:
    owner.execute(
        "INSERT INTO worker_skill (institution_id, user_id, category_id) VALUES (%s, %s, %s)",
        (world["TUA"], world[worker], world["electrical_TUA"]),
    )


def test_the_review_queue_is_for_reviewers_and_scoped(sign_in, world, owner):
    complaint_id = file_complaint(sign_in, world)
    sensitive_id = file_complaint(
        sign_in, world, category_id=str(world["harassment_TUA"]), title="Harassment in hall 3"
    )
    reviewer = sign_in("reviewer_a")

    queue = reviewer.get(f"{API}/review/queue").json()
    assert [row["complaint_id"] for row in queue] == [complaint_id]  # FR-REV-07
    assert queue[0]["complainant_name"] == "Student A"

    owner.execute(
        "UPDATE app_user SET is_sensitive_reviewer = true WHERE user_id = %s",
        (world["reviewer_a"],),
    )
    queue = reviewer.get(f"{API}/review/queue").json()
    assert [row["complaint_id"] for row in queue] == [complaint_id, sensitive_id]  # oldest first

    for username in ("student_a", "manager_a", "worker_a"):
        assert sign_in(username).get(f"{API}/review/queue").status_code == 403
    logged = owner.execute(
        "SELECT count(*) AS n FROM action_log WHERE action_type = 'ACCESS_DENIED'"
    ).fetchone()
    assert logged["n"] == 3

    departments = reviewer.get(f"{API}/review/departments").json()
    assert departments == [
        {"department_id": world["facilities_TUA"], "name": "Facilities", "has_manager": True}
    ]


def test_claim_review_and_route(sign_in, world, owner):
    complaint_id = file_complaint(sign_in, world)
    reviewer = sign_in("reviewer_a")

    early = reviewer.post(f"{API}/review/{complaint_id}/decision", json={"decision": "APPROVED"})
    assert (early.status_code, early.json()["detail"]) == (
        409,
        "Claim this complaint before reviewing it",
    )

    assert reviewer.post(f"{API}/review/{complaint_id}/claim").status_code == 204
    claimed = reviewer.get(f"{API}/review/queue").json()[0]
    assert claimed["status"] == "UNDER_REVIEW"
    assert claimed["claimed_by_name"] == "Reviewer A"
    assert claimed["claim_expires_at"] is not None

    # The complainant can no longer edit, only amend (BR-02, FR-SUB-11).
    student = sign_in("student_a")
    assert student.post(f"{API}/complaints/{complaint_id}/withdraw").status_code == 409

    assert reviewer.post(f"{API}/review/{complaint_id}/release").status_code == 204
    assert reviewer.get(f"{API}/review/queue").json()[0]["status"] == "SUBMITTED"
    assert reviewer.post(f"{API}/review/{complaint_id}/claim").status_code == 204

    no_reason = reviewer.post(
        f"{API}/review/{complaint_id}/decision", json={"decision": "DISCARDED"}
    )
    assert (no_reason.status_code, no_reason.json()["field"]) == (422, "reason_code")
    bad_department = reviewer.post(
        f"{API}/review/{complaint_id}/decision",
        json={"decision": "APPROVED", "department_id": 999_999},
    )
    assert (bad_department.status_code, bad_department.json()["field"]) == (422, "department_id")

    response = reviewer.post(
        f"{API}/review/{complaint_id}/decision",
        json={"decision": "APPROVED", "priority": "HIGH", "note": "Seen it myself"},
    )
    assert response.status_code == 204, response.text

    detail = student.get(f"{API}/complaints/{complaint_id}").json()
    assert detail["status"] == "APPROVED"
    assert detail["priority"] == "HIGH"
    assert detail["department_name"] == "Facilities"
    assert (detail["responsible_name"], detail["responsible_role"]) == ("Manager A", "MANAGEMENT")
    assert detail["decision"]["decision"] == "APPROVED"
    assert reviewer.get(f"{API}/review/queue").json() == []


def test_discard_shows_the_reason_to_the_complainant(sign_in, world):
    complaint_id = file_complaint(sign_in, world)
    reviewer = sign_in("reviewer_a")
    reviewer.post(f"{API}/review/{complaint_id}/claim")
    other = reviewer.post(
        f"{API}/review/{complaint_id}/decision",
        json={"decision": "DISCARDED", "reason_code": "OTHER"},
    )
    assert (other.status_code, other.json()["field"]) == (422, "note")
    response = reviewer.post(
        f"{API}/review/{complaint_id}/decision",
        json={"decision": "DISCARDED", "reason_code": "DUPLICATE", "note": "See IUT-2026-000001"},
    )
    assert response.status_code == 204

    detail = sign_in("student_a").get(f"{API}/complaints/{complaint_id}").json()
    assert detail["status"] == "DISCARDED"
    assert detail["decision"] | {"decided_at": None} == {
        "decision": "DISCARDED",
        "reason_code": "DUPLICATE",
        "note": "See IUT-2026-000001",
        "decided_at": None,
    }


def test_management_dashboard_assign_and_reassign(sign_in, world, owner):
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)
    manager = sign_in("manager_a")

    dashboard = manager.get(f"{API}/manage/complaints").json()
    assert dashboard["department_name"] == "Facilities"
    assert dashboard["stats"] == {
        "total": 1,
        "pending": 1,
        "in_progress": 0,
        "resolved": 0,
        "breached": 0,
    }
    row = dashboard["complaints"][0]
    assert (row["status"], row["is_no_capacity"]) == ("APPROVED", True)  # nobody has the skill
    assert manager.get(f"{API}/manage/complaints/{complaint_id}/workers").json() == []

    give_skill(owner, world)
    workers = manager.get(f"{API}/manage/complaints/{complaint_id}/workers").json()
    assert [(w["user_id"], w["is_suggested"], w["load"]) for w in workers] == [
        (world["worker_a"], True, 0)
    ]

    empty_task = manager.post(
        f"{API}/manage/complaints/{complaint_id}/assign",
        json={"worker_id": world["worker_a"], "task_description": " "},
    )
    assert (empty_task.status_code, empty_task.json()["field"]) == (422, "task_description")
    wrong_worker = manager.post(
        f"{API}/manage/complaints/{complaint_id}/assign",
        json={"worker_id": world["student_c"], "task_description": "Fix the projector"},
    )
    assert (wrong_worker.status_code, wrong_worker.json()["field"]) == (422, "worker_id")

    assigned = manager.post(
        f"{API}/manage/complaints/{complaint_id}/assign",
        json={"worker_id": world["worker_a"], "task_description": "Fix the projector"},
    )
    assert assigned.status_code == 204, assigned.text
    row = manager.get(f"{API}/manage/complaints").json()["complaints"][0]
    assert (row["status"], row["assignee_name"], row["is_no_capacity"]) == (
        "ASSIGNED",
        "Worker A",
        False,
    )
    assert manager.get(f"{API}/manage/complaints").json()["stats"]["in_progress"] == 1

    unassign = manager.post(f"{API}/manage/complaints/{complaint_id}/unassign", json={"note": ""})
    assert (unassign.status_code, unassign.json()["field"]) == (422, "note")
    assert (
        manager.post(
            f"{API}/manage/complaints/{complaint_id}/unassign", json={"note": "Needs a contractor"}
        ).status_code
        == 204
    )
    detail = manager.get(f"{API}/complaints/{complaint_id}").json()
    assert (detail["status"], detail["responsible_name"]) == ("APPROVED", "Manager A")

    # Only Management uses the dashboard, and only for their department.
    for username in ("worker_a", "reviewer_a", "student_a"):
        assert sign_in(username).get(f"{API}/manage/complaints").status_code == 403
    assert (
        sign_in("worker_a")
        .post(
            f"{API}/manage/complaints/{complaint_id}/assign",
            json={"worker_id": world["worker_a"], "task_description": "x"},
        )
        .status_code
        == 403
    )


def test_worker_starts_reports_progress_and_marks_fixed(sign_in, world, owner):
    complaint_id = file_complaint(sign_in, world)
    give_skill(owner, world)
    approve(sign_in, complaint_id)
    sign_in("manager_a").post(
        f"{API}/manage/complaints/{complaint_id}/assign",
        json={"worker_id": world["worker_a"], "task_description": "Fix the projector"},
    )
    worker = sign_in("worker_a")

    tasks = worker.get(f"{API}/tasks").json()
    assert [(t["complaint_id"], t["status"], t["task_description"]) for t in tasks] == [
        (complaint_id, "OPEN", "Fix the projector")
    ]
    order_id = tasks[0]["work_order_id"]
    assert sign_in("student_a").get(f"{API}/tasks").status_code == 403

    early = worker.post(f"{API}/tasks/{order_id}/fixed", data={"note": "Done"})
    assert (early.status_code, early.json()["detail"]) == (
        409,
        "Start the work before marking it fixed",
    )
    assert worker.post(f"{API}/tasks/{order_id}/start").status_code == 204

    # A progress note with a photo: its GPS position is removed (FR-PRV-03).
    progress = worker.post(
        f"{API}/complaints/{complaint_id}/messages",
        data={"body": "Parts ordered"},
        files=[("files", ("lamp.jpg", jpeg_with_gps(), "image/jpeg"))],
    )
    assert progress.status_code == 201, progress.text

    no_note = worker.post(f"{API}/tasks/{order_id}/fixed", data={"note": " "})
    assert (no_note.status_code, no_note.json()["field"]) == (422, "note")
    fixed = worker.post(
        f"{API}/tasks/{order_id}/fixed",
        data={"note": "New lamp fitted and tested"},
        files=[("files", ("after.jpg", jpeg_with_gps(), "image/jpeg"))],
    )
    assert fixed.status_code == 201, fixed.text
    assert worker.get(f"{API}/tasks").json() == []

    student = sign_in("student_a")
    detail = student.get(f"{API}/complaints/{complaint_id}").json()
    assert detail["status"] == "AWAITING_VERIFICATION"
    messages = [(m["author_name"], m["body"], len(m["attachments"])) for m in detail["messages"]]
    assert messages == [
        ("Worker A", "Parts ordered", 1),
        ("Worker A", "New lamp fitted and tested", 1),
    ]

    photo = detail["messages"][0]["attachments"][0]
    download = student.get(f"{API}/complaints/{complaint_id}/attachments/{photo['attachment_id']}")
    assert download.status_code == 200
    assert Image.open(io.BytesIO(download.content)).getexif().get_ifd(0x8825) == {}

    # Another worker cannot touch the order (BR-10).
    owner.execute(
        "INSERT INTO app_user (institution_id, department_id, username, full_name, email, role,"
        " status, password_hash) SELECT institution_id, department_id, 'worker_z', 'Worker Z',"
        " 'worker_z@tua.edu', 'WORKER', 'ACTIVE', password_hash FROM app_user WHERE user_id = %s",
        (world["worker_a"],),
    )
    # Another worker's order is out of their sight (S3-05): not found.
    assert sign_in("worker_z").post(f"{API}/tasks/{order_id}/start").status_code == 404


def test_thread_internal_notes_amendments_and_anonymity(sign_in, world, owner):
    complaint_id = file_complaint(sign_in, world, is_anonymous="true")
    student = sign_in("student_a")

    early = student.post(f"{API}/complaints/{complaint_id}/amendments", data={"body": "More"})
    assert early.status_code == 409  # edit instead, until review starts

    approve(sign_in, complaint_id)
    manager = sign_in("manager_a")
    reviewer = sign_in("reviewer_a")

    assert (
        student.post(
            f"{API}/complaints/{complaint_id}/messages", data={"body": "Any news?"}
        ).status_code
        == 201
    )
    assert (
        student.post(
            f"{API}/complaints/{complaint_id}/messages", data={"body": "x", "thread": "INTERNAL"}
        ).status_code
        == 403
    )
    assert (
        manager.post(
            f"{API}/complaints/{complaint_id}/messages",
            data={"body": "Waiting for the contractor", "thread": "INTERNAL"},
        ).status_code
        == 201
    )
    too_many = manager.post(
        f"{API}/complaints/{complaint_id}/messages",
        data={"body": "Photos"},
        files=[("files", (f"{i}.jpg", jpeg_with_gps(), "image/jpeg")) for i in range(4)],
    )
    assert (too_many.status_code, too_many.json()["field"]) == (422, "files")
    amendment = student.post(
        f"{API}/complaints/{complaint_id}/amendments",
        data={"body": "It started again this morning"},
        files=[("files", ("again.jpg", jpeg_with_gps(), "image/jpeg"))],
    )
    assert amendment.status_code == 201, amendment.text

    def thread(browser):
        detail = browser.get(f"{API}/complaints/{complaint_id}").json()
        return [(m["thread"], m["author_name"], m["body"]) for m in detail["messages"]]

    assert thread(student) == [
        ("PRIVATE", "Student A", "Any news?"),
        ("AMENDMENT", "Student A", "It started again this morning"),
    ]
    assert thread(manager) == [
        ("PRIVATE", "Complainant", "Any news?"),
        ("INTERNAL", "Manager A", "Waiting for the contractor"),
        ("AMENDMENT", "Complainant", "It started again this morning"),
    ]
    assert thread(reviewer)[0] == ("PRIVATE", "Student A", "Any news?")
    assert manager.get(f"{API}/complaints/{complaint_id}").json()["complainant_name"] is None
    assert (
        reviewer.get(f"{API}/complaints/{complaint_id}").json()["complainant_name"] == "Student A"
    )

    # Editing within 5 minutes; not someone else's; not after 5 minutes.
    mine = student.get(f"{API}/complaints/{complaint_id}").json()["messages"][0]
    assert mine["can_edit"] is True
    edited = student.put(
        f"{API}/complaints/{complaint_id}/messages/{mine['comment_id']}",
        json={"body": "Any news, please?"},
    )
    assert edited.status_code == 204
    assert (
        manager.put(
            f"{API}/complaints/{complaint_id}/messages/{mine['comment_id']}", json={"body": "x"}
        ).status_code
        == 403
    )
    owner.execute(
        "UPDATE comment SET created_at = now() - interval '6 minutes' WHERE comment_id = %s",
        (mine["comment_id"],),
    )
    late = student.put(
        f"{API}/complaints/{complaint_id}/messages/{mine['comment_id']}", json={"body": "y"}
    )
    assert late.status_code == 409

    # Out of scope: another complainant and the Admin see nothing.
    for username in ("student_c", "admin_a"):
        other = sign_in(username)
        assert other.get(f"{API}/complaints/{complaint_id}").status_code == 404
        assert other.post(
            f"{API}/complaints/{complaint_id}/messages", data={"body": "Hi"}
        ).status_code in (403, 404)


def test_reviewer_makes_a_public_complaint_private(sign_in, world):
    complaint_id = file_complaint(sign_in, world)  # filed PUBLIC
    reviewer = sign_in("reviewer_a")
    no_reason = reviewer.post(f"{API}/complaints/{complaint_id}/private", json={"reason": ""})
    assert (no_reason.status_code, no_reason.json()["field"]) == (422, "reason")
    assert (
        reviewer.post(
            f"{API}/complaints/{complaint_id}/private", json={"reason": "Names a student"}
        ).status_code
        == 204
    )
    detail = sign_in("student_a").get(f"{API}/complaints/{complaint_id}").json()
    assert detail["visibility"] == "PRIVATE"
    again = reviewer.post(f"{API}/complaints/{complaint_id}/private", json={"reason": "x"})
    assert again.status_code == 409
    assert (
        sign_in("student_a")
        .post(f"{API}/complaints/{complaint_id}/private", json={"reason": "x"})
        .status_code
        == 403
    )
