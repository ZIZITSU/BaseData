"""The complaint lifecycle after review (S3-01; FR-SLA-03, FR-RES-01..04,
BR-04, BR-05, BR-12, UC-14). Each endpoint calls one routine from
0024_lifecycle, which decides what is allowed (who, in which status, with
which note)."""

from typing import Literal

from fastapi import APIRouter, status
from pydantic import BaseModel

from app.db import Conn
from app.session import User

router = APIRouter(prefix="/complaints", tags=["lifecycle"])


class Verification(BaseModel):
    # true: RESOLVED with `note` as the resolution summary; false: the fix is
    # rejected, `note` says why.
    accept: bool
    note: str | None = None


class Reason(BaseModel):
    reason: str | None = None


class PriorityChange(BaseModel):
    priority: Literal["LOW", "MEDIUM", "HIGH", "URGENT"]
    note: str | None = None


@router.post("/{complaint_id}/resolve", status_code=status.HTTP_204_NO_CONTENT)
def resolve(complaint_id: int, body: Verification, _: User, conn: Conn) -> None:
    """Management: accept a fix (or resolve an approved complaint), or reject the fix."""
    conn.execute("CALL resolve_complaint(%s, %s, %s)", (complaint_id, body.accept, body.note))


@router.post("/{complaint_id}/confirm", status_code=status.HTTP_204_NO_CONTENT)
def confirm(complaint_id: int, _: User, conn: Conn) -> None:
    """The complainant confirms the resolution: CLOSED."""
    conn.execute("CALL confirm_resolution(%s)", (complaint_id,))


@router.post("/{complaint_id}/reopen", status_code=status.HTTP_204_NO_CONTENT)
def reopen(complaint_id: int, body: Reason, _: User, conn: Conn) -> None:
    """The complainant (within 7 days, twice at most) or Management reopens."""
    conn.execute("CALL reopen_complaint(%s, %s)", (complaint_id, body.reason))


@router.post("/{complaint_id}/re-review", status_code=status.HTTP_204_NO_CONTENT)
def re_review(complaint_id: int, body: Reason, _: User, conn: Conn) -> None:
    """The complainant asks once, within 7 days, for a discarded complaint to be reviewed again."""
    conn.execute("CALL request_re_review(%s, %s)", (complaint_id, body.reason))


@router.post("/{complaint_id}/return-routing", status_code=status.HTTP_204_NO_CONTENT)
def return_routing(complaint_id: int, body: Reason, _: User, conn: Conn) -> None:
    conn.execute("CALL return_misrouted_complaint(%s, %s)", (complaint_id, body.reason))


@router.post("/{complaint_id}/priority", status_code=status.HTTP_204_NO_CONTENT)
def set_priority(complaint_id: int, body: PriorityChange, _: User, conn: Conn) -> None:
    """Raise (reviewers, Management) or lower (Management, with a note) the priority."""
    conn.execute("CALL set_priority(%s, %s, %s)", (complaint_id, body.priority, body.note))
