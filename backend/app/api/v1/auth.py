"""Sign-up, email verification, sign-in and out, password reset and
invitation links (S1-02; FR-AUTH-01..07/12, UC-01, UC-02).

The database routines in 0013_auth_routines decide everything about
accounts; this module hashes passwords, makes tokens, sets the cookie and
sends the emails.
"""

from datetime import UTC, datetime

from fastapi import APIRouter, Request, Response, status
from psycopg import Connection
from pydantic import BaseModel

from app.config import get_settings
from app.db import Conn
from app.email import send_email
from app.errors import api_error
from app.rate_limit import rate_limited
from app.security import (
    hash_password,
    new_token,
    password_problem,
    token_hash,
    verify_password,
)
from app.session import (
    SESSION_COOKIE,
    CurrentUser,
    User,
    clear_session_cookie,
    set_session_cookie,
)

router = APIRouter(prefix="/auth", tags=["auth"])

WRONG_CREDENTIALS = "Wrong email, username or password"


class Institution(BaseModel):
    institution_id: int
    name: str
    short_code: str


class SignUp(BaseModel):
    institution_id: int
    username: str
    full_name: str
    email: str
    password: str
    privacy_accepted: bool


class EmailOnly(BaseModel):
    email: str


class VerifyEmail(BaseModel):
    email: str
    code: str


class SignIn(BaseModel):
    identifier: str
    password: str
    remember: bool = False


class TokenInfo(BaseModel):
    purpose: str
    full_name: str
    email: str


class SetPassword(BaseModel):
    token: str
    password: str


class SetPasswordResult(BaseModel):
    purpose: str


class SignedOutAll(BaseModel):
    sessions_ended: int


def check_password(password: str) -> None:
    problem = password_problem(password)
    if problem:
        raise api_error(422, problem, "password")


def send_code(email: str, full_name: str, code: str) -> None:
    send_email(
        email,
        "Your ClearIssue verification code",
        f"Hello {full_name},\n\nYour ClearIssue verification code is {code}.\n"
        "It is valid for 10 minutes. If you did not sign up, ignore this email.\n",
    )


def start_session(
    conn: Connection, response: Response, user_id: int, remember: bool
) -> CurrentUser:
    """Create a session (create_session checks lockout and account status),
    set the cookie and return the signed-in user."""
    token = new_token()
    expires_at = conn.execute(
        "SELECT create_session(%s, %s, %s) AS expires_at", (user_id, token_hash(token), remember)
    ).fetchone()["expires_at"]
    max_age = int((expires_at - datetime.now(UTC)).total_seconds())
    set_session_cookie(response, token, max_age)
    row = conn.execute("SELECT * FROM start_request(%s)", (token_hash(token),)).fetchone()
    return CurrentUser(**row)


@router.get("/institutions")
def list_institutions(conn: Conn) -> list[Institution]:
    """Active institutions, for the sign-up form."""
    return conn.execute("SELECT * FROM list_institutions()").fetchall()


@router.post(
    "/sign-up", status_code=status.HTTP_201_CREATED, dependencies=[rate_limited("sign_up")]
)
def sign_up(body: SignUp, conn: Conn) -> EmailOnly:
    """UC-01: create a pending complainant account and email a 6-digit code."""
    check_password(body.password)
    conn.execute(
        "SELECT register_complainant(%s, %s, %s, %s, %s, %s)",
        (
            body.institution_id,
            body.username,
            body.full_name,
            body.email,
            hash_password(body.password),
            body.privacy_accepted,
        ),
    )
    code = conn.execute("SELECT issue_email_otp(%s) AS code", (body.email,)).fetchone()["code"]
    conn.commit()
    send_code(body.email, " ".join(body.full_name.split()), code)
    return EmailOnly(email=body.email.strip())


@router.post("/verify-email", dependencies=[rate_limited("email_code")])
def verify_email(body: VerifyEmail, conn: Conn, response: Response) -> CurrentUser:
    """Check the emailed code; on success the account is active and signed in."""
    user_id = conn.execute(
        "SELECT verify_email_otp(%s, %s) AS user_id", (body.email, body.code.strip())
    ).fetchone()["user_id"]
    if user_id is None:
        conn.commit()  # keep the used-up attempt
        raise api_error(422, "That code is wrong or has expired", "code")
    return start_session(conn, response, user_id, remember=False)


@router.post(
    "/resend-code", status_code=status.HTTP_202_ACCEPTED, dependencies=[rate_limited("email_code")]
)
def resend_code(body: EmailOnly, conn: Conn) -> None:
    """A new code for an account still waiting for verification. The answer
    is the same whether or not the email has an account."""
    code = conn.execute("SELECT issue_email_otp(%s) AS code", (body.email,)).fetchone()["code"]
    conn.commit()
    if code is not None:
        account = conn.execute(
            "SELECT full_name FROM find_sign_in_account(%s)", (body.email,)
        ).fetchone()
        send_code(body.email, account["full_name"] if account else "", code)


@router.post("/sign-in", dependencies=[rate_limited("sign_in")])
def sign_in(body: SignIn, conn: Conn, response: Response) -> CurrentUser:
    """UC-02: email or username and password. Five failures in a row lock
    the account for 15 minutes (FR-AUTH-05)."""
    account = conn.execute("SELECT * FROM find_sign_in_account(%s)", (body.identifier,)).fetchone()
    if not verify_password(account["password_hash"] if account else None, body.password):
        if account is None:
            raise api_error(401, WRONG_CREDENTIALS)
        result = conn.execute(
            "SELECT record_failed_sign_in(%s) AS result", (account["user_id"],)
        ).fetchone()["result"]
        conn.commit()  # the failure must count even though the request fails
        if result in ("LOCKED_NOW", "LOCKED"):
            raise api_error(
                401,
                "This account is locked after 5 failed sign-ins. Try again in 15 minutes",
                code="LOCKED",
            )
        raise api_error(401, WRONG_CREDENTIALS)
    return start_session(conn, response, account["user_id"], body.remember)


@router.post("/sign-out", status_code=status.HTTP_204_NO_CONTENT)
def sign_out(request: Request, conn: Conn, response: Response) -> None:
    token = request.cookies.get(SESSION_COOKIE)
    if token:
        conn.execute("SELECT end_session(%s)", (token_hash(token),))
    clear_session_cookie(response)


@router.post("/sign-out-all")
def sign_out_all(_: User, conn: Conn, response: Response) -> SignedOutAll:
    """FR-AUTH-12: end every session of the signed-in user, this one included."""
    ended = conn.execute("SELECT end_all_sessions() AS ended").fetchone()["ended"]
    clear_session_cookie(response)
    return SignedOutAll(sessions_ended=ended)


@router.get("/me")
def me(user: User) -> CurrentUser:
    return user


@router.post(
    "/forgot-password",
    status_code=status.HTTP_202_ACCEPTED,
    dependencies=[rate_limited("password_link")],
)
def forgot_password(body: EmailOnly, conn: Conn) -> None:
    """FR-AUTH-06: email a reset link valid for 30 minutes. The answer is the
    same whether or not the email has an account."""
    token = new_token()
    account = conn.execute(
        "SELECT * FROM request_password_reset(%s, %s)", (body.email, token_hash(token))
    ).fetchone()
    conn.commit()
    if account is not None:
        link = f"{get_settings().web_base_url}/set-password?token={token}"
        send_email(
            account["email"],
            "Reset your ClearIssue password",
            f"Hello {account['full_name']},\n\nSet a new password here (valid for 30 minutes):\n"
            f"{link}\n\nIf you did not ask for this, ignore this email.\n",
        )


@router.get("/token-info")
def token_info(token: str, conn: Conn) -> TokenInfo:
    """Who a reset or invitation link is for, so the page can greet them."""
    row = conn.execute("SELECT * FROM describe_account_token(%s)", (token_hash(token),)).fetchone()
    if row is None:
        raise api_error(404, "This link is invalid or has expired", "token")
    return row


@router.post("/set-password", dependencies=[rate_limited("password_link")])
def set_password(body: SetPassword, conn: Conn) -> SetPasswordResult:
    """Use a reset or invitation link. Ends every session of the account."""
    check_password(body.password)
    row = conn.execute(
        "SELECT * FROM redeem_account_token(%s, %s)",
        (token_hash(body.token), hash_password(body.password)),
    ).fetchone()
    return SetPasswordResult(purpose=row["purpose"])


def send_invitation(conn: Connection, user_id: int) -> None:
    """Issue an invitation link (issue_invitation checks who may) and email it.
    Commits first, so the link in the email is valid."""
    token = new_token()
    invitee = conn.execute(
        "SELECT * FROM issue_invitation(%s, %s)", (user_id, token_hash(token))
    ).fetchone()
    conn.commit()
    link = f"{get_settings().web_base_url}/set-password?token={token}"
    send_email(
        invitee["email"],
        "You are invited to ClearIssue",
        f"Hello {invitee['full_name']},\n\nAn administrator has created a ClearIssue account "
        f"for you. Set your password here (valid for 7 days):\n{link}\n",
    )
