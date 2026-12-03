"""Turning database errors into HTTP responses (docs/database.md, "Error codes").

The database decides what is allowed and raises an error with a SQLSTATE
and a user-facing message; this module only picks the HTTP status. Every
error body has the same shape:

    {"detail": "<message>", "field": "<form field or null>", "code": "<code or null>"}

`field` tells the web app which form field to show the message under.
"""

import logging

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from psycopg import errors as pg_errors
from psycopg.types.json import Jsonb
from starlette.exceptions import HTTPException

from app.db import pool
from app.security import token_hash
from app.session import SESSION_COOKIE

logger = logging.getLogger(__name__)

# SQLSTATE raised by our routines -> HTTP status.
STATUS_BY_SQLSTATE = {
    "22023": 422,  # invalid field value (COLUMN names the field)
    "28000": 401,  # cannot sign in (HINT holds a code such as LOCKED)
    "54000": 429,  # rate limit
    "42501": 403,  # not allowed
    "P0002": 404,  # not found
    "55000": 409,  # not possible in the current state
}

# Constraint name -> (field, message), for constraint violations that reach
# the user. Constraints not listed here are bugs and return 500.
CONSTRAINT_MESSAGES = {
    "uq_app_user_email": ("email", "An account with this email address already exists"),
    "uq_app_user_username": ("username", "This username is taken"),
    "ck_app_user_username": (
        "username",
        "Username must be 3–30 characters: lower-case letters, digits, _ or .",
    ),
    "ck_app_user_full_name": (
        "full_name",
        "Name must be 2–100 characters and start with a letter",
    ),
    "ck_app_user_email": ("email", "Please enter a valid email address"),
    "ck_app_user_staff_department": ("department_id", "Choose a department for this role"),
    "ck_app_user_sensitive_reviewer": (
        "is_sensitive_reviewer",
        "Only Complaint Authority users can review sensitive complaints",
    ),
    "uq_department_name": ("name", "A department with this name already exists"),
    "ck_department_name": ("name", "Please enter a name"),
    "uq_category_name": ("name", "A category with this name already exists"),
    "ck_category_name": ("name", "Please enter a name"),
    "ck_category_not_own_parent": ("parent_id", "A category cannot be its own parent"),
    "uq_institution_short_code": ("short_code", "This short code is already used"),
    "ck_institution_short_code": ("short_code", "Short code must be 2–10 letters or digits"),
    "ck_institution_name": ("name", "Please enter a name"),
    "uq_institution_domain_domain": ("domains", "This email domain belongs to another institution"),
    "ck_institution_domain_format": ("domains", "Please enter valid email domains"),
    "ck_attachment_size": ("files", "A file is too large"),
    "ck_attachment_mime_type": ("files", "This file type is not allowed"),
    "ck_attachment_duration": ("files", "A recording is too long"),
}


def error_body(detail: str, field: str | None = None, code: str | None = None) -> dict:
    return {"detail": detail, "field": field, "code": code}


def api_error(status: int, detail: str, field: str | None = None, code: str | None = None):
    """An HTTPException with the standard body, for errors the API finds itself."""
    return HTTPException(status, error_body(detail, field, code))


def _log_access_denied(request: Request) -> None:
    """NFR-SEC-05: record a refused request in the action log.

    The failed request's transaction was rolled back, so this uses a new
    connection and a new transaction. The Platform Operator has no
    institution, so their refusals are only written to the server log.
    """
    token = request.cookies.get(SESSION_COOKIE)
    logger.warning("access denied: %s %s", request.method, request.url.path)
    if not token:
        return
    with pool.connection() as conn:
        user = conn.execute("SELECT * FROM start_request(%s)", (token_hash(token),)).fetchone()
        if user and user["institution_id"] is not None:
            conn.execute(
                "SELECT log_action('ACCESS_DENIED', NULL, %s)",
                (Jsonb({"method": request.method, "path": request.url.path}),),
            )


async def database_error(request: Request, exc: pg_errors.Error) -> JSONResponse:
    diag = exc.diag
    status = STATUS_BY_SQLSTATE.get(exc.sqlstate or "")
    if status is not None:
        if status == 403:
            _log_access_denied(request)
        body = error_body(diag.message_primary or "Request failed", diag.column_name)
        if status == 401:
            body["code"] = diag.message_hint
        return JSONResponse(body, status_code=status)

    if isinstance(exc, pg_errors.IntegrityError) and diag.constraint_name in CONSTRAINT_MESSAGES:
        field, message = CONSTRAINT_MESSAGES[diag.constraint_name]
        return JSONResponse(error_body(message, field), status_code=422)

    raise exc


async def validation_error(_: Request, exc: RequestValidationError) -> JSONResponse:
    """Malformed requests (wrong types, missing fields): first problem only."""
    first = exc.errors()[0]
    location = [str(part) for part in first["loc"] if part not in ("body", "query", "path")]
    return JSONResponse(
        error_body(first["msg"], location[-1] if location else None), status_code=422
    )


async def http_error(_: Request, exc: HTTPException) -> JSONResponse:
    """Errors the API raises itself, in the same shape."""
    if isinstance(exc.detail, dict):
        return JSONResponse(exc.detail, status_code=exc.status_code, headers=exc.headers)
    return JSONResponse(
        error_body(str(exc.detail)), status_code=exc.status_code, headers=exc.headers
    )


def register(app: FastAPI) -> None:
    app.add_exception_handler(pg_errors.Error, database_error)
    app.add_exception_handler(RequestValidationError, validation_error)
    app.add_exception_handler(HTTPException, http_error)
