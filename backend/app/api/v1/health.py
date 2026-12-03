"""Health check: confirms the API is up and can reach the database."""

from typing import Annotated

from fastapi import APIRouter, Depends
from psycopg import Connection
from pydantic import BaseModel

from app.db import get_conn

router = APIRouter(tags=["health"])


class Health(BaseModel):
    status: str
    schema_version: str | None


@router.get("/health")
def health(conn: Annotated[Connection, Depends(get_conn)]) -> Health:
    row = conn.execute("SELECT max(version) AS version FROM schema_migrations").fetchone()
    return Health(status="ok", schema_version=row["version"])
