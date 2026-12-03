"""Workers: their work orders (S2-04; FR-SLA-02, FR-RPT-05, UC-13). The
routines in 0019_assignment_routines decide what is allowed; progress
notes and photos go through POST /complaints/{id}/messages."""

from datetime import datetime
from typing import Annotated

from fastapi import APIRouter, File, Form, UploadFile, status
from pydantic import BaseModel

from app.api.v1.complaints import Created, real_uploads, save_with_files
from app.db import Conn
from app.errors import api_error
from app.session import User

router = APIRouter(prefix="/tasks", tags=["tasks"])


class WorkOrder(BaseModel):
    work_order_id: int
    status: str
    task_description: str
    priority: str
    due_at: datetime | None
    assigned_at: datetime
    complaint_id: int
    public_ref: str
    title: str
    location: str | None
    complaint_status: str


@router.get("")
def my_tasks(_: User, conn: Conn) -> list[WorkOrder]:
    """FR-RPT-05: the worker's open work orders, by due time (then the most
    urgent, then the oldest)."""
    conn.execute("SELECT require_role('WORKER')")
    return conn.execute(
        "SELECT work_order_id, status, task_description, priority, due_at, assigned_at,"
        "       complaint_id, public_ref, title, location, complaint_status"
        " FROM v_my_work_orders"
        " ORDER BY due_at NULLS LAST, array_position(ARRAY['URGENT', 'HIGH', 'MEDIUM', 'LOW'],"
        "          priority::text), assigned_at"
    ).fetchall()


@router.post("/{work_order_id}/start", status_code=status.HTTP_204_NO_CONTENT)
def start(work_order_id: int, _: User, conn: Conn) -> None:
    """Start the work: IN_PROGRESS."""
    conn.execute("CALL start_work_order(%s)", (work_order_id,))


@router.post("/{work_order_id}/fixed", status_code=status.HTTP_201_CREATED)
def mark_fixed(
    work_order_id: int,
    _: User,
    conn: Conn,
    note: Annotated[str, Form()],
    files: Annotated[list[UploadFile] | None, File()] = None,
) -> Created:
    """Mark the work fixed with completion evidence: a note and up to 3
    photos, posted in the private thread (AWAITING_VERIFICATION)."""
    uploads = real_uploads(files)
    if len(uploads) > 3:
        raise api_error(422, "Add at most 3 photos", "files")
    comment_id = save_with_files(
        conn, "SELECT mark_work_order_fixed(%s, %s) AS id", (work_order_id, note), uploads
    )
    return Created(id=comment_id)
