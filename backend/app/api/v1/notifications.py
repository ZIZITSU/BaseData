"""In-app notifications (S3-04; FR-NOT-01..03, FR-NOT-05). trg_notify
(0027_notifications) writes them from the action log; the bell polls
this list. Row-level security limits every query to the user's own."""

from datetime import datetime

from fastapi import APIRouter, status
from pydantic import BaseModel

from app.db import Conn
from app.session import User

router = APIRouter(prefix="/notifications", tags=["notifications"])


class Notification(BaseModel):
    notification_id: int
    complaint_id: int | None
    message: str
    link: str
    created_at: datetime
    read_at: datetime | None
    # FAILED: the email could not be delivered for 24 hours (FR-NOT-05).
    email_status: str


class Inbox(BaseModel):
    unread_count: int
    # The newest notification's id: the screens refresh when it changes.
    latest_id: int | None
    email_optional_events: bool
    items: list[Notification]


class EmailPreference(BaseModel):
    email_optional_events: bool


@router.get("")
def inbox(_: User, conn: Conn) -> Inbox:
    """The 30 newest notifications and the unread count."""
    counts = conn.execute(
        "SELECT count(*) FILTER (WHERE read_at IS NULL) AS unread_count,"
        " max(notification_id) AS latest_id FROM notification"
    ).fetchone()
    preference = conn.execute(
        "SELECT email_optional_events FROM app_user WHERE user_id = app_user_id()"
    ).fetchone()
    items = conn.execute(
        "SELECT notification_id, complaint_id, message, link, created_at, read_at, email_status"
        " FROM notification ORDER BY notification_id DESC LIMIT 30"
    ).fetchall()
    return Inbox(**counts, **preference, items=items)


@router.post("/read", status_code=status.HTTP_204_NO_CONTENT)
def mark_all_read(_: User, conn: Conn) -> None:
    conn.execute("CALL mark_notifications_read()")


@router.post("/{notification_id}/read", status_code=status.HTTP_204_NO_CONTENT)
def mark_read(notification_id: int, _: User, conn: Conn) -> None:
    conn.execute("CALL mark_notifications_read(%s)", (notification_id,))


@router.put("/preferences", status_code=status.HTTP_204_NO_CONTENT)
def set_preference(body: EmailPreference, _: User, conn: Conn) -> None:
    """FR-NOT-03: optional emails on or off; mandatory ones always go."""
    conn.execute("CALL set_email_preference(%s)", (body.email_optional_events,))
