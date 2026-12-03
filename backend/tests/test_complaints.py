"""Filing, attachments, editing and withdrawing complaints (S1-04, S1-05)."""

import io
import os
import subprocess
import tempfile
from pathlib import Path

from helpers import last_email
from PIL import Image

API = "/api/v1/complaints"
UPLOAD_DIR = Path(os.environ["UPLOAD_DIR"])


def form(world, **changes):
    return {
        "title": "Projector broken in room 204",
        "description": "The projector in room 204 shows no picture at all since last week.",
        "category_id": str(world["electrical_TUA"]),
        "location": "Room 204",
        "visibility": "PUBLIC",
        "is_anonymous": "false",
    } | changes


def jpeg_with_gps() -> bytes:
    """A small JPEG whose EXIF holds a GPS position, as phone photos do."""
    image = Image.new("RGB", (40, 30), "orange")
    exif = Image.Exif()
    exif[0x010F] = "PhoneMaker"  # Make
    gps = exif.get_ifd(0x8825)
    gps[1], gps[2] = "N", (23.0, 56.0, 0.0)  # GPSLatitudeRef, GPSLatitude
    gps[3], gps[4] = "E", (90.0, 22.0, 0.0)  # GPSLongitudeRef, GPSLongitude
    out = io.BytesIO()
    image.save(out, "JPEG", exif=exif)
    return out.getvalue()


def ffmpeg_file(suffix: str, *args: str) -> bytes:
    """A generated recording (ffmpeg's test sources)."""
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / f"out{suffix}"
        subprocess.run(["ffmpeg", "-v", "error", "-y", *args, str(path)], check=True)
        return path.read_bytes()


def voice_wav(seconds: int) -> bytes:
    return ffmpeg_file(
        ".wav", "-f", "lavfi", "-i", f"sine=frequency=440:duration={seconds}", "-ar", "8000"
    )


def stored_files() -> set[str]:
    return {path.name for path in UPLOAD_DIR.iterdir()}


# The form's data (FR-SUB-01)


def test_categories_for_the_form(sign_in, world, owner):
    owner.execute(
        "INSERT INTO category (institution_id, name, is_active) VALUES (%s, 'Old', false)",
        (world["TUA"],),
    )
    student = sign_in("student_a")
    categories = student.get("/api/v1/categories").json()
    assert [c["name"] for c in categories] == ["Electrical", "Fans", "Harassment"]
    assert categories[0]["description"] == "Lights, fans, sockets"
    assert categories[1]["parent_id"] == world["electrical_TUA"]
    assert categories[2]["is_sensitive"] is True


# Filing (FR-SUB-08)


def test_filing_returns_and_emails_a_receipt(sign_in, world, owner):
    student = sign_in("student_a")
    response = student.post(API, data=form(world))
    assert response.status_code == 201, response.text
    receipt = response.json()
    assert receipt["public_ref"].startswith("TUA-") and receipt["public_ref"].endswith("-000001")
    assert receipt["status"] == "SUBMITTED"
    assert len(receipt["receipt_hash"]) == 64

    sent = last_email("student_a@tua.edu")
    assert receipt["public_ref"] in sent.subject
    assert receipt["receipt_hash"] in sent.body

    mine = student.get(f"{API}/mine").json()
    assert [c["public_ref"] for c in mine] == [receipt["public_ref"]]
    assert mine[0]["category_name"] == "Electrical"


def test_field_rules_come_back_per_field(sign_in, world):
    student = sign_in("student_a")
    for changes, field in [
        ({"title": "Too short"}, "title"),
        ({"description": "Too short to explain."}, "description"),
        ({"category_id": str(world["electrical_TUB"])}, "category_id"),
        ({"location": "x" * 151}, "location"),
    ]:
        response = student.post(API, data=form(world, **changes))
        assert response.status_code == 422, changes
        assert response.json()["field"] == field
    assert student.get(f"{API}/mine").json() == []


def test_sensitive_category_is_forced_private(sign_in, world):
    student = sign_in("student_a")
    response = student.post(API, data=form(world, category_id=str(world["harassment_TUA"])))
    assert response.json()["visibility"] == "PRIVATE"


def test_only_complainants_file(sign_in, world):
    reviewer = sign_in("reviewer_a")
    assert reviewer.post(API, data=form(world)).status_code == 403


def test_eleventh_complaint_in_a_day_is_refused(sign_in, world):
    student = sign_in("student_a")
    for _ in range(10):
        assert student.post(API, data=form(world)).status_code == 201
    response = student.post(API, data=form(world))
    assert response.status_code == 429


# Attachments (FR-SUB-02, FR-PRV-03)


def test_photo_location_is_removed(sign_in, world):
    original = jpeg_with_gps()
    assert Image.open(io.BytesIO(original)).getexif().get_ifd(0x8825)  # it really has GPS

    student = sign_in("student_a")
    receipt = student.post(
        API, data=form(world), files=[("files", ("../../etc/IMG_1.jpg", original, "image/jpeg"))]
    ).json()
    detail = student.get(f"{API}/{receipt['complaint_id']}").json()
    [attachment] = detail["attachments"]
    assert attachment["file_name"] == "IMG_1.jpg"  # no path parts kept
    assert attachment["mime_type"] == "image/jpeg"

    download = student.get(
        f"{API}/{receipt['complaint_id']}/attachments/{attachment['attachment_id']}"
    )
    assert download.status_code == 200
    assert download.headers["x-content-type-options"] == "nosniff"
    stored = Image.open(io.BytesIO(download.content))
    assert stored.size == (40, 30)
    assert len(stored.getexif()) == 0
    assert "exif" not in stored.info


def test_video_metadata_is_removed_and_length_recorded(sign_in, world):
    video = ffmpeg_file(
        ".mp4",
        "-f",
        "lavfi",
        "-i",
        "testsrc=duration=2:size=64x48:rate=10",
        "-metadata",
        "location=+23.9480+090.3790/",
        "-c:v",
        "libx264",
        "-pix_fmt",
        "yuv420p",
    )
    student = sign_in("student_a")
    receipt = student.post(
        API, data=form(world), files=[("files", ("clip.mp4", video, "video/mp4"))]
    ).json()
    [attachment] = student.get(f"{API}/{receipt['complaint_id']}").json()["attachments"]
    assert attachment["kind"] == "VIDEO"
    assert attachment["duration_seconds"] == 2.0

    download = student.get(
        f"{API}/{receipt['complaint_id']}/attachments/{attachment['attachment_id']}"
    )
    with tempfile.NamedTemporaryFile(suffix=".mp4") as copy:
        copy.write(download.content)
        copy.flush()
        tags = subprocess.run(
            ["ffprobe", "-v", "error", "-show_entries", "format_tags", "-of", "json", copy.name],
            capture_output=True,
            text=True,
            check=True,
        ).stdout
    assert "location" not in tags and "+23.9480" not in tags


def test_voice_message(sign_in, world):
    student = sign_in("student_a")
    receipt = student.post(
        API, data=form(world), files=[("voice", ("voice.wav", voice_wav(3), "audio/wav"))]
    ).json()
    [attachment] = student.get(f"{API}/{receipt['complaint_id']}").json()["attachments"]
    assert (attachment["kind"], attachment["duration_seconds"]) == ("VOICE", 3.0)


def test_voice_message_over_3_minutes_is_refused(sign_in, world):
    student = sign_in("student_a")
    before = stored_files()
    response = student.post(
        API, data=form(world), files=[("voice", ("long.wav", voice_wav(181), "audio/wav"))]
    )
    assert response.status_code == 422
    assert response.json() == {
        "detail": "A voice message can be at most 3 minutes long",
        "field": "voice",
        "code": None,
    }
    assert student.get(f"{API}/mine").json() == []  # nothing saved
    assert stored_files() == before


def test_file_type_is_read_from_the_content(sign_in, world):
    student = sign_in("student_a")
    before = stored_files()
    photo = ("ok.jpg", jpeg_with_gps(), "image/jpeg")
    fake = ("photo.jpg", b"<html><script>alert(1)</script></html>", "image/jpeg")
    response = student.post(API, data=form(world), files=[("files", photo), ("files", fake)])
    assert response.status_code == 422
    assert response.json()["field"] == "files"
    assert student.get(f"{API}/mine").json() == []
    assert stored_files() == before  # the photo saved first was removed again

    audio_as_file = student.post(
        API, data=form(world), files=[("files", ("a.wav", voice_wav(1), "audio/wav"))]
    )
    assert audio_as_file.status_code == 422  # recordings go in the voice slot


def test_at_most_five_files(sign_in, world):
    student = sign_in("student_a")
    photo = ("p.jpg", jpeg_with_gps(), "image/jpeg")
    response = student.post(API, data=form(world), files=[("files", photo)] * 6)
    assert (response.status_code, response.json()["detail"]) == (
        422,
        "You can attach at most 5 files",
    )
    response = student.post(API, data=form(world), files=[("files", photo)] * 5)
    assert response.status_code == 201


# Editing and withdrawing (FR-SUB-09/10, BR-02)


def test_edit_keeps_revisions_and_withdraw_keeps_the_complaint(sign_in, world):
    student = sign_in("student_a")
    complaint_id = student.post(API, data=form(world)).json()["complaint_id"]
    edited = student.put(
        f"{API}/{complaint_id}",
        json={
            "title": "Projector and screen broken in 204",
            "description": "Neither the projector nor the motorised screen in room 204 works.",
            "category_id": world["fans_TUA"],
        },
    )
    assert edited.status_code == 204, edited.text
    detail = student.get(f"{API}/{complaint_id}").json()
    assert detail["title"] == "Projector and screen broken in 204"
    assert detail["location"] is None
    assert [r["revision_no"] for r in detail["revisions"]] == [1, 2]
    assert detail["revisions"][0]["title"] == "Projector broken in room 204"

    assert student.post(f"{API}/{complaint_id}/withdraw").status_code == 204
    assert student.get(f"{API}/{complaint_id}").json()["status"] == "WITHDRAWN"
    late_edit = student.put(
        f"{API}/{complaint_id}",
        json={
            "title": "A long enough title",
            "description": "x" * 40,
            "category_id": world["fans_TUA"],
        },
    )
    assert late_edit.status_code == 409


def test_no_changes_once_review_starts(sign_in, world, owner):
    student = sign_in("student_a")
    complaint_id = student.post(API, data=form(world)).json()["complaint_id"]
    owner.execute(
        "UPDATE complaint SET status = 'UNDER_REVIEW', claimed_by_id = %s, claimed_at = now()"
        " WHERE complaint_id = %s",
        (world["reviewer_a"], complaint_id),
    )
    response = student.post(f"{API}/{complaint_id}/withdraw")
    assert response.status_code == 409
    assert "review has started" in response.json()["detail"]


def test_other_peoples_complaints_are_not_found(sign_in, world):
    owner_browser = sign_in("student_a")
    receipt = owner_browser.post(
        API, data=form(world), files=[("files", ("p.jpg", jpeg_with_gps(), "image/jpeg"))]
    ).json()
    complaint_id = receipt["complaint_id"]
    attachment_id = owner_browser.get(f"{API}/{complaint_id}").json()["attachments"][0][
        "attachment_id"
    ]

    # Other complainants, another institution, and staff outside the
    # complaint's scope (the Admin; Management before routing).
    for username in ("student_c", "student_b", "admin_a", "manager_a"):
        other = sign_in(username)
        assert other.get(f"{API}/{complaint_id}").status_code == 404, username
        assert other.get(f"{API}/{complaint_id}/attachments/{attachment_id}").status_code == 404
        assert other.get(f"{API}/mine").json() == []
    # The Complaint Authority reviews it (S2-01).
    reviewer = sign_in("reviewer_a")
    assert reviewer.get(f"{API}/{complaint_id}").status_code == 200
    assert reviewer.get(f"{API}/{complaint_id}/attachments/{attachment_id}").status_code == 200
    assert sign_in("student_c").post(f"{API}/{complaint_id}/withdraw").status_code == 404
    assert sign_in("student_b").post(f"{API}/{complaint_id}/withdraw").status_code == 404


def test_signed_out_users_are_turned_away(client, world):
    assert client.get(f"{API}/mine").status_code == 401
    assert client.post(API, data=form(world)).status_code == 401
