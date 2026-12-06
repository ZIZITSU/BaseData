"""Emergency contacts through the API (S4-03). The rules are tested in
db/tests/0021; these check each endpoint end to end."""

API = "/api/v1"

CONTACT = {
    "display_name": "Duty electrician",
    "designation": "Facilities",
    "phone": "+8801711000000",
}


def test_manage_and_read_the_directory(sign_in, world):
    admin = sign_in("admin_a")
    missing = admin.get(f"{API}/emergency/contacts").json()["departments_without_contact"]
    assert [d["department_id"] for d in missing] == [world["facilities_TUA"]]

    security = admin.post(
        f"{API}/emergency/contacts",
        json={"display_name": "Campus security", "designation": "Gate", "phone": "+8801700000001"},
    )
    assert security.status_code == 201

    manager = sign_in("manager_a")
    added = manager.post(
        f"{API}/emergency/contacts", json=CONTACT | {"department_id": world["facilities_TUA"]}
    )
    assert added.status_code == 201
    contact_id = added.json()["id"]
    changed = manager.put(
        f"{API}/emergency/contacts/{contact_id}",
        json=CONTACT
        | {
            "phone": "+8801711999999",
            "is_primary": True,
            "duty_hours": [{"day": 1, "start": "08:00", "end": "17:00"}],
        },
    )
    assert changed.status_code == 204, changed.text
    assert (
        manager.post(
            f"{API}/emergency/confirm", json={"department_id": world["facilities_TUA"]}
        ).status_code
        == 204
    )

    student = sign_in("student_a")
    directory = student.get(f"{API}/emergency/contacts").json()
    assert [c["display_name"] for c in directory["contacts"]] == [
        "Campus security",
        "Duty electrician",
    ]
    assert directory["contacts"][1]["phone"] == "+8801711999999"
    assert directory["contacts"][1]["is_primary"] is True
    assert directory["manageable_departments"] == []
    assert directory["departments_without_contact"] == []
    assert student.post(f"{API}/emergency/contacts/{contact_id}/call").status_code == 204

    assert admin.get(f"{API}/emergency/contacts").json()["departments_without_contact"] == []


def test_emergency_contacts_not_allowed(sign_in, world):
    student = sign_in("student_a")
    refused = student.post(
        f"{API}/emergency/contacts", json=CONTACT | {"department_id": world["facilities_TUA"]}
    )
    assert refused.status_code == 403
    institution_wide = sign_in("manager_a").post(f"{API}/emergency/contacts", json=CONTACT)
    assert institution_wide.status_code == 403

    bad = sign_in("admin_a").post(
        f"{API}/emergency/contacts", json=CONTACT | {"phone": "01711000000"}
    )
    assert (bad.status_code, bad.json()["field"]) == (422, "phone")
    assert student.post(f"{API}/emergency/contacts/999/call").status_code == 404
