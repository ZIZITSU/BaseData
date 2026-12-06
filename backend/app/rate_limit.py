"""Rate limits for the endpoints used before sign-in (TH-03; NFR-SEC-06).
The limits themselves are in the database (check_rate_limit, 0035); this
names the bucket and the client's address."""

from fastapi import Depends, Request

from app.db import Conn


def client_address(request: Request) -> str:
    """The browser's address. Requests from the browser reach the API
    through the Next.js server, which passes the original address in
    X-Forwarded-For; the first entry is the client."""
    forwarded = request.headers.get("x-forwarded-for")
    if forwarded:
        return forwarded.split(",")[0].strip()
    return request.client.host if request.client else "unknown"


def rate_limited(bucket: str):
    """Route dependency: count this request in `bucket` (429 past the
    limit). The count is committed at once, so a request that then fails,
    such as a wrong password, still counts."""

    def check(request: Request, conn: Conn) -> None:
        conn.execute("SELECT check_rate_limit(%s, %s)", (bucket, client_address(request)))
        conn.commit()

    return Depends(check)
