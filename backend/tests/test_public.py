"""The public feed through the API (S4-01). The rules are tested in
db/tests/0019; these check each endpoint end to end."""

from test_workflow import approve, file_complaint

API = "/api/v1"


def public_complaint(sign_in, world, **changes) -> int:
    complaint_id = file_complaint(sign_in, world, **changes)
    approve(sign_in, complaint_id)
    return complaint_id


def test_members_browse_filter_and_search_the_feed(sign_in, world):
    public_complaint(sign_in, world, title="Projector broken in room 204")
    leak = public_complaint(
        sign_in, world, title="Water leak near the library", is_anonymous="true"
    )
    private = file_complaint(sign_in, world, visibility="PRIVATE")
    approve(sign_in, private)

    reviewer = sign_in("reviewer_a")
    feed = reviewer.get(f"{API}/public/complaints").json()
    assert [card["title"] for card in feed["items"]] == [
        "Water leak near the library",
        "Projector broken in room 204",
    ]
    assert feed["items"][0]["author_name"] is None  # anonymous
    assert feed["has_more"] is False

    found = reviewer.get(f"{API}/public/complaints", params={"q": "LIBRARY"}).json()
    assert [card["complaint_id"] for card in found["items"]] == [leak]
    resolved = reviewer.get(f"{API}/public/complaints", params={"status": "RESOLVED"}).json()
    assert resolved["items"] == []
    assert reviewer.get(f"{API}/public/complaints/{private}").status_code == 404


def test_upvote_comment_report_and_moderate(sign_in, world):
    complaint_id = public_complaint(sign_in, world)
    manager = sign_in("manager_a")

    assert manager.post(f"{API}/public/complaints/{complaint_id}/upvote").status_code == 204
    again = manager.post(f"{API}/public/complaints/{complaint_id}/upvote")
    assert again.status_code == 409
    own = sign_in("student_a").post(f"{API}/public/complaints/{complaint_id}/upvote")
    assert (own.status_code, own.json()["detail"]) == (409, "You cannot upvote your own complaint")

    posted = manager.post(
        f"{API}/public/complaints/{complaint_id}/comments", json={"body": "We are on it"}
    )
    assert posted.status_code == 201
    too_long = manager.post(
        f"{API}/public/complaints/{complaint_id}/comments", json={"body": "x" * 1001}
    )
    assert (too_long.status_code, too_long.json()["field"]) == (422, "body")

    detail = sign_in("student_a").get(f"{API}/public/complaints/{complaint_id}").json()
    assert detail["upvote_count"] == 1
    assert [c["body"] for c in detail["comments"]] == ["We are on it"]
    assert [s["new_status"] for s in detail["timeline"]] == ["SUBMITTED", "APPROVED"]

    reported = sign_in("student_a").post(
        f"{API}/public/complaints/{complaint_id}/reports",
        json={"comment_id": posted.json()["id"], "reason": "Not helpful"},
    )
    assert reported.status_code == 201

    assert manager.get(f"{API}/moderation/reports").status_code == 403
    reviewer = sign_in("reviewer_a")
    queue = reviewer.get(f"{API}/moderation/reports").json()
    assert [r["comment_body"] for r in queue] == ["We are on it"]
    resolved = reviewer.post(
        f"{API}/moderation/reports/{queue[0]['report_id']}",
        json={"action": "DISMISS", "note": "It is a fair update"},
    )
    assert resolved.status_code == 204
    assert reviewer.get(f"{API}/moderation/reports").json() == []


def test_reply_to_a_comment(sign_in, world):
    complaint_id = public_complaint(sign_in, world)
    other = public_complaint(sign_in, world, title="Another complaint")
    manager = sign_in("manager_a")
    top = manager.post(
        f"{API}/public/complaints/{complaint_id}/comments", json={"body": "Parts ordered"}
    ).json()["id"]

    student = sign_in("student_a")
    reply = student.post(
        f"{API}/public/complaints/{complaint_id}/comments",
        json={"body": "Thanks", "parent_comment_id": top},
    )
    assert reply.status_code == 201
    comments = student.get(f"{API}/public/complaints/{complaint_id}").json()["comments"]
    assert [(c["body"], c["parent_comment_id"]) for c in comments] == [
        ("Parts ordered", None),
        ("Thanks", top),
    ]

    # Not allowed: a reply to a comment of another complaint.
    wrong = student.post(
        f"{API}/public/complaints/{other}/comments",
        json={"body": "Wrong thread", "parent_comment_id": top},
    )
    assert wrong.status_code == 404


def test_hot_sort(sign_in, world):
    public_complaint(sign_in, world, title="Older complaint about lights")
    public_complaint(sign_in, world, title="Newer complaint about lights")
    feed = sign_in("reviewer_a").get(f"{API}/public/complaints", params={"sort": "hot"})
    assert feed.status_code == 200
    # Same upvotes: the newer complaint is hotter.
    assert [card["title"] for card in feed.json()["items"]] == [
        "Newer complaint about lights",
        "Older complaint about lights",
    ]
    bad = sign_in("reviewer_a").get(f"{API}/public/complaints", params={"sort": "random"})
    assert bad.status_code == 422
