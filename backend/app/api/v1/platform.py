"""Platform Operator: onboarding institutions (S1-01; FR-TEN-01/02/03).
The operator sees institutions and their admins, never complaint content.
"""

from fastapi import APIRouter, status
from pydantic import BaseModel

from app.api.v1.auth import send_invitation
from app.db import Conn
from app.session import User

router = APIRouter(prefix="/platform", tags=["platform"])


class Institution(BaseModel):
    institution_id: int
    name: str
    short_code: str
    status: str
    domains: list[str]


class InstitutionIn(BaseModel):
    name: str
    short_code: str
    domains: list[str]
    admin_username: str
    admin_full_name: str
    admin_email: str


class InstitutionCreated(BaseModel):
    institution_id: int
    admin_user_id: int


@router.get("/institutions")
def list_institutions(_: User, conn: Conn) -> list[Institution]:
    conn.execute("SELECT require_role('PLATFORM_OPERATOR')")
    return conn.execute(
        "SELECT i.institution_id, i.name, i.short_code, i.status,"
        "       coalesce(array_agg(d.domain::text ORDER BY d.domain)"
        "                FILTER (WHERE d.domain IS NOT NULL), '{}') AS domains"
        " FROM institution i LEFT JOIN institution_domain d USING (institution_id)"
        " GROUP BY i.institution_id ORDER BY i.name"
    ).fetchall()


@router.post("/institutions", status_code=status.HTTP_201_CREATED)
def create_institution(body: InstitutionIn, _: User, conn: Conn) -> InstitutionCreated:
    """Create the institution with its email domains and first Admin, and
    email the Admin an invitation link."""
    row = conn.execute(
        "SELECT * FROM create_institution(%s, %s, %s, %s, %s, %s)",
        (
            body.name,
            body.short_code,
            body.domains,
            body.admin_username,
            body.admin_full_name,
            body.admin_email,
        ),
    ).fetchone()
    send_invitation(conn, row["admin_user_id"])
    return InstitutionCreated(**row)
