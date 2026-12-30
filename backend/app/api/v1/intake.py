"""Authenticated suggestions for the complaint form."""

from subprocess import TimeoutExpired
from typing import Annotated, Literal

from fastapi import APIRouter, File, Form, Request, UploadFile
from psycopg.types.json import Jsonb
from pydantic import BaseModel, Field

from app.ai_intake import Suggestion, redact, suggest
from app.db import Conn
from app.errors import api_error
from app.files import MAX_BYTES, _clean_image, sniff
from app.intake_speech import transcribe
from app.session import User, get_current_user

router = APIRouter(prefix="/intake", tags=["intake"])


class IntakeIn(BaseModel):
    title: str = Field(default="", max_length=100)
    description: str = Field(default="", max_length=5000)


class IntakeResult(Suggestion):
    suggestion_id: int


class Transcript(BaseModel):
    text: str


@router.post("/transcription")
def transcribe_voice(
    voice: Annotated[UploadFile, File()],
    language: Annotated[Literal["en", "bn"], Form()],
    user: User,
    conn: Conn,
) -> Transcript:
    conn.execute("SELECT require_role('COMPLAINANT')")
    try:
        text = transcribe(voice.file.read(MAX_BYTES["VOICE"] + 1), language)
    except ValueError as exc:
        raise api_error(422, str(exc), "voice") from exc
    except (TimeoutExpired, ImportError, RuntimeError, OSError) as exc:
        raise api_error(
            503, "Transcription is unavailable. You can still type your complaint."
        ) from exc
    if not text:
        raise api_error(
            422, "No speech was detected. Try another recording or type the complaint.", "voice"
        )
    return Transcript(text=redact(text, (user.full_name, user.email, user.username))[:5000])


@router.post("/suggestions")
def create_suggestion(body: IntakeIn, user: User, conn: Conn, request: Request) -> IntakeResult:
    conn.execute("SELECT require_role('COMPLAINANT')")
    if len(body.description.strip()) < 10 and len(body.title.strip()) < 10:
        raise api_error(422, "Enter a title or description with at least 10 characters.")
    return save_suggestion(body.title, body.description, user, conn, request)


@router.post("/photo-suggestions")
def create_photo_suggestion(
    photo: Annotated[UploadFile, File()],
    request: Request,
    user: User,
    conn: Conn,
    title: Annotated[str, Form(max_length=100)] = "",
    description: Annotated[str, Form(max_length=5000)] = "",
) -> IntakeResult:
    conn.execute("SELECT require_role('COMPLAINANT')")
    raw = photo.file.read(MAX_BYTES["IMAGE"] + 1)
    kind = sniff(raw, voice=False)
    if len(raw) > MAX_BYTES["IMAGE"] or not kind or kind[0] != "IMAGE":
        raise api_error(422, "Choose a supported photo up to 10 MB.", "photo")
    return save_suggestion(title, description, user, conn, request, _clean_image(raw, kind[1]))


def save_suggestion(title, description, user, conn, request, photo=None) -> IntakeResult:
    options = conn.execute(
        "SELECT c.category_id, c.name, c.description, c.is_sensitive,"
        " d.department_id, d.name AS department_name"
        " FROM category c LEFT JOIN category p ON p.category_id = c.parent_id"
        " LEFT JOIN department d ON d.department_id = c.default_department_id AND d.is_active"
        " WHERE c.is_active AND (p.category_id IS NULL OR p.is_active)"
    ).fetchall()
    # Release the session update lock before slow local inference.
    conn.commit()
    result = suggest(
        title.strip(),
        description.strip(),
        options,
        (user.full_name, user.email, user.username),
        photo,
    )
    # Restore transaction-local access control and recheck session validity.
    get_current_user(request, conn)
    conn.execute("SELECT require_role('COMPLAINANT')")
    row = conn.execute(
        "INSERT INTO intake_suggestion (institution_id, user_id, suggestion)"
        " VALUES (app_institution_id(), app_user_id(), %s) RETURNING suggestion_id",
        (Jsonb(result.model_dump()),),
    ).fetchone()
    return IntakeResult(suggestion_id=row["suggestion_id"], **result.model_dump())
