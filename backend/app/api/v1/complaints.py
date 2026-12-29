"""Complaints: filing, editing and withdrawing one's own (S1-04, S1-05;
FR-SUB-01..10/13, UC-03, UC-04), and for everyone who may work on one
(can_access_complaint): the detail page, the private thread and internal
notes, amendments and files (S2-02, S2-05; FR-SUB-11, FR-COM-01..05).

The routines in 0015, 0020 and 0021 decide what is allowed and who sees
what; v_complaint_overview applies the anonymity rule (BR-07).
"""

from datetime import UTC, datetime
from typing import Annotated, Literal

from fastapi import APIRouter, File, Form, UploadFile, status
from fastapi.responses import FileResponse
from psycopg import Connection
from pydantic import BaseModel

from app.ai_intake import Suggestion
from app.config import get_settings
from app.db import Conn
from app.email import send_email
from app.errors import api_error
from app.files import StoredFile, delete_stored, store_upload, stored_path
from app.session import User

router = APIRouter(prefix="/complaints", tags=["complaints"])


class ComplaintSummary(BaseModel):
    complaint_id: int
    public_ref: str
    title: str
    category_name: str
    status: str
    visibility: str
    is_anonymous: bool
    created_at: datetime
    updated_at: datetime


class Receipt(BaseModel):
    complaint_id: int
    public_ref: str
    title: str
    status: str
    visibility: str
    receipt_hash: str
    created_at: datetime


class Revision(BaseModel):
    revision_no: int
    title: str
    description: str
    category_name: str
    location: str | None
    edited_at: datetime


class Attachment(BaseModel):
    attachment_id: int
    kind: str
    file_name: str
    mime_type: str
    size_bytes: int
    duration_seconds: float | None
    created_at: datetime


class Overview(BaseModel):
    """One row of v_complaint_overview: what the staff screens list."""

    complaint_id: int
    public_ref: str
    title: str
    description: str
    location: str | None
    status: str
    visibility: str
    is_anonymous: bool
    priority: str
    is_no_capacity: bool
    category_id: int
    category_name: str
    is_sensitive: bool
    department_id: int | None
    department_name: str | None
    # None on an anonymous complaint for Management and Workers (BR-07).
    complainant_name: str | None
    claimed_by_id: int | None
    claimed_by_name: str | None
    claim_expires_at: datetime | None
    responsible_user_id: int | None
    responsible_name: str | None
    responsible_role: str | None
    work_order_id: int | None
    assignee_id: int | None
    assignee_name: str | None
    review_due_at: datetime | None
    resolution_due_at: datetime | None
    escalation_level: int
    # Share of the running phase's SLA used (S3-02); None when none runs.
    sla_used_pct: float | None
    # FR-PUB-04: upvotes at the institution's threshold.
    is_trending: bool
    upvote_count: int
    message_count: int
    created_at: datetime
    updated_at: datetime


OVERVIEW = "SELECT * FROM v_complaint_overview"


class Decision(BaseModel):
    decision: str
    reason_code: str | None
    note: str | None
    decided_at: datetime


class Message(BaseModel):
    comment_id: int
    # PRIVATE (thread), INTERNAL (staff only) or AMENDMENT.
    thread: str
    body: str
    created_at: datetime
    edited_at: datetime | None
    # "Complainant" on an anonymous complaint for Management and Workers.
    author_name: str | None
    author_role: str | None
    is_mine: bool
    can_edit: bool
    attachments: list[Attachment]


class ReviewSuggestion(Suggestion):
    category_name: str | None = None


class ComplaintDetail(Overview):
    intake_suggestion: ReviewSuggestion | None = None
    receipt_hash: str
    resolution_summary: str | None
    resolved_at: datetime | None
    closed_at: datetime | None
    reopen_count: int
    revisions: list[Revision]
    # The complaint's own files; files on messages are on the messages.
    attachments: list[Attachment]
    decision: Decision | None
    messages: list[Message]


class Created(BaseModel):
    id: int


class MessageEdit(BaseModel):
    body: str


class PrivateReason(BaseModel):
    reason: str


class ComplaintEdit(BaseModel):
    title: str
    description: str
    category_id: int
    location: str | None = None


@router.get("/mine")
def my_complaints(_: User, conn: Conn) -> list[ComplaintSummary]:
    """The signed-in user's own complaints, newest first."""
    return conn.execute(
        "SELECT c.complaint_id, c.public_ref, c.title, cat.name AS category_name, c.status,"
        " c.visibility, c.is_anonymous, c.created_at, c.updated_at"
        " FROM complaint c JOIN category cat USING (category_id)"
        " WHERE c.complainant_id = app_user_id() ORDER BY c.created_at DESC, c.complaint_id DESC"
    ).fetchall()


class ComplaintCounts(BaseModel):
    total: int
    resolved: int
    pending: int


@router.get("/mine/counts")
def my_complaint_counts(_: User, conn: Conn) -> ComplaintCounts:
    """FR-RPT-02: the profile counters."""
    return conn.execute("SELECT * FROM my_complaint_counts()").fetchone()


@router.post("", status_code=status.HTTP_201_CREATED)
def file_complaint(
    user: User,
    conn: Conn,
    title: Annotated[str, Form()],
    description: Annotated[str, Form()],
    category_id: Annotated[int, Form()],
    visibility: Annotated[Literal["PUBLIC", "PRIVATE"], Form()] = "PRIVATE",
    is_anonymous: Annotated[bool, Form()] = False,
    location: Annotated[str | None, Form()] = None,
    files: Annotated[list[UploadFile] | None, File()] = None,
    voice: Annotated[UploadFile | None, File()] = None,
    suggestion_id: Annotated[int | None, Form()] = None,
    suggestion_applied: Annotated[bool, Form()] = False,
) -> Receipt:
    """UC-03: file a complaint with up to 5 files (one may be a voice
    message). Everything is saved together or not at all; the receipt is
    emailed afterwards."""
    uploads = real_uploads(files)
    voice = voice if voice and (voice.filename or voice.size) else None
    if len(uploads) + (voice is not None) > 5:
        raise api_error(422, "You can attach at most 5 files", "files")

    row = conn.execute(
        "CALL submit_complaint(%s, %s, %s, %s, %s, %s, NULL, NULL)",
        (category_id, title, description, location, visibility, is_anonymous),
    ).fetchone()
    complaint_id = row["p_complaint_id"]

    stored: list[StoredFile] = []
    try:
        if suggestion_id is not None:
            conn.execute(
                "UPDATE intake_suggestion SET complaint_id = %s, outcome = CASE"
                " WHEN NOT %s THEN 'IGNORED'"
                " WHEN suggestion->>'title' = %s AND suggestion->>'description' = %s"
                " AND (suggestion->>'category_id' IS NULL OR suggestion->>'category_id' = %s)"
                " THEN 'APPLIED' ELSE 'EDITED' END"
                " WHERE suggestion_id = %s AND user_id = app_user_id() AND complaint_id IS NULL",
                (
                    complaint_id,
                    suggestion_applied,
                    title.strip(),
                    description.strip(),
                    str(category_id),
                    suggestion_id,
                ),
            )
        for upload in uploads:
            stored.append(store_upload(upload))
        if voice is not None:
            stored.append(store_upload(voice, voice=True))
        for f in stored:
            conn.execute(
                "SELECT add_attachment(%s, %s, %s, %s, %s, %s::numeric, %s, %s)",
                (
                    complaint_id,
                    f.kind,
                    f.file_name,
                    f.mime_type,
                    f.size_bytes,
                    f.duration_seconds,
                    f.storage_key,
                    f.sha256,
                ),
            )
        receipt = conn.execute(
            "SELECT complaint_id, public_ref, title, status, visibility, receipt_hash, created_at"
            " FROM complaint WHERE complaint_id = %s",
            (complaint_id,),
        ).fetchone()
        conn.commit()
    except BaseException:
        delete_stored(stored)
        raise

    send_receipt(user.email, user.full_name, receipt)
    return receipt


def send_receipt(email: str, full_name: str, receipt: dict) -> None:
    """FR-SUB-08: the emailed receipt with the readable ID and the hash of
    the original submission."""
    submitted = receipt["created_at"].astimezone(UTC).strftime("%Y-%m-%d %H:%M UTC")
    link = f"{get_settings().web_base_url}/complaints/{receipt['complaint_id']}"
    send_email(
        email,
        f"Complaint received: {receipt['public_ref']}",
        f"Hello {full_name},\n\nWe received your complaint.\n\n"
        f"Complaint ID: {receipt['public_ref']}\n"
        f"Title: {receipt['title']}\n"
        f"Submitted: {submitted}\n"
        f"Receipt hash (SHA-256): {receipt['receipt_hash']}\n\n"
        f"Follow it here: {link}\n",
    )


def real_uploads(files: list[UploadFile] | None) -> list[UploadFile]:
    """Browsers send an empty part for an empty file input."""
    return [f for f in files or [] if f.filename or f.size]


def overview(conn: Connection, complaint_id: int) -> dict:
    """The complaint, if the signed-in user may work on it; else 404."""
    row = conn.execute(OVERVIEW + " WHERE complaint_id = %s", (complaint_id,)).fetchone()
    if row is None:
        raise api_error(404, "Complaint not found")
    return row


ATTACHMENT_COLUMNS = (
    "attachment_id, kind, file_name, mime_type, size_bytes, duration_seconds, created_at"
)


@router.get("/{complaint_id}")
def get_complaint(complaint_id: int, user: User, conn: Conn) -> ComplaintDetail:
    """Everything about one complaint for anyone who may work on it: the
    complainant, the Complaint Authority, the department's Management and
    the assigned worker. Revisions stay visible (FR-SUB-09)."""
    complaint = overview(conn, complaint_id)
    if user.role == "AUTHORITY":
        saved = conn.execute(
            "SELECT s.suggestion, cat.name AS category_name FROM intake_suggestion s"
            " LEFT JOIN category cat ON cat.category_id = (s.suggestion->>'category_id')::bigint"
            " WHERE s.complaint_id = %s ORDER BY s.suggestion_id DESC LIMIT 1",
            (complaint_id,),
        ).fetchone()
        if saved:
            complaint["intake_suggestion"] = saved["suggestion"] | {
                "category_name": saved["category_name"]
            }
    complaint |= conn.execute(
        "SELECT receipt_hash, resolution_summary, resolved_at, closed_at, reopen_count"
        " FROM complaint WHERE complaint_id = %s",
        (complaint_id,),
    ).fetchone()
    complaint["revisions"] = conn.execute(
        "SELECT r.revision_no, r.title, r.description, cat.name AS category_name, r.location,"
        "       r.edited_at"
        " FROM complaint_revision r JOIN category cat USING (category_id)"
        " WHERE r.complaint_id = %s ORDER BY r.revision_no",
        (complaint_id,),
    ).fetchall()
    attachments = conn.execute(
        f"SELECT comment_id, {ATTACHMENT_COLUMNS} FROM attachment"
        " WHERE complaint_id = %s ORDER BY attachment_id",
        (complaint_id,),
    ).fetchall()
    complaint["attachments"] = [a for a in attachments if a["comment_id"] is None]
    complaint["decision"] = conn.execute(
        "SELECT decision, reason_code, note, decided_at FROM review_decision"
        " WHERE complaint_id = %s ORDER BY decided_at DESC, review_id DESC LIMIT 1",
        (complaint_id,),
    ).fetchone()
    messages = conn.execute("SELECT * FROM complaint_thread(%s)", (complaint_id,)).fetchall()
    for message in messages:
        message["attachments"] = [
            a for a in attachments if a["comment_id"] == message["comment_id"]
        ]
    complaint["messages"] = messages
    return complaint


def record_comment_files(
    conn: Connection, comment_id: int, uploads: list[UploadFile], stored: list[StoredFile]
) -> None:
    """Check, clean and store each file, then record it on the message.
    Files saved so far are appended to `stored`, so the caller can remove
    them if anything fails."""
    for upload in uploads:
        f = store_upload(upload)
        stored.append(f)
        conn.execute(
            "SELECT add_comment_attachment(%s, %s, %s, %s, %s, %s::numeric, %s, %s)",
            (
                comment_id,
                f.kind,
                f.file_name,
                f.mime_type,
                f.size_bytes,
                f.duration_seconds,
                f.storage_key,
                f.sha256,
            ),
        )


def save_with_files(conn: Connection, create_sql: str, params: tuple, uploads: list) -> int:
    """Run the routine that creates a message (returning its id), attach
    the files and commit; on any failure remove the saved files."""
    stored: list[StoredFile] = []
    try:
        comment_id = conn.execute(create_sql, params).fetchone()["id"]
        record_comment_files(conn, comment_id, uploads, stored)
        conn.commit()
    except BaseException:
        delete_stored(stored)
        raise
    return comment_id


@router.post("/{complaint_id}/messages", status_code=status.HTTP_201_CREATED)
def post_message(
    complaint_id: int,
    _: User,
    conn: Conn,
    body: Annotated[str, Form()],
    thread: Annotated[Literal["PRIVATE", "INTERNAL"], Form()] = "PRIVATE",
    files: Annotated[list[UploadFile] | None, File()] = None,
) -> Created:
    """FR-COM-01/02/04: a message in the private thread, or an internal
    note for staff, with up to 3 files (e.g. a worker's progress photos)."""
    uploads = real_uploads(files)
    if len(uploads) > 3:
        raise api_error(422, "A message can carry at most 3 files", "files")
    comment_id = save_with_files(
        conn, "SELECT add_comment(%s, %s, %s) AS id", (complaint_id, thread, body), uploads
    )
    return Created(id=comment_id)


@router.put("/{complaint_id}/messages/{comment_id}", status_code=status.HTTP_204_NO_CONTENT)
def edit_message(
    complaint_id: int, comment_id: int, edit: MessageEdit, _: User, conn: Conn
) -> None:
    """FR-COM-04: the author may correct a message within 5 minutes."""
    found = conn.execute(
        "SELECT 1 FROM comment WHERE comment_id = %s AND complaint_id = %s",
        (comment_id, complaint_id),
    ).fetchone()
    if found is None:
        raise api_error(404, "Message not found")
    conn.execute("CALL edit_comment(%s, %s)", (comment_id, edit.body))


@router.post("/{complaint_id}/amendments", status_code=status.HTTP_201_CREATED)
def add_amendment(
    complaint_id: int,
    _: User,
    conn: Conn,
    body: Annotated[str, Form()],
    files: Annotated[list[UploadFile] | None, File()] = None,
) -> Created:
    """FR-SUB-11: after review has started the complainant adds to the
    complaint (text and up to 5 more files in all) instead of editing it."""
    uploads = real_uploads(files)
    if len(uploads) > 5:
        raise api_error(422, "Amendments can add at most 5 files in all", "files")
    comment_id = save_with_files(
        conn, "SELECT add_amendment(%s, %s) AS id", (complaint_id, body), uploads
    )
    return Created(id=comment_id)


@router.post("/{complaint_id}/private", status_code=status.HTTP_204_NO_CONTENT)
def make_private(complaint_id: int, body: PrivateReason, _: User, conn: Conn) -> None:
    """FR-REV-06: a reviewer makes a public complaint private, with a reason."""
    conn.execute("CALL make_complaint_private(%s, %s)", (complaint_id, body.reason))


@router.put("/{complaint_id}", status_code=status.HTTP_204_NO_CONTENT)
def edit_complaint(complaint_id: int, body: ComplaintEdit, _: User, conn: Conn) -> None:
    """FR-SUB-09: only while SUBMITTED; stored as a new revision."""
    conn.execute(
        "CALL edit_complaint(%s, %s, %s, %s, %s)",
        (complaint_id, body.title, body.description, body.category_id, body.location),
    )


@router.post("/{complaint_id}/withdraw", status_code=status.HTTP_204_NO_CONTENT)
def withdraw_complaint(complaint_id: int, _: User, conn: Conn) -> None:
    """FR-SUB-10: only while SUBMITTED. The complaint is kept as WITHDRAWN."""
    conn.execute("CALL withdraw_complaint(%s)", (complaint_id,))


@router.get("/{complaint_id}/attachments/{attachment_id}")
def download_attachment(complaint_id: int, attachment_id: int, _: User, conn: Conn) -> FileResponse:
    """Anyone who may work on the complaint; row-level security also hides
    files on internal notes from the complainant."""
    overview(conn, complaint_id)
    row = conn.execute(
        "SELECT storage_key, file_name, mime_type, kind FROM attachment"
        " WHERE attachment_id = %s AND complaint_id = %s",
        (attachment_id, complaint_id),
    ).fetchone()
    if row is None:
        raise api_error(404, "Attachment not found")
    return FileResponse(
        stored_path(row["storage_key"]),
        media_type=row["mime_type"],
        filename=row["file_name"],
        content_disposition_type="inline" if row["kind"] == "IMAGE" else "attachment",
        headers={"X-Content-Type-Options": "nosniff"},
    )
