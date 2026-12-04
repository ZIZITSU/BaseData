"""Notifications through the API (S3-04). Who is notified of what is
tested in db/tests/0017; these check the bell's endpoints and the
scheduler's emails."""

from test_workflow import approve, file_complaint

from app import email, worker

API = "/api/v1"


def test_bell_lists_and_marks_read(sign_in, world):
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)

    student = sign_in("student_a")
    inbox = student.get(f"{API}/notifications").json()
    assert inbox["unread_count"] == 3  # received, under review, approved
    assert inbox["items"][0]["link"] == f"/complaints/{complaint_id}"
    first = inbox["items"][-1]["notification_id"]

    assert student.post(f"{API}/notifications/{first}/read").status_code == 204
    assert student.get(f"{API}/notifications").json()["unread_count"] == 2
    assert student.post(f"{API}/notifications/read").status_code == 204
    assert student.get(f"{API}/notifications").json()["unread_count"] == 0

    # Someone else's notification cannot be marked: nothing changes for them.
    manager = sign_in("manager_a")
    before = manager.get(f"{API}/notifications").json()["unread_count"]
    assert manager.post(f"{API}/notifications/{first}/read").status_code == 204
    assert manager.get(f"{API}/notifications").json()["unread_count"] == before


def test_the_scheduler_emails_notifications(sign_in, world):
    complaint_id = file_complaint(sign_in, world)
    approve(sign_in, complaint_id)
    email.outbox.clear()

    assert worker.send_notification_emails() > 0
    to_student = [m for m in email.outbox if m.to == "student_a@tua.edu"]
    assert any("approved" in m.subject for m in to_student)
    assert f"/complaints/{complaint_id}" in to_student[0].body
    assert worker.send_notification_emails() == 0  # each email goes once


def test_optional_emails_can_be_turned_off(sign_in, world, client):
    student = sign_in("student_a")
    response = student.put(
        f"{API}/notifications/preferences", json={"email_optional_events": False}
    )
    assert response.status_code == 204
    assert student.get(f"{API}/notifications").json()["email_optional_events"] is False
    assert client.get(f"{API}/notifications").status_code == 401
