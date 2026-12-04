"""Institution Admin console: departments, categories and users (S1-01;
FR-TEN-04/05/07/08). Every routine in 0014_admin_routines checks the role
itself; the read endpoints call require_role first for the same reason.
"""

from datetime import datetime
from typing import Literal

from fastapi import APIRouter, status
from psycopg import Connection
from pydantic import BaseModel

from app.api.v1.auth import send_invitation
from app.db import Conn
from app.session import User

router = APIRouter(prefix="/admin", tags=["admin"])

DepartmentType = Literal["ACADEMIC", "ADMINISTRATIVE"]
StaffRole = Literal["INSTITUTION_ADMIN", "AUTHORITY", "MANAGEMENT", "WORKER"]


def require_admin(conn: Connection) -> None:
    conn.execute("SELECT require_role('INSTITUTION_ADMIN')")


class Department(BaseModel):
    department_id: int
    name: str
    type: str
    is_active: bool


class DepartmentIn(BaseModel):
    name: str
    type: DepartmentType


class DepartmentUpdate(DepartmentIn):
    is_active: bool


class Category(BaseModel):
    category_id: int
    name: str
    description: str | None
    parent_id: int | None
    is_sensitive: bool
    requires_site_visit: bool
    default_department_id: int | None
    is_active: bool


class CategoryIn(BaseModel):
    name: str
    description: str | None = None
    parent_id: int | None = None
    is_sensitive: bool = False
    requires_site_visit: bool = False
    default_department_id: int | None = None


class CategoryUpdate(CategoryIn):
    is_active: bool


class Created(BaseModel):
    id: int


class StaffUser(BaseModel):
    user_id: int
    username: str
    full_name: str
    email: str
    role: str
    status: str
    department_id: int | None
    designation: str | None
    is_sensitive_reviewer: bool
    skill_category_ids: list[int]


class StaffChange(BaseModel):
    role: StaffRole
    department_id: int | None = None
    designation: str | None = None
    is_sensitive_reviewer: bool = False
    skill_category_ids: list[int] = []


class StaffInvite(StaffChange):
    username: str
    full_name: str
    email: str


# Departments (FR-TEN-04)


@router.get("/departments")
def list_departments(_: User, conn: Conn) -> list[Department]:
    require_admin(conn)
    return conn.execute(
        "SELECT department_id, name, type, is_active FROM department ORDER BY name"
    ).fetchall()


@router.post("/departments", status_code=status.HTTP_201_CREATED)
def create_department(body: DepartmentIn, _: User, conn: Conn) -> Created:
    row = conn.execute("SELECT create_department(%s, %s) AS id", (body.name, body.type))
    return Created(**row.fetchone())


@router.put("/departments/{department_id}", status_code=status.HTTP_204_NO_CONTENT)
def update_department(department_id: int, body: DepartmentUpdate, _: User, conn: Conn) -> None:
    conn.execute(
        "SELECT update_department(%s, %s, %s, %s)",
        (department_id, body.name, body.type, body.is_active),
    )


# Categories (FR-TEN-05)


@router.get("/categories")
def list_categories(_: User, conn: Conn) -> list[Category]:
    """All categories, inactive ones too, top-level first then by name."""
    require_admin(conn)
    return conn.execute(
        "SELECT category_id, name, description, parent_id, is_sensitive, requires_site_visit,"
        "       default_department_id, is_active"
        " FROM category ORDER BY coalesce(parent_id, category_id), parent_id NULLS FIRST, name"
    ).fetchall()


@router.post("/categories", status_code=status.HTTP_201_CREATED)
def create_category(body: CategoryIn, _: User, conn: Conn) -> Created:
    row = conn.execute(
        "SELECT create_category(%s, %s, %s, %s, %s, %s) AS id",
        (
            body.name,
            body.description,
            body.parent_id,
            body.is_sensitive,
            body.requires_site_visit,
            body.default_department_id,
        ),
    )
    return Created(**row.fetchone())


@router.put("/categories/{category_id}", status_code=status.HTTP_204_NO_CONTENT)
def update_category(category_id: int, body: CategoryUpdate, _: User, conn: Conn) -> None:
    conn.execute(
        "SELECT update_category(%s, %s, %s, %s, %s, %s, %s, %s)",
        (
            category_id,
            body.name,
            body.description,
            body.parent_id,
            body.is_sensitive,
            body.requires_site_visit,
            body.default_department_id,
            body.is_active,
        ),
    )


# Users (FR-TEN-07/08)


@router.get("/users")
def list_users(_: User, conn: Conn) -> list[StaffUser]:
    """Everyone in the institution, staff first, with workers' skills."""
    require_admin(conn)
    return conn.execute(
        "SELECT u.user_id, u.username, u.full_name, u.email, u.role, u.status, u.department_id,"
        "       u.designation, u.is_sensitive_reviewer,"
        "       coalesce(array_agg(s.category_id ORDER BY s.category_id)"
        "                FILTER (WHERE s.category_id IS NOT NULL), '{}') AS skill_category_ids"
        " FROM app_user u LEFT JOIN worker_skill s ON s.user_id = u.user_id"
        " GROUP BY u.user_id"
        " ORDER BY u.role = 'COMPLAINANT', u.full_name"
    ).fetchall()


@router.post("/users", status_code=status.HTTP_201_CREATED)
def invite_user(body: StaffInvite, _: User, conn: Conn) -> Created:
    """Create a staff account and email its invitation link (valid 7 days)."""
    user_id = conn.execute(
        "SELECT invite_staff(%s, %s, %s, %s, %s, %s, %s, %s) AS id",
        (
            body.username,
            body.full_name,
            body.email,
            body.role,
            body.department_id,
            body.designation,
            body.is_sensitive_reviewer,
            body.skill_category_ids,
        ),
    ).fetchone()["id"]
    send_invitation(conn, user_id)
    return Created(id=user_id)


@router.post("/users/{user_id}/invitation", status_code=status.HTTP_202_ACCEPTED)
def resend_invitation(user_id: int, _: User, conn: Conn) -> None:
    """A new invitation link; the old one stops working."""
    send_invitation(conn, user_id)


@router.put("/users/{user_id}", status_code=status.HTTP_204_NO_CONTENT)
def update_user(user_id: int, body: StaffChange, _: User, conn: Conn) -> None:
    conn.execute(
        "SELECT update_staff(%s, %s, %s, %s, %s, %s)",
        (
            user_id,
            body.role,
            body.department_id,
            body.designation,
            body.is_sensitive_reviewer,
            body.skill_category_ids,
        ),
    )


@router.post("/users/{user_id}/deactivate", status_code=status.HTTP_204_NO_CONTENT)
def deactivate_user(user_id: int, _: User, conn: Conn) -> None:
    """The account can no longer sign in; its records stay (FR-TEN-08)."""
    conn.execute("SELECT deactivate_user(%s)", (user_id,))


class Escalation(BaseModel):
    complaint_id: int
    public_ref: str
    title: str
    department_name: str | None
    status: str
    priority: str
    escalated_at: datetime | None


@router.get("/escalations")
def list_escalations(_: User, conn: Conn) -> list[Escalation]:
    """Complaints at escalation level 2, still open (S3-02; SRS 4.4)."""
    return conn.execute("SELECT * FROM escalated_complaints()").fetchall()
