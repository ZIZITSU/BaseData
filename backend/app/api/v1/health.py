"""Health check: confirms the API is up and can reach the database."""

from fastapi import APIRouter
from pydantic import BaseModel

from app.db import Conn

router = APIRouter(tags=["health"])


class Health(BaseModel):
    status: str
    schema_version: str | None


@router.get("/health")
def health(conn: Conn) -> Health:
    row = conn.execute("SELECT max(version) AS version FROM schema_migrations").fetchone()
    return Health(status="ok", schema_version=row["version"])
