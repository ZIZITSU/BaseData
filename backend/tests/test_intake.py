"""Intake suggestions, privacy and the filing/review handoff."""

import pytest
from test_complaints import form
from test_workflow import approve, file_complaint

from app.ai_intake import Suggestion, redact, suggest

API = "/api/v1"


def test_photo_draft_category_fallback_only_when_unambiguous(monkeypatch):
    options = [
        {
            "category_id": 12,
            "name": "HVAC/Civil",
            "department_id": 1,
            "department_name": "Facilities",
            "is_sensitive": False,
        },
        {
            "category_id": 11,
            "name": "Plumbing",
            "department_id": 1,
            "department_name": "Facilities",
            "is_sensitive": False,
        },
    ]
    draft = Suggestion(
        title="Broken window latch",
        description="The window latch is broken.",
        priority="MEDIUM",
        confidence=0.95,
        source="ollama",
    )
    monkeypatch.setattr("app.ai_intake.model_suggestion", lambda *args: draft.model_copy())
    result = suggest("", "", options, (), (b"image", "image/png"))
    assert result.category_id == 12
    assert result.department_name == "Facilities"
    assert result.confidence == 0.7
    draft.description = "The window latch is broken and the tap is leaking."
    assert suggest("", "", options, (), (b"image", "image/png")).category_id is None


def test_inference_releases_session_lock(client, sign_in, world, owner, monkeypatch):
    student = sign_in("student_a")

    def model(*args):
        # A second request with the same session must work during inference.
        assert student.get(f"{API}/auth/me").status_code == 200
        return Suggestion(
            title="Broken fan",
            description="The classroom fan has stopped working.",
            category_id=world["electrical_TUA"],
            priority="MEDIUM",
            confidence=0.8,
            source="ollama",
        )

    monkeypatch.setattr("app.ai_intake.model_suggestion", model)
    response = student.post(
        f"{API}/intake/suggestions",
        json={"description": "The classroom fan has stopped working."},
    )
    assert response.status_code == 200, response.text
    assert response.json()["source"] == "ollama"


@pytest.mark.parametrize(
    ("description", "category", "emergency"),
    [
        ("The wall socket is sparking near the entrance.", "Electrical", True),
        ("The desk near the entrance has a cracked top.", "Furniture", False),
        ("দ্বিতীয় তলার কল থেকে পানি পড়ছে।", "Plumbing", False),
        ("ল্যাবের ফ্যান চলছে না।", "Electrical", False),
        ("Hall er washroom er tap theke pani portese.", "Plumbing", False),
        ("Lab er WiFi repeatedly disconnect kore.", "IT Support", False),
        ("Something is wrong again.", None, False),
    ],
)
def test_local_intake(monkeypatch, description, category, emergency):
    monkeypatch.setattr("app.ai_intake.model_suggestion", lambda *args: None)
    options = [
        {
            "category_id": index,
            "name": name,
            "department_id": 17,
            "department_name": "Demo department",
            "is_sensitive": name == "Harassment",
        }
        for index, name in enumerate(("Electrical", "Furniture", "Plumbing", "IT Support"), start=1)
    ]
    result = suggest("", description, options, ())
    assert result.category_id == next(
        (item["category_id"] for item in options if item["name"] == category), None
    )
    assert result.emergency is emergency
    assert bool(result.clarification) is (category is None)


def test_redaction_and_invalid_provider_category(monkeypatch):
    stub = Suggestion(
        title="Untrusted model output",
        description="Unknown category",
        category_id=1000,
        priority="HIGH",
        confidence=0.9,
    )
    monkeypatch.setattr("app.ai_intake.model_suggestion", lambda *args: stub)
    raw = "Contact Ada Sample at ada@example.com or +880 1712 345678. Broken fan in the lab."
    cleaned = redact(raw, ("Ada Sample",))
    assert "[redacted]" in cleaned
    assert all(value not in cleaned for value in ("Ada Sample", "ada@example.com", "1712"))
    response = suggest("Broken fan in the lab", raw, [], ("Ada Sample",))
    assert response.category_id is None
    assert response.title == "Broken fan in the lab"


def test_intake_api_keeps_user_in_control(client, sign_in, world, owner, monkeypatch):
    monkeypatch.setattr("app.ai_intake.model_suggestion", lambda *args: None)
    route = f"{API}/intake/suggestions"
    body = {"title": "Wall socket sparking", "description": "The wall socket sparks when used."}
    assert client.post(route, json=body).status_code == 401
    reviewer = sign_in("reviewer_a")
    assert reviewer.post(route, json=body).status_code == 403
    student = sign_in("student_a")
    suggestion = student.post(route, json=body)
    assert suggestion.status_code == 200, suggestion.text
    draft = suggestion.json()
    assert draft["category_id"] == world["electrical_TUA"]
    assert draft["emergency"] is True
    result = student.post(
        f"{API}/complaints",
        data=form(
            world,
            title="Changed title after reviewing",
            description=draft["description"],
            suggestion_id=draft["suggestion_id"],
            suggestion_applied="true",
        ),
    )
    assert result.status_code == 201, result.text
    cid = result.json()["complaint_id"]
    stored = owner.execute(
        "SELECT complaint_id, outcome FROM intake_suggestion WHERE suggestion_id = %s",
        (draft["suggestion_id"],),
    ).fetchone()
    assert stored == {"complaint_id": cid, "outcome": "EDITED"}
    queued = next(
        row for row in reviewer.get(f"{API}/review/queue").json() if row["complaint_id"] == cid
    )
    assert queued["title"] == "Changed title after reviewing"
    assert queued["intake_suggestion"]["title"] == "Wall socket sparking"
    reviewer_detail = reviewer.get(f"{API}/complaints/{cid}").json()
    assert reviewer_detail["intake_suggestion"]["title"] == "Wall socket sparking"
    assert reviewer_detail["intake_suggestion"]["category_name"] == "Electrical"
    assert student.get(f"{API}/complaints/{cid}").json()["intake_suggestion"] is None
    assert not sign_in("student_b").get(f"{API}/complaints/{cid}").is_success


def test_voice_api_is_local_and_redacts_names(client, sign_in, world, monkeypatch):
    route = f"{API}/intake/transcription"
    files = {"voice": ("sample.wav", b"test data", "audio/wav")}
    data = {"language": "bn"}
    assert client.post(route, data=data, files=files).status_code == 401
    assert sign_in("manager_a").post(route, data=data, files=files).status_code == 403

    def transcript(contents, language):
        assert contents == b"test data"
        assert language == "bn"
        return "ট্যাপ থেকে পানি পড়ছে। Email test@example.com."

    monkeypatch.setattr("app.api.v1.intake.transcribe", transcript)
    response = sign_in("student_a").post(route, data=data, files=files)
    assert response.status_code == 200
    assert response.json()["text"] == "ট্যাপ থেকে পানি পড়ছে। Email [redacted]."


def test_management_returns_misrouted_complaint(sign_in, world):
    cid = file_complaint(sign_in, world)
    approve(sign_in, cid)
    route = f"{API}/complaints/{cid}/return-routing"
    assert sign_in("student_a").post(route, json={"reason": "Wrong team"}).status_code == 403
    manager = sign_in("manager_a")
    assert manager.post(route, json={"reason": ""}).status_code == 422
    assert manager.post(route, json={"reason": "Wrong team"}).status_code == 204
    queue = sign_in("reviewer_a").get(f"{API}/review/queue").json()
    card = next(row for row in queue if row["complaint_id"] == cid)
    assert card["status"] == "SUBMITTED"
    assert card["department_id"] is None
    assert card["routing_reason"] == "Wrong team"
