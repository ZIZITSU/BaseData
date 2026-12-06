"""Emergency contacts (S4-03; FR-EMC-01..06, 08..10). Who may manage which
entry, the primary contact, duty hours and the order of the directory are
decided in 0034_emergency_contacts; the API passes the fields through."""

from datetime import date, datetime
from typing import Any

from fastapi import APIRouter, status
from psycopg.types.json import Jsonb
from pydantic import BaseModel

from app.db import Conn
from app.session import User

router = APIRouter(prefix="/emergency", tags=["emergency"])


class Contact(BaseModel):
    emergency_contact_id: int
    department_id: int | None
    department_name: str | None
    display_name: str
    designation: str
    phone: str
    alt_phone: str | None
    duty_hours: Any  # "24/7" or a list of {day, start, end}
    is_primary: bool
    is_official_number: bool
    consent_at: date | None
    on_duty: bool
    is_stale: bool
    verified_at: datetime
    can_manage: bool


class DepartmentRef(BaseModel):
    department_id: int
    name: str


class Directory(BaseModel):
    contacts: list[Contact]
    # Departments the user may add contacts to (empty for members).
    manageable_departments: list[DepartmentRef]
    can_manage_institution_wide: bool
    # FR-EMC-02: for the Institution Admin only.
    departments_without_contact: list[DepartmentRef]


class ContactFields(BaseModel):
    display_name: str
    designation: str
    phone: str
    alt_phone: str | None = None
    duty_hours: Any = "24/7"
    is_primary: bool = False
    is_official_number: bool = True
    consent_at: date | None = None


class ContactIn(ContactFields):
    department_id: int | None = None  # None: institution-wide


class ConfirmIn(BaseModel):
    department_id: int | None = None


def fields(body: ContactFields) -> tuple:
    return (
        body.display_name,
        body.designation,
        body.phone,
        body.alt_phone or None,
        Jsonb(body.duty_hours),
        body.is_primary,
        body.is_official_number,
        body.consent_at,
    )


@router.get("/contacts")
def directory(user: User, conn: Conn) -> Directory:
    """FR-EMC-03/05: the directory, institution-wide numbers first, then
    each department with whoever is on duty now first."""
    is_admin = user.role == "INSTITUTION_ADMIN"
    return Directory(
        contacts=conn.execute("SELECT * FROM emergency_directory()").fetchall(),
        manageable_departments=conn.execute(
            "SELECT department_id, name FROM department"
            " WHERE is_active AND can_manage_emergency_contact(department_id) ORDER BY name"
        ).fetchall(),
        can_manage_institution_wide=conn.execute(
            "SELECT can_manage_emergency_contact(NULL) AS ok"
        ).fetchone()["ok"],
        departments_without_contact=(
            conn.execute("SELECT * FROM departments_without_emergency_contact()").fetchall()
            if is_admin
            else []
        ),
    )


@router.post("/contacts", status_code=status.HTTP_201_CREATED)
def add_contact(body: ContactIn, _: User, conn: Conn) -> dict[str, int]:
    """FR-EMC-01/06: add a department contact or an institution-wide number."""
    row = conn.execute(
        "SELECT add_emergency_contact(%s, %s, %s, %s, %s, %s, %s, %s, %s) AS id",
        (body.department_id, *fields(body)),
    ).fetchone()
    return {"id": row["id"]}


@router.put("/contacts/{contact_id}", status_code=status.HTTP_204_NO_CONTENT)
def update_contact(contact_id: int, body: ContactFields, _: User, conn: Conn) -> None:
    conn.execute(
        "CALL update_emergency_contact(%s, %s, %s, %s, %s, %s, %s, %s, %s)",
        (contact_id, *fields(body)),
    )


@router.post("/contacts/{contact_id}/deactivate", status_code=status.HTTP_204_NO_CONTENT)
def deactivate_contact(contact_id: int, _: User, conn: Conn) -> None:
    conn.execute("CALL deactivate_emergency_contact(%s)", (contact_id,))


@router.post("/contacts/{contact_id}/call", status_code=status.HTTP_204_NO_CONTENT)
def log_call(contact_id: int, _: User, conn: Conn) -> None:
    """FR-EMC-10: the Call button was tapped. The call itself is the phone's."""
    conn.execute("CALL log_emergency_call(%s)", (contact_id,))


@router.post("/confirm", status_code=status.HTTP_204_NO_CONTENT)
def confirm_contacts(body: ConfirmIn, _: User, conn: Conn) -> None:
    """FR-EMC-09: the department's contacts are still right."""
    conn.execute("CALL confirm_emergency_contacts(%s)", (body.department_id,))
