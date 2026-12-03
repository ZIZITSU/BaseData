"""Filing, viewing, editing and withdrawing one's own complaints (S1-04,
S1-05; FR-SUB-01..10/13, UC-03, UC-04).

The routines in 0015_complaint_filing decide what is allowed. In Sprint 1
only the complainant reads a complaint through this module: staff views,
with their privacy rules, come with the review queue (S2-01, S3-05).
"""

from datetime import UTC, datetime
from typing import Annotated, Literal

from fastapi import APIRouter, File, Form, UploadFile, status
from fastapi.responses import FileResponse
from psycopg import Connection
from pydantic import BaseModel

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


class ComplaintDetail(ComplaintSummary):
    description: str
    location: str | None
    category_id: int
    receipt_hash: str
    revisions: list[Revision]
    attachments: list[Attachment]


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
) -> Receipt:
    """UC-03: file a complaint with up to 5 files (one may be a voice
    message). Everything is saved together or not at all; the receipt is
    emailed afterwards."""
    # Browsers send an empty part for an empty file input.
    uploads = [f for f in files or [] if f.filename or f.size]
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


def own_complaint(conn: Connection, complaint_id: int) -> dict:
    row = conn.execute(
        "SELECT c.complaint_id, c.public_ref, c.title, cat.name AS category_name, c.status,"
        " c.visibility, c.is_anonymous, c.created_at, c.updated_at, c.description,"
        " c.location, c.category_id, c.receipt_hash"
        " FROM complaint c JOIN category cat USING (category_id)"
        " WHERE c.complaint_id = %s AND c.complainant_id = app_user_id()",
        (complaint_id,),
    ).fetchone()
    if row is None:
        raise api_error(404, "Complaint not found")
    return row


@router.get("/{complaint_id}")
def get_complaint(complaint_id: int, _: User, conn: Conn) -> ComplaintDetail:
    complaint = own_complaint(conn, complaint_id)
    complaint["revisions"] = conn.execute(
        "SELECT r.revision_no, r.title, r.description, cat.name AS category_name, r.location,"
        "       r.edited_at"
        " FROM complaint_revision r JOIN category cat USING (category_id)"
        " WHERE r.complaint_id = %s ORDER BY r.revision_no",
        (complaint_id,),
    ).fetchall()
    complaint["attachments"] = conn.execute(
        "SELECT attachment_id, kind, file_name, mime_type, size_bytes, duration_seconds, created_at"
        " FROM attachment WHERE complaint_id = %s ORDER BY attachment_id",
        (complaint_id,),
    ).fetchall()
    return complaint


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
    own_complaint(conn, complaint_id)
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
