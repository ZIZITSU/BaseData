"""Management: the department dashboard and work assignment (S2-03,
S2-04; FR-ASG-01..06, FR-RPT-04, UC-12). The routines in
0019_assignment_routines decide what is allowed."""

from datetime import datetime

from fastapi import APIRouter, status
from pydantic import BaseModel

from app.api.v1.complaints import OVERVIEW, Overview, overview
from app.db import Conn
from app.session import User

router = APIRouter(prefix="/manage", tags=["manage"])


class Stats(BaseModel):
    total: int
    pending: int
    in_progress: int
    resolved: int
    breached: int


class Dashboard(BaseModel):
    department_name: str
    stats: Stats
    complaints: list[Overview]


class Worker(BaseModel):
    user_id: int
    full_name: str
    # Open work weighted by priority (worker_load).
    load: int
    last_assigned_at: datetime | None
    is_suggested: bool
    is_current: bool


class Assignment(BaseModel):
    worker_id: int
    task_description: str
    # Required when reassigning: why.
    note: str | None = None


class Unassignment(BaseModel):
    note: str


@router.get("/complaints")
def dashboard(_: User, conn: Conn) -> Dashboard:
    """FR-RPT-04: the complaints routed to the manager's department, newest
    first, with the stat bar. "Breached": past the resolution deadline and
    not yet resolved (deadlines are set from S3-02 on)."""
    conn.execute("SELECT require_role('MANAGEMENT')")
    department = conn.execute(
        "SELECT d.name FROM department d JOIN app_user u ON u.department_id = d.department_id"
        " WHERE u.user_id = app_user_id()"
    ).fetchone()
    complaints = conn.execute(OVERVIEW + " ORDER BY created_at DESC, complaint_id DESC").fetchall()
    stats = conn.execute(
        "SELECT count(*) AS total,"
        " count(*) FILTER (WHERE status IN ('SUBMITTED', 'UNDER_REVIEW', 'APPROVED')) AS pending,"
        " count(*) FILTER (WHERE status IN ('ASSIGNED', 'IN_PROGRESS', 'AWAITING_VERIFICATION'))"
        "   AS in_progress,"
        " count(*) FILTER (WHERE status IN ('RESOLVED', 'CLOSED')) AS resolved,"
        " count(*) FILTER (WHERE resolution_due_at < now()"
        "   AND status NOT IN ('RESOLVED', 'CLOSED', 'DISCARDED', 'WITHDRAWN')) AS breached"
        " FROM v_complaint_overview"
    ).fetchone()
    return Dashboard(department_name=department["name"], stats=stats, complaints=complaints)


@router.get("/complaints/{complaint_id}/workers")
def workers(complaint_id: int, _: User, conn: Conn) -> list[Worker]:
    """FR-ASG-02: who can take the complaint, the suggested worker first
    (lowest load, then longest without work)."""
    conn.execute("SELECT require_role('MANAGEMENT')")
    complaint = overview(conn, complaint_id)
    return conn.execute(
        "SELECT e.user_id, e.full_name, e.load, e.last_assigned_at,"
        "       e.user_id IS NOT DISTINCT FROM suggest_worker(%s) AS is_suggested,"
        "       e.user_id IS NOT DISTINCT FROM %s AS is_current"
        " FROM eligible_workers(%s) e"
        " ORDER BY e.load, e.last_assigned_at NULLS FIRST, e.user_id",
        (complaint_id, complaint["assignee_id"], complaint_id),
    ).fetchall()


@router.post("/complaints/{complaint_id}/assign", status_code=status.HTTP_204_NO_CONTENT)
def assign(complaint_id: int, body: Assignment, _: User, conn: Conn) -> None:
    """FR-ASG-03/04: assign or reassign to a worker of the department."""
    conn.execute(
        "CALL assign_work_order(%s, %s, %s, %s)",
        (complaint_id, body.worker_id, body.task_description, body.note),
    )


@router.post("/complaints/{complaint_id}/unassign", status_code=status.HTTP_204_NO_CONTENT)
def unassign(complaint_id: int, body: Unassignment, _: User, conn: Conn) -> None:
    """Take the complaint back before the work has started."""
    conn.execute("CALL unassign_work_order(%s, %s)", (complaint_id, body.note))
