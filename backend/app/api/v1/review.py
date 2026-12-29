"""Complaint Authority: the review queue and review decisions (S2-01,
S2-02; FR-REV-01..04/07, FR-RPT-03, UC-10). The routines in
0020_review_routines decide what is allowed."""

from typing import Literal

from fastapi import APIRouter, status
from pydantic import BaseModel

from app.ai_intake import Suggestion
from app.api.v1.complaints import Overview
from app.db import Conn
from app.session import User

router = APIRouter(prefix="/review", tags=["review"])

Priority = Literal["LOW", "MEDIUM", "HIGH", "URGENT"]
DiscardReason = Literal[
    "DUPLICATE",
    "INSUFFICIENT_DETAIL",
    "OUT_OF_SCOPE",
    "NOT_A_COMPLAINT",
    "ABUSIVE_OR_FALSE",
    "ALREADY_RESOLVED",
    "OTHER",
]


class Department(BaseModel):
    department_id: int
    name: str
    has_manager: bool


class ReviewDecision(BaseModel):
    decision: Literal["APPROVED", "DISCARDED"]
    category_id: int | None = None
    department_id: int | None = None
    priority: Priority | None = None
    reason_code: DiscardReason | None = None
    note: str | None = None


class ReviewItem(Overview):
    intake_suggestion: Suggestion | None = None
    routing_reason: str | None = None


@router.get("/queue")
def review_queue(_: User, conn: Conn) -> list[ReviewItem]:
    """FR-REV-01: complaints waiting for review or being reviewed, in the
    reviewer's scope (sensitive ones only for sensitive-case reviewers),
    oldest first. Expired claims are released first (FR-REV-02)."""
    conn.execute("SELECT require_role('AUTHORITY')")
    conn.execute("CALL release_expired_claims()")
    return conn.execute(
        "SELECT c.*, (SELECT s.suggestion FROM intake_suggestion s"
        " WHERE s.complaint_id = c.complaint_id ORDER BY s.suggestion_id DESC LIMIT 1)"
        " AS intake_suggestion, (SELECT l.details->>'reason' FROM action_log l"
        " WHERE l.complaint_id = c.complaint_id AND l.action_type = 'ROUTING_RETURNED'"
        " ORDER BY l.created_at DESC LIMIT 1) AS routing_reason FROM v_complaint_overview c"
        " WHERE status IN ('SUBMITTED', 'UNDER_REVIEW')"
        " ORDER BY created_at, complaint_id"
    ).fetchall()


@router.get("/departments")
def departments(_: User, conn: Conn) -> list[Department]:
    """Active departments to route to, and whether each has an active
    Management user (approval needs one)."""
    conn.execute("SELECT require_role('AUTHORITY')")
    return conn.execute(
        "SELECT d.department_id, d.name, EXISTS (SELECT 1 FROM app_user u"
        "   WHERE u.department_id = d.department_id AND u.role = 'MANAGEMENT'"
        "     AND u.status = 'ACTIVE') AS has_manager"
        " FROM department d WHERE d.is_active ORDER BY d.name"
    ).fetchall()


@router.post("/{complaint_id}/claim", status_code=status.HTTP_204_NO_CONTENT)
def claim(complaint_id: int, _: User, conn: Conn) -> None:
    """FR-REV-02: lock the complaint to this reviewer (UNDER_REVIEW)."""
    conn.execute("CALL claim_complaint(%s)", (complaint_id,))


@router.post("/{complaint_id}/release", status_code=status.HTTP_204_NO_CONTENT)
def release(complaint_id: int, _: User, conn: Conn) -> None:
    """Hand a claimed complaint back to the queue."""
    conn.execute("CALL release_claim(%s)", (complaint_id,))


@router.post("/{complaint_id}/decision", status_code=status.HTTP_204_NO_CONTENT)
def decide(complaint_id: int, body: ReviewDecision, _: User, conn: Conn) -> None:
    """FR-REV-03/04: approve (with corrections) and route, or discard with
    a reason code."""
    conn.execute(
        "CALL review_complaint(%s, %s, %s, %s, %s, %s, %s)",
        (
            complaint_id,
            body.decision,
            body.category_id,
            body.department_id,
            body.priority,
            body.reason_code,
            body.note,
        ),
    )
