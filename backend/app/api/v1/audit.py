"""The tamper-evident action log (S3-03; FR-AUD-04..08, UC-09): a
complaint's timeline, the Institution Admin's chain checks and the public
receipt check. The rules (who sees which entry, how a hash is made) are in
0026_audit_log."""

from datetime import datetime

from fastapi import APIRouter
from pydantic import BaseModel, Field

from app.db import Conn
from app.rate_limit import rate_limited
from app.session import User

router = APIRouter(tags=["audit"])


class TimelineEntry(BaseModel):
    log_id: int
    created_at: datetime
    action_type: str
    prev_status: str | None
    new_status: str | None
    actor_role: str
    # None for the system, and for an anonymous complainant shown to
    # Management or a Worker.
    actor_name: str | None
    # Empty for the complainant.
    details: dict


class ChainCheck(BaseModel):
    check_id: int
    checked_at: datetime
    head_log_id: int | None
    head_hash: str | None
    # The first entry that does not match; None when the chain is intact.
    broken_log_id: int | None


class Receipt(BaseModel):
    public_ref: str = Field(max_length=40)
    receipt_hash: str = Field(max_length=80)


class ReceiptCheck(BaseModel):
    is_unchanged: bool
    submitted_at: datetime


@router.get("/complaints/{complaint_id}/timeline")
def timeline(complaint_id: int, _: User, conn: Conn) -> list[TimelineEntry]:
    """FR-AUD-08: the complaint's history from the log, filtered for the viewer."""
    return conn.execute("SELECT * FROM complaint_timeline(%s)", (complaint_id,)).fetchall()


@router.get("/admin/log-checks")
def list_chain_checks(_: User, conn: Conn) -> list[ChainCheck]:
    """FR-AUD-05: the latest checks with the chain head hash, newest first."""
    conn.execute("SELECT require_role('INSTITUTION_ADMIN')")
    return conn.execute(
        "SELECT check_id, checked_at, head_log_id, head_hash, broken_log_id"
        " FROM log_chain_check ORDER BY check_id DESC LIMIT 30"
    ).fetchall()


@router.post("/admin/log-checks")
def check_chain(_: User, conn: Conn) -> ChainCheck:
    """FR-AUD-04: verify the whole chain now."""
    return conn.execute(
        "SELECT check_id, checked_at, head_log_id, head_hash, broken_log_id FROM check_log_chain()"
    ).fetchone()


@router.post("/receipts/verify", dependencies=[rate_limited("receipt_check")])
def verify_receipt(body: Receipt, conn: Conn) -> ReceiptCheck:
    """FR-AUD-06, UC-09: no sign-in; an unknown receipt is a plain 404 and
    no complaint content is returned."""
    return conn.execute(
        "SELECT * FROM verify_receipt(%s, %s)", (body.public_ref, body.receipt_hash)
    ).fetchone()
