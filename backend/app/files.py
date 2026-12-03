"""Storing complaint attachments (FR-SUB-02/14, FR-PRV-03, SRS 8.1.4).

Before a file is kept:
- its type is read from its first bytes, never from the name or the
  browser's Content-Type, and must be on the allowed list;
- images are re-encoded without metadata, so EXIF and GPS location are gone
  (HEIC photos from iPhones become JPEG);
- videos and voice messages are copied by ffmpeg without metadata, and
  ffprobe measures their length.

The file is saved under a random name in the upload directory. The database
row (add_attachment) holds that name; its CHECK constraints hold the type,
size and length limits again as the last line of defence.
"""

import hashlib
import io
import subprocess
import uuid
from dataclasses import dataclass
from pathlib import Path, PurePath

from fastapi import UploadFile
from PIL import Image, ImageOps, UnidentifiedImageError
from pillow_heif import register_heif_opener

from app.config import get_settings
from app.errors import api_error

register_heif_opener()

MB = 1024 * 1024
MAX_BYTES = {"IMAGE": 10 * MB, "VIDEO": 50 * MB, "PDF": 10 * MB, "VOICE": 10 * MB}
MAX_SECONDS = {"VIDEO": 120, "VOICE": 180}
TOO_LONG = {
    "VIDEO": "A video can be at most 2 minutes long",
    "VOICE": "A voice message can be at most 3 minutes long",
}

# Stored file extension per MIME type.
EXTENSIONS = {
    "image/jpeg": ".jpg",
    "image/png": ".png",
    "image/webp": ".webp",
    "application/pdf": ".pdf",
    "video/mp4": ".mp4",
    "video/quicktime": ".mov",
    "audio/mp4": ".m4a",
    "audio/mpeg": ".mp3",
    "audio/ogg": ".ogg",
    "audio/webm": ".webm",
    "audio/wav": ".wav",
}
PILLOW_FORMATS = {"image/jpeg": "JPEG", "image/png": "PNG", "image/webp": "WEBP"}
HEIF_BRANDS = {b"heic", b"heix", b"heim", b"heis", b"hevc", b"hevx", b"mif1", b"msf1"}


@dataclass
class StoredFile:
    kind: str
    file_name: str
    mime_type: str
    size_bytes: int
    duration_seconds: float | None
    storage_key: str
    sha256: str


def sniff(data: bytes, voice: bool) -> tuple[str, str] | None:
    """(kind, MIME type) from the file's first bytes, or None if not allowed.

    `voice` is True for the voice-message slot, where only audio is allowed.
    HEIC images come back as image/heic and are converted to JPEG.
    """
    head = data[:16]
    found: tuple[str, str] | None = None
    if head.startswith(b"\xff\xd8\xff"):
        found = ("IMAGE", "image/jpeg")
    elif head.startswith(b"\x89PNG\r\n\x1a\n"):
        found = ("IMAGE", "image/png")
    elif head.startswith(b"RIFF") and head[8:12] == b"WEBP":
        found = ("IMAGE", "image/webp")
    elif head.startswith(b"%PDF-"):
        found = ("PDF", "application/pdf")
    elif head[4:8] == b"ftyp":
        brand = head[8:12]
        if brand in HEIF_BRANDS:
            found = ("IMAGE", "image/heic")
        elif voice or brand in (b"M4A ", b"M4B "):
            found = ("VOICE", "audio/mp4")
        elif brand == b"qt  ":
            found = ("VIDEO", "video/quicktime")
        else:
            found = ("VIDEO", "video/mp4")
    elif head.startswith(b"OggS"):
        found = ("VOICE", "audio/ogg")
    elif head.startswith(b"\x1a\x45\xdf\xa3"):
        found = ("VOICE", "audio/webm")
    elif head.startswith(b"RIFF") and head[8:12] == b"WAVE":
        found = ("VOICE", "audio/wav")
    elif head.startswith(b"ID3") or (len(head) > 1 and head[0] == 0xFF and head[1] & 0xE0 == 0xE0):
        found = ("VOICE", "audio/mpeg")

    if found is None or (found[0] == "VOICE") != voice:
        return None
    return found


def _clean_image(data: bytes, mime_type: str) -> tuple[bytes, str]:
    """Re-encode an image without any metadata. Returns (bytes, MIME type)."""
    try:
        image = Image.open(io.BytesIO(data))
        # Apply the EXIF rotation to the pixels, since the EXIF goes away.
        image = ImageOps.exif_transpose(image)
    except (UnidentifiedImageError, Image.DecompressionBombError, OSError) as exc:
        raise api_error(422, "This image could not be read", "files") from exc

    if mime_type == "image/heic":
        mime_type = "image/jpeg"
    if mime_type == "image/jpeg" and image.mode not in ("RGB", "L"):
        image = image.convert("RGB")
    icc_profile = image.info.get("icc_profile")
    # Drops EXIF (with GPS), XMP, comments and text chunks.
    image.info.clear()

    out = io.BytesIO()
    image.save(out, PILLOW_FORMATS[mime_type], quality=90, icc_profile=icc_profile)
    return out.getvalue(), mime_type


def _clean_recording(source: Path, target: Path, field: str) -> float:
    """Copy audio/video streams without metadata; return the length in seconds."""
    copy = subprocess.run(
        # Only the video and audio streams: iPhone videos also carry data
        # tracks that can hold the location.
        [
            "ffmpeg",
            "-v",
            "error",
            "-y",
            "-i",
            str(source),
            "-map",
            "0:v?",
            "-map",
            "0:a?",
            "-map_metadata",
            "-1",
            "-map_chapters",
            "-1",
            "-fflags",
            "+bitexact",
            "-c",
            "copy",
            str(target),
        ],
        capture_output=True,
        timeout=120,
        check=False,
    )
    probe = subprocess.run(
        [
            "ffprobe",
            "-v",
            "error",
            "-show_entries",
            "format=duration",
            "-of",
            "default=noprint_wrappers=1:nokey=1",
            str(target),
        ],
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    try:
        if copy.returncode != 0:
            raise ValueError(copy.stderr)
        return float(probe.stdout.strip())
    except ValueError as exc:
        target.unlink(missing_ok=True)
        raise api_error(422, "This recording could not be read", field) from exc


def store_upload(upload: UploadFile, voice: bool = False) -> StoredFile:
    """Check, clean and save one uploaded file. Raises a 422 api_error if refused."""
    field = "voice" if voice else "files"
    data = upload.file.read(50 * MB + 1)
    found = sniff(data, voice)
    if found is None:
        allowed = "M4A, MP3, OGG, WEBM or WAV" if voice else "JPG, PNG, WEBP, HEIC, MP4, MOV or PDF"
        raise api_error(422, f"This file type is not allowed. Use {allowed}", field)
    kind, mime_type = found
    if len(data) > MAX_BYTES[kind]:
        raise api_error(422, f"Files of this type can be at most {MAX_BYTES[kind] // MB} MB", field)

    upload_dir = Path(get_settings().upload_dir)
    duration = None
    converted = mime_type == "image/heic"
    if kind == "IMAGE":
        data, mime_type = _clean_image(data, mime_type)
    if kind in ("VIDEO", "VOICE"):
        source = upload_dir / f"incoming-{uuid.uuid4().hex}"
        cleaned = upload_dir / f"cleaned-{uuid.uuid4().hex}{EXTENSIONS[mime_type]}"
        source.write_bytes(data)
        try:
            duration = round(_clean_recording(source, cleaned, field), 1)
        finally:
            source.unlink(missing_ok=True)
        data = cleaned.read_bytes()
        cleaned.unlink()
        if duration > MAX_SECONDS[kind]:
            raise api_error(422, TOO_LONG[kind], field)

    storage_key = uuid.uuid4().hex + EXTENSIONS[mime_type]
    (upload_dir / storage_key).write_bytes(data)

    # The name is only shown in the UI; never used as a path.
    name = PurePath((upload.filename or "").replace("\\", "/")).name.strip() or "file"
    if converted:
        name = name.rsplit(".", 1)[0] + ".jpg"
    return StoredFile(
        kind=kind,
        file_name=name[-255:],
        mime_type=mime_type,
        size_bytes=len(data),
        duration_seconds=duration,
        storage_key=storage_key,
        sha256=hashlib.sha256(data).hexdigest(),
    )


def delete_stored(files: list[StoredFile]) -> None:
    """Remove saved files whose database rows were never written."""
    upload_dir = Path(get_settings().upload_dir)
    for stored in files:
        (upload_dir / stored.storage_key).unlink(missing_ok=True)


def stored_path(storage_key: str) -> Path:
    return Path(get_settings().upload_dir) / storage_key
