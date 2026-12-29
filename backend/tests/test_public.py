"""The public feed through the API (S4-01). The rules are tested in
db/tests/0019; these check each endpoint end to end."""

from test_workflow import approve, file_complaint


def test_vote_counts_are_private_and_votes_can_switch(sign_in, world):
    complaint_id = file_complaint(sign_in, world, visibility="PUBLIC")
    approve(sign_in, complaint_id)
    card = f"/api/v1/public/complaints/{complaint_id}"
    vote = f"{card}/vote"
    owner = sign_in("student_a")
    member = sign_in("manager_a")
    admin = sign_in("admin_a")
    outsider = sign_in("student_b")

    assert owner.put(vote, json={"direction": -1}).status_code == 409
    assert outsider.put(vote, json={"direction": -1}).status_code == 404
    assert member.put(vote, json={"direction": 1}).status_code == 204
    assert member.get(card).json()["upvote_count"] == 1
    assert member.put(vote, json={"direction": -1}).status_code == 204
    assert member.put(vote, json={"direction": -1}).status_code == 204
    member_card = member.get(card).json()
    assert member_card["upvote_count"] == 0
    assert member_card["has_downvoted"] is True
    assert member_card["downvote_count"] is None
    assert member.get("/api/v1/public/complaints").json()["items"][0]["downvote_count"] is None
    assert owner.get(card).json()["downvote_count"] == 1
    assert admin.get(card).json()["downvote_count"] == 1
    assert member.put(vote, json={"direction": 0}).status_code == 204
    assert owner.get(card).json()["downvote_count"] == 0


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


def test_partial_titles_rank_exact_matches_and_keep_private_posts_hidden(sign_in, world):
    exact = public_complaint(sign_in, world, title="Leaking tap")
    partial = public_complaint(sign_in, world, title="Leaking tap in the hall")
    private = file_complaint(
        sign_in, world, title="Leaking tap in a private room", visibility="PRIVATE"
    )
    approve(sign_in, private)
    route = f"{API}/public/complaints"
    reviewer = sign_in("reviewer_a")
    found = reviewer.get(route, params={"title_match": " Leaking TAP "}).json()
    assert [item["complaint_id"] for item in found["items"]] == [exact, partial]
    literal = reviewer.get(route, params={"title_match": "leaking%tap"}).json()
    assert literal["items"] == []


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
