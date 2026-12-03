"""Database access: one connection pool per process, one connection per request.

Business rules live in PostgreSQL (procedures, functions, triggers). Route
handlers call them with plain SQL through the connection from `get_conn`;
there is no ORM. See docs/architecture.md.
"""

from collections.abc import Iterator
from typing import Annotated

from fastapi import Depends
from psycopg import Connection
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from app.config import get_settings

pool = ConnectionPool(
    get_settings().database_url,
    open=False,
    kwargs={"row_factory": dict_row},
)


def get_conn() -> Iterator[Connection]:
    """FastAPI dependency. The block commits on success and rolls back on error."""
    with pool.connection() as conn:
        yield conn


# Use this in every endpoint and dependency: `conn: Conn`. scope="function"
# commits (or rolls back) before the response is sent. With the default
# ("request") the commit would run after the response, so the browser's next
# request could arrive before, say, its new session or complaint is visible.
Conn = Annotated[Connection, Depends(get_conn, scope="function")]
