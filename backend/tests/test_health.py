def test_health_reports_ok_and_applied_schema(client):
    response = client.get("/api/v1/health")

    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    # Migrations are applied, so a version such as "0009_action_log" is reported.
    assert body["schema_version"] is not None


def test_requests_commit_before_the_response_is_sent():
    # The test client waits for everything, so a commit that runs after the
    # response would go unnoticed here; in a browser the next request could
    # then miss what this one wrote (e.g. a new session). See app/db.py.
    from typing import get_args

    from app.db import Conn

    assert get_args(Conn)[1].scope == "function"
