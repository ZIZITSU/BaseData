"""Shared fixtures. Tests run against the real PostgreSQL database named by
DATABASE_URL, with migrations applied (docker compose or the CI service)."""

from collections.abc import Iterator

import pytest
from fastapi.testclient import TestClient

from app.main import app


@pytest.fixture
def client() -> Iterator[TestClient]:
    # Entering the context runs the lifespan, which opens the connection pool.
    with TestClient(app) as test_client:
        yield test_client
