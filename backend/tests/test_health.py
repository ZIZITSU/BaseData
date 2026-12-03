def test_health_reports_ok_and_applied_schema(client):
    response = client.get("/api/v1/health")

    assert response.status_code == 200
    body = response.json()
    assert body["status"] == "ok"
    # Migrations are applied, so a version such as "0009_action_log" is reported.
    assert body["schema_version"] is not None
