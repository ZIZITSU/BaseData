"""Sign-up, verification, sign-in, lockout, sessions and password reset (S1-02, S1-03)."""

from helpers import PASSWORD, last_email, link_token, otp_code

from app import email

API = "/api/v1/auth"


def sign_up(client, world, **changes):
    body = {
        "institution_id": world["TUA"],
        "username": "nadia",
        "full_name": "Nadia Rahman",
        "email": "nadia@tua.edu",
        "password": "Room-204-fan",
        "privacy_accepted": True,
    } | changes
    return client.post(f"{API}/sign-up", json=body)


# Sign-up and email verification (FR-AUTH-01..03)


def test_institutions_lists_active_institutions(client, world, owner):
    owner.execute("UPDATE institution SET status = 'SUSPENDED' WHERE short_code = 'TUB'")
    response = client.get(f"{API}/institutions")
    assert response.status_code == 200
    assert [i["short_code"] for i in response.json()] == ["TUA"]


def test_sign_up_emails_a_code_that_activates_and_signs_in(client, world, owner):
    response = sign_up(client, world)
    assert response.status_code == 201, response.text
    status = owner.execute("SELECT status, password_hash FROM app_user WHERE username = 'nadia'")
    row = status.fetchone()
    assert row["status"] == "PENDING_VERIFICATION"
    assert row["password_hash"].startswith("$argon2id$")

    code = otp_code(last_email("nadia@tua.edu"))
    response = client.post(f"{API}/verify-email", json={"email": "nadia@tua.edu", "code": code})
    assert response.status_code == 200, response.text
    assert response.json()["role"] == "COMPLAINANT"
    assert client.get(f"{API}/me").json()["username"] == "nadia"


def test_sign_up_refuses_an_email_outside_the_institution(client, world):
    response = sign_up(client, world, email="nadia@gmail.com")
    assert response.status_code == 422
    assert response.json() == {
        "detail": "Use your Test University A email address",
        "field": "email",
        "code": None,
    }


def test_sign_up_needs_privacy_consent(client, world):
    response = sign_up(client, world, privacy_accepted=False)
    assert response.status_code == 422
    assert response.json()["field"] == "privacy_accepted"


def test_sign_up_password_rules(client, world):
    for password, message in [
        ("short1", "Password must be 8–128 characters"),
        ("no-digits-here", "Password must contain at least one letter and one digit"),
        ("Password123", "This password is too common. Please choose another"),
    ]:
        response = sign_up(client, world, password=password)
        assert response.status_code == 422
        assert response.json() == {"detail": message, "field": "password", "code": None}


def test_sign_up_maps_duplicates_and_bad_usernames_to_fields(client, world):
    response = sign_up(client, world, email="student_a@tua.edu")
    assert (response.status_code, response.json()["field"]) == (422, "email")
    response = sign_up(client, world, username="student_a")
    assert (response.status_code, response.json()["detail"]) == (422, "This username is taken")
    response = sign_up(client, world, username="No Spaces!")
    assert (response.status_code, response.json()["field"]) == (422, "username")


def test_wrong_codes_are_counted_and_end_the_code(client, world):
    sign_up(client, world)
    code = otp_code(last_email("nadia@tua.edu"))
    for _ in range(5):
        response = client.post(
            f"{API}/verify-email", json={"email": "nadia@tua.edu", "code": "000000"}
        )
        assert response.status_code == 422
        assert response.json()["field"] == "code"
    # The attempts were kept even though each request failed.
    response = client.post(f"{API}/verify-email", json={"email": "nadia@tua.edu", "code": code})
    assert response.status_code == 422


def test_resend_code_waits_a_minute(client, world, owner):
    sign_up(client, world)
    response = client.post(f"{API}/resend-code", json={"email": "nadia@tua.edu"})
    assert response.status_code == 429
    owner.execute("UPDATE email_otp SET created_at = now() - interval '61 seconds'")
    assert client.post(f"{API}/resend-code", json={"email": "nadia@tua.edu"}).status_code == 202
    assert len([sent for sent in email.outbox if sent.to == "nadia@tua.edu"]) == 2


def test_resend_code_says_nothing_about_unknown_emails(client, world):
    response = client.post(f"{API}/resend-code", json={"email": "ghost@tua.edu"})
    assert response.status_code == 202


def test_unverified_account_cannot_sign_in(client, world):
    sign_up(client, world)
    response = client.post(
        f"{API}/sign-in", json={"identifier": "nadia", "password": "Room-204-fan"}
    )
    assert response.status_code == 401
    assert response.json()["code"] == "VERIFY_EMAIL"


# Sign-in, lockout and sessions (FR-AUTH-04/05, NFR-SEC-04)


def test_sign_in_with_email_or_username_sets_a_secure_cookie(client, world):
    response = client.post(
        f"{API}/sign-in", json={"identifier": "Student_A@tua.edu", "password": PASSWORD}
    )
    assert response.status_code == 200, response.text
    cookie = response.headers["set-cookie"].lower()
    for flag in ("httponly", "secure", "samesite=lax", "path=/"):
        assert flag in cookie
    assert response.json()["full_name"] == "Student A"

    response = client.post(f"{API}/sign-in", json={"identifier": "student_a", "password": PASSWORD})
    assert response.status_code == 200


def test_remember_me_keeps_a_complainant_signed_in_for_7_days(client, world):
    response = client.post(
        f"{API}/sign-in", json={"identifier": "student_a", "password": PASSWORD, "remember": True}
    )
    assert "max-age=604" in response.headers["set-cookie"].lower()  # ~604800 s


def test_wrong_password_and_unknown_user_get_the_same_answer(client, world):
    wrong = client.post(
        f"{API}/sign-in", json={"identifier": "student_a", "password": "Wrong-pass-1"}
    )
    unknown = client.post(
        f"{API}/sign-in", json={"identifier": "ghost", "password": "Wrong-pass-1"}
    )
    assert wrong.status_code == unknown.status_code == 401
    assert (
        wrong.json()
        == unknown.json()
        == {
            "detail": "Wrong email, username or password",
            "field": None,
            "code": None,
        }
    )


def test_five_failures_lock_the_account(client, world, owner):
    for attempt in range(1, 6):
        response = client.post(
            f"{API}/sign-in", json={"identifier": "student_a", "password": "Nope-12345"}
        )
        assert response.status_code == 401
        assert response.json()["code"] == ("LOCKED" if attempt == 5 else None)
    response = client.post(f"{API}/sign-in", json={"identifier": "student_a", "password": PASSWORD})
    assert response.status_code == 401
    assert response.json()["code"] == "LOCKED"
    logged = owner.execute(
        "SELECT count(*) AS n FROM action_log WHERE action_type = 'SIGN_IN'"
        " AND details ->> 'success' = 'false'"
    ).fetchone()["n"]
    assert logged == 5


def test_me_needs_a_session(client, world):
    response = client.get(f"{API}/me")
    assert response.status_code == 401
    assert response.json()["detail"] == "Please sign in"


def test_sign_out_ends_the_session(sign_in, world):
    browser = sign_in("student_a")
    assert browser.post(f"{API}/sign-out").status_code == 204
    assert browser.get(f"{API}/me").status_code == 401


def test_sign_out_of_all_devices(sign_in, world):
    laptop = sign_in("student_a")
    phone = sign_in("student_a")
    response = laptop.post(f"{API}/sign-out-all")
    assert response.json() == {"sessions_ended": 2}
    assert phone.get(f"{API}/me").status_code == 401
    assert laptop.get(f"{API}/me").status_code == 401


def test_deactivated_user_is_signed_out_and_cannot_sign_in(sign_in, client, world, owner):
    browser = sign_in("student_a")
    owner.execute("UPDATE app_user SET status = 'DEACTIVATED' WHERE username = 'student_a'")
    assert browser.get(f"{API}/me").status_code == 401
    response = client.post(f"{API}/sign-in", json={"identifier": "student_a", "password": PASSWORD})
    assert (response.status_code, response.json()["code"]) == (401, "INACTIVE")


# Password reset (FR-AUTH-06)


def test_password_reset_link(client, sign_in, world):
    other_browser = sign_in("student_a")
    assert (
        client.post(f"{API}/forgot-password", json={"email": "student_a@tua.edu"}).status_code
        == 202
    )
    token = link_token(last_email("student_a@tua.edu"))

    info = client.get(f"{API}/token-info", params={"token": token})
    assert info.json() == {
        "purpose": "PASSWORD_RESET",
        "full_name": "Student A",
        "email": "student_a@tua.edu",
    }
    weak = client.post(f"{API}/set-password", json={"token": token, "password": "weak"})
    assert weak.status_code == 422
    response = client.post(
        f"{API}/set-password", json={"token": token, "password": "New-pass-2026"}
    )
    assert response.json() == {"purpose": "PASSWORD_RESET"}

    assert other_browser.get(f"{API}/me").status_code == 401  # sessions ended
    sign_in("student_a", "New-pass-2026")
    again = client.post(f"{API}/set-password", json={"token": token, "password": "Other-pass-1"})
    assert (again.status_code, again.json()["field"]) == (422, "token")


def test_password_reset_says_nothing_about_unknown_emails(client, world):
    assert client.post(f"{API}/forgot-password", json={"email": "ghost@tua.edu"}).status_code == 202
    response = client.get(f"{API}/token-info", params={"token": "made-up"})
    assert response.status_code == 404


def test_sign_in_is_rate_limited_per_address(client, world):
    """TH-03, NFR-SEC-06: 10 sign-in attempts a minute per address, wrong
    passwords included."""
    attempt = {"identifier": "student_a", "password": "wrong-pass-1"}
    for _ in range(4):
        assert client.post(f"{API}/sign-in", json=attempt).status_code == 401
    other = {"identifier": "nobody", "password": "wrong-pass-1"}
    for _ in range(6):
        assert client.post(f"{API}/sign-in", json=other).status_code == 401
    refused = client.post(f"{API}/sign-in", json=attempt)
    assert (refused.status_code, refused.json()["detail"]) == (
        429,
        "Too many attempts. Please wait a few minutes and try again",
    )
    elsewhere = client.post(
        f"{API}/sign-in", json=attempt, headers={"x-forwarded-for": "198.51.100.7"}
    )
    assert elsewhere.status_code == 401
