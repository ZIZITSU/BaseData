"""Categories for the New Complaint form (FR-SUB-01, FR-TEN-05)."""

from fastapi import APIRouter
from pydantic import BaseModel

from app.db import Conn
from app.session import User

router = APIRouter(prefix="/categories", tags=["categories"])


class Category(BaseModel):
    category_id: int
    name: str
    # Examples shown under the category ("Electrical, plumbing, HVAC ...").
    description: str | None
    parent_id: int | None
    # Complaints in a sensitive category are always private (BR-06).
    is_sensitive: bool


@router.get("")
def list_categories(_: User, conn: Conn) -> list[Category]:
    """Active categories of the user's institution (row-level security
    filters by institution), each top-level category followed by its
    sub-categories."""
    return conn.execute(
        "SELECT c.category_id, c.name, c.description, c.parent_id, c.is_sensitive"
        " FROM category c LEFT JOIN category p ON p.category_id = c.parent_id"
        " WHERE c.is_active AND (p.category_id IS NULL OR p.is_active)"
        " ORDER BY coalesce(p.name, c.name), c.parent_id NULLS FIRST, c.name"
    ).fetchall()
