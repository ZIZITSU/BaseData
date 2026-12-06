"""Shared fixtures.

Tests run against a separate database, clearissue_test, which `make test-api`
drops, creates and migrates before running pytest. The API connects to it as
clearissue_app (TEST_DATABASE_URL), exactly as in production; the fixtures
set up data as the owner (TEST_OWNER_DATABASE_URL), bypassing row-level
security. Every test starts from empty tables.

Emails are not sent: they are collected in app.email.outbox.
"""

import os
import tempfile
from collections.abc import Callable, Iterator

# Settings are read once, at import: point them at the test database first.
os.environ["DATABASE_URL"] = os.environ.get(
    "TEST_DATABASE_URL", "postgresql://clearissue_app:clearissue_app@localhost:5433/clearissue_test"
)
os.environ["SMTP_HOST"] = ""
# Test the production cookie (Secure), whatever the development stack uses.
os.environ["COOKIE_SECURE"] = "true"
os.environ["UPLOAD_DIR"] = tempfile.mkdtemp(prefix="clearissue-uploads-")
OWNER_URL = os.environ.get(
    "TEST_OWNER_DATABASE_URL", "postgresql://clearissue:clearissue@localhost:5433/clearissue_test"
)

import psycopg  # noqa: E402
import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from helpers import BASE_URL, PASSWORD  # noqa: E402
from psycopg.rows import dict_row  # noqa: E402

from app import email  # noqa: E402
from app.main import app  # noqa: E402
from app.security import hash_password  # noqa: E402

PASSWORD_HASH = hash_password(PASSWORD)


@pytest.fixture(scope="session")
def owner() -> Iterator[psycopg.Connection]:
    """A superuser connection to the test database, for setup and checks."""
    with psycopg.connect(OWNER_URL, autocommit=True, row_factory=dict_row) as conn:
        yield conn


@pytest.fixture(scope="session")
def _lifespan() -> Iterator[None]:
    # Entering the client runs the app's lifespan, which opens the pool once.
    with TestClient(app, base_url=BASE_URL):
        yield


@pytest.fixture(autouse=True)
def _clean(owner: psycopg.Connection) -> None:
    # The action log refuses TRUNCATE (trg_log_locked_truncate, FR-AUD-02);
    # only this test-database reset switches the triggers off to empty it.
    owner.execute("SET session_replication_role = replica")
    owner.execute("TRUNCATE institution, app_user, rate_limit RESTART IDENTITY CASCADE")
    owner.execute("SET session_replication_role = DEFAULT")
    email.outbox.clear()


@pytest.fixture
def client(_lifespan: None) -> TestClient:
    """A browser with no session."""
    return TestClient(app, base_url=BASE_URL)


@pytest.fixture
def sign_in(_lifespan: None) -> Callable[..., TestClient]:
    """sign_in('student_a') returns a new browser signed in as that user."""

    browsers = 0

    def _sign_in(identifier: str, password: str = PASSWORD) -> TestClient:
        nonlocal browsers
        browsers += 1
        browser = TestClient(app, base_url=BASE_URL)
        # Each browser is its own client address, so the sign-in rate limit
        # (10 a minute per address, TH-03) applies per browser.
        response = browser.post(
            "/api/v1/auth/sign-in",
            json={"identifier": identifier, "password": password},
            headers={"x-forwarded-for": f"192.0.2.{browsers}"},
        )
        assert response.status_code == 200, response.text
        return browser

    return _sign_in


@pytest.fixture
def world(owner: psycopg.Connection) -> dict[str, int]:
    """Two institutions with departments, categories and active users, all
    with the password PASSWORD. Returns ids by name, e.g. world['student_a']."""
    ids: dict[str, int] = {}

    def add(name: str, sql: str, params: tuple) -> int:
        ids[name] = owner.execute(sql, params).fetchone()["id"]
        return ids[name]

    for code in ("TUA", "TUB"):
        inst = add(
            code,
            "INSERT INTO institution (name, short_code) VALUES (%s, %s)"
            " RETURNING institution_id AS id",
            (f"Test University {code[-1]}", code),
        )
        owner.execute(
            "INSERT INTO institution_domain (institution_id, domain) VALUES (%s, %s)",
            (inst, f"{code.lower()}.edu"),
        )
        add(
            f"facilities_{code}",
            "INSERT INTO department (institution_id, name, type)"
            " VALUES (%s, 'Facilities', 'ADMINISTRATIVE') RETURNING department_id AS id",
            (inst,),
        )
        add(
            f"electrical_{code}",
            "INSERT INTO category (institution_id, name, description, default_department_id)"
            " VALUES (%s, 'Electrical', 'Lights, fans, sockets', %s) RETURNING category_id AS id",
            (inst, ids[f"facilities_{code}"]),
        )

    add(
        "fans_TUA",
        "INSERT INTO category (institution_id, parent_id, name) VALUES (%s, %s, 'Fans')"
        " RETURNING category_id AS id",
        (ids["TUA"], ids["electrical_TUA"]),
    )
    add(
        "harassment_TUA",
        "INSERT INTO category (institution_id, name, is_sensitive) VALUES (%s, 'Harassment', true)"
        " RETURNING category_id AS id",
        (ids["TUA"],),
    )

    users = [
        ("student_a", "TUA", "COMPLAINANT", None),
        ("student_c", "TUA", "COMPLAINANT", None),
        ("admin_a", "TUA", "INSTITUTION_ADMIN", None),
        ("reviewer_a", "TUA", "AUTHORITY", None),
        ("manager_a", "TUA", "MANAGEMENT", "facilities_TUA"),
        ("worker_a", "TUA", "WORKER", "facilities_TUA"),
        ("student_b", "TUB", "COMPLAINANT", None),
        ("admin_b", "TUB", "INSTITUTION_ADMIN", None),
        ("operator", None, "PLATFORM_OPERATOR", None),
    ]
    for username, code, role, department in users:
        add(
            username,
            "INSERT INTO app_user (institution_id, department_id, username, full_name, email, role,"
            "                      status, password_hash, email_verified_at, privacy_accepted_at)"
            " VALUES (%s, %s, %s, %s, %s, %s, 'ACTIVE', %s, now(), now()) RETURNING user_id AS id",
            (
                ids[code] if code else None,
                ids[department] if department else None,
                username,
                username.replace("_", " ").title(),
                f"{username}@{code.lower() if code else 'platform'}.edu",
                role,
                PASSWORD_HASH,
            ),
        )
    return ids
