"""Who is making the request (NFR-SEC-04/05).

The browser holds a random session token in an HttpOnly cookie. Each request
passes its hash to start_request(), which checks the session (expiry, idle
time, account and institution status) and sets the user, institution and
role for this transaction. Row-level security and the role checks in the
database routines read them from there.
"""

from typing import Annotated

from fastapi import Depends, HTTPException, Request, Response
from pydantic import BaseModel

from app.config import get_settings
from app.db import Conn
from app.security import token_hash

SESSION_COOKIE = "clearissue_session"


class CurrentUser(BaseModel):
    user_id: int
    institution_id: int | None
    role: str
    username: str
    full_name: str
    email: str


def get_current_user(request: Request, conn: Conn) -> CurrentUser:
    token = request.cookies.get(SESSION_COOKIE)
    row = None
    if token:
        row = conn.execute("SELECT * FROM start_request(%s)", (token_hash(token),)).fetchone()
    if row is None:
        raise HTTPException(401, "Please sign in")
    return CurrentUser(**row)


User = Annotated[CurrentUser, Depends(get_current_user)]


def set_session_cookie(response: Response, token: str, max_age: int) -> None:
    response.set_cookie(
        SESSION_COOKIE,
        token,
        max_age=max_age,
        httponly=True,
        secure=get_settings().cookie_secure,
        samesite="lax",
        path="/",
    )


def clear_session_cookie(response: Response) -> None:
    response.delete_cookie(
        SESSION_COOKIE, httponly=True, secure=get_settings().cookie_secure, samesite="lax", path="/"
    )
