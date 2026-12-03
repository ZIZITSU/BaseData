"""Institution Admin console and Platform Operator (S1-01), with the 403
rules and their logging (S1-03)."""

from helpers import PASSWORD, last_email, link_token

ADMIN = "/api/v1/admin"
PLATFORM = "/api/v1/platform"


def test_admin_manages_departments(sign_in, world, owner):
    admin = sign_in("admin_a")
    created = admin.post(f"{ADMIN}/departments", json={"name": "Library", "type": "ADMINISTRATIVE"})
    assert created.status_code == 201, created.text
    library = created.json()["id"]

    names = [d["name"] for d in admin.get(f"{ADMIN}/departments").json()]
    assert names == ["Facilities", "Library"]  # TUB's department is not listed

    duplicate = admin.post(f"{ADMIN}/departments", json={"name": "Library", "type": "ACADEMIC"})
    assert duplicate.status_code == 422
    assert duplicate.json()["field"] == "name"

    changed = admin.put(
        f"{ADMIN}/departments/{library}",
        json={"name": "Central Library", "type": "ADMINISTRATIVE", "is_active": False},
    )
    assert changed.status_code == 204
    logged = owner.execute(
        "SELECT details FROM action_log WHERE action_type = 'CONFIG_CHANGED' ORDER BY log_id DESC"
    ).fetchone()["details"]
    assert logged["old"]["name"] == "Library" and logged["new"]["is_active"] is False


def test_only_admins_use_the_console_and_refusals_are_logged(sign_in, world, owner):
    reviewer = sign_in("reviewer_a")
    for response in (
        reviewer.get(f"{ADMIN}/departments"),
        reviewer.post(f"{ADMIN}/departments", json={"name": "Rogue", "type": "ACADEMIC"}),
        reviewer.get(f"{ADMIN}/users"),
        reviewer.get(f"{PLATFORM}/institutions"),
    ):
        assert response.status_code == 403
        assert response.json()["detail"] == "You do not have permission to do this."

    logged = owner.execute(
        "SELECT actor_id, details ->> 'path' AS path FROM action_log"
        " WHERE action_type = 'ACCESS_DENIED' ORDER BY log_id"
    ).fetchall()
    assert [row["actor_id"] for row in logged] == [world["reviewer_a"]] * 4
    assert logged[0]["path"] == "/api/v1/admin/departments"


def test_admin_cannot_touch_another_institution(sign_in, world):
    admin = sign_in("admin_a")
    response = admin.put(
        f"{ADMIN}/departments/{world['facilities_TUB']}",
        json={"name": "Taken", "type": "ACADEMIC", "is_active": True},
    )
    assert response.status_code == 404
    response = admin.post(f"{ADMIN}/users/{world['student_b']}/deactivate")
    assert response.status_code == 404


def test_admin_manages_categories(sign_in, world, owner):
    admin = sign_in("admin_a")
    created = admin.post(
        f"{ADMIN}/categories",
        json={
            "name": "Sockets",
            "description": "Broken or sparking sockets",
            "parent_id": world["electrical_TUA"],
            "requires_site_visit": True,
            "default_department_id": world["facilities_TUA"],
        },
    )
    assert created.status_code == 201, created.text
    sla_rows = owner.execute(
        "SELECT count(*) AS n FROM sla_policy WHERE category_id = %s", (created.json()["id"],)
    ).fetchone()["n"]
    assert sla_rows == 4

    nested = admin.post(
        f"{ADMIN}/categories", json={"name": "Bulbs", "parent_id": world["fans_TUA"]}
    )
    assert nested.status_code == 422
    assert nested.json() == {
        "detail": "Choose a top-level category as the parent",
        "field": "parent_id",
        "code": None,
    }

    updated = admin.put(
        f"{ADMIN}/categories/{world['harassment_TUA']}",
        json={"name": "Harassment", "is_sensitive": True, "is_active": False},
    )
    assert updated.status_code == 204
    categories = {c["name"]: c for c in admin.get(f"{ADMIN}/categories").json()}
    assert categories["Harassment"]["is_active"] is False
    assert categories["Sockets"]["parent_id"] == world["electrical_TUA"]


def test_invited_staff_set_a_password_and_sign_in(sign_in, client, world, owner):
    admin = sign_in("admin_a")
    invited = admin.post(
        f"{ADMIN}/users",
        json={
            "username": "karim",
            "full_name": "Karim Uddin",
            "email": "karim@tua.edu",
            "role": "WORKER",
            "department_id": world["facilities_TUA"],
            "designation": "Electrician",
            "skill_category_ids": [world["electrical_TUA"], world["fans_TUA"]],
        },
    )
    assert invited.status_code == 201, invited.text
    karim = invited.json()["id"]

    users = {u["username"]: u for u in admin.get(f"{ADMIN}/users").json()}
    assert users["karim"]["status"] == "PENDING_VERIFICATION"
    assert users["karim"]["skill_category_ids"] == sorted(
        [world["electrical_TUA"], world["fans_TUA"]]
    )

    # A resend replaces the first link.
    first_token = link_token(last_email("karim@tua.edu"))
    assert admin.post(f"{ADMIN}/users/{karim}/invitation").status_code == 202
    token = link_token(last_email("karim@tua.edu"))
    assert client.get("/api/v1/auth/token-info", params={"token": first_token}).status_code == 404
    info = client.get("/api/v1/auth/token-info", params={"token": token}).json()
    assert info["purpose"] == "INVITATION"

    accepted = client.post("/api/v1/auth/set-password", json={"token": token, "password": PASSWORD})
    assert accepted.json() == {"purpose": "INVITATION"}
    worker = sign_in("karim")
    assert worker.get("/api/v1/auth/me").json()["role"] == "WORKER"

    # Once accepted, no more invitations.
    assert admin.post(f"{ADMIN}/users/{karim}/invitation").status_code == 409


def test_invitation_rules_come_back_as_field_errors(sign_in, world):
    admin = sign_in("admin_a")
    base = {"username": "boss", "full_name": "Boss Person", "email": "boss@tua.edu"}
    no_department = admin.post(f"{ADMIN}/users", json=base | {"role": "MANAGEMENT"})
    assert (no_department.status_code, no_department.json()["field"]) == (422, "department_id")
    taken = admin.post(
        f"{ADMIN}/users", json=base | {"role": "AUTHORITY", "email": "worker_a@tua.edu"}
    )
    assert (taken.status_code, taken.json()["field"]) == (422, "email")
    complainant = admin.post(f"{ADMIN}/users", json=base | {"role": "COMPLAINANT"})
    assert complainant.status_code == 422  # not a staff role


def test_invited_staff_need_an_email_on_the_institution_domain(sign_in, world):
    # SRS 8.1.4: staff emails follow the same domain rule as sign-up.
    admin = sign_in("admin_a")
    base = {"username": "boss", "full_name": "Boss Person", "role": "AUTHORITY"}
    for email in ("boss@gmail.com", "boss@tub.edu"):
        refused = admin.post(f"{ADMIN}/users", json=base | {"email": email})
        assert refused.status_code == 422, email
        assert refused.json() | {"code": None} == {
            "detail": "The email address must end in @tua.edu",
            "field": "email",
            "code": None,
        }
    assert admin.post(f"{ADMIN}/users", json=base | {"email": "boss@tua.edu"}).status_code == 201


def test_admin_changes_and_deactivates_staff(sign_in, world):
    admin = sign_in("admin_a")
    worker = sign_in("worker_a")

    changed = admin.put(
        f"{ADMIN}/users/{world['worker_a']}",
        json={"role": "AUTHORITY", "is_sensitive_reviewer": True},
    )
    assert changed.status_code == 204, changed.text
    self_demote = admin.put(f"{ADMIN}/users/{world['admin_a']}", json={"role": "AUTHORITY"})
    assert self_demote.status_code == 409

    assert admin.post(f"{ADMIN}/users/{world['worker_a']}/deactivate").status_code == 204
    assert worker.get("/api/v1/auth/me").status_code == 401
    again = admin.post(f"{ADMIN}/users/{world['worker_a']}/deactivate")
    assert again.status_code == 409


def test_operator_creates_an_institution_and_invites_its_admin(sign_in, client, world):
    operator = sign_in("operator")
    created = operator.post(
        f"{PLATFORM}/institutions",
        json={
            "name": "North South University",
            "short_code": "nsu",
            "domains": ["nsu.edu", "northsouth.edu"],
            "admin_username": "nsu_admin",
            "admin_full_name": "Nsu Admin",
            "admin_email": "admin@nsu.edu",
        },
    )
    assert created.status_code == 201, created.text
    listed = {i["short_code"]: i for i in operator.get(f"{PLATFORM}/institutions").json()}
    assert listed["NSU"]["domains"] == ["northsouth.edu", "nsu.edu"]
    assert set(listed) == {"TUA", "TUB", "NSU"}

    token = link_token(last_email("admin@nsu.edu"))
    client.post("/api/v1/auth/set-password", json={"token": token, "password": PASSWORD})
    nsu_admin = sign_in("admin@nsu.edu")
    assert nsu_admin.get(f"{ADMIN}/departments").json() == []

    no_domain = operator.post(
        f"{PLATFORM}/institutions",
        json={
            "name": "Empty",
            "short_code": "EMP",
            "domains": [],
            "admin_username": "emp_admin",
            "admin_full_name": "Emp Admin",
            "admin_email": "admin@emp.edu",
        },
    )
    assert (no_domain.status_code, no_domain.json()["field"]) == (422, "domains")


def test_new_institution_admin_needs_an_email_on_its_domains(sign_in, owner, world):
    operator = sign_in("operator")
    refused = operator.post(
        f"{PLATFORM}/institutions",
        json={
            "name": "Brac University",
            "short_code": "BRACU",
            "domains": ["bracu.ac.bd"],
            "admin_username": "bracu_admin",
            "admin_full_name": "Bracu Admin",
            "admin_email": "admin@bra.ac.bd",
        },
    )
    assert refused.status_code == 422, refused.text
    assert refused.json()["field"] == "email"
    assert refused.json()["detail"] == "The email address must end in @bracu.ac.bd"
    # Nothing of the institution is left behind.
    left = owner.execute("SELECT count(*) AS n FROM institution WHERE short_code = 'BRACU'")
    assert left.fetchone()["n"] == 0


def test_operator_sees_no_complaints(sign_in, world):
    operator = sign_in("operator")
    assert operator.get("/api/v1/complaints/mine").json() == []
    assert operator.get(f"{ADMIN}/users").status_code == 403
