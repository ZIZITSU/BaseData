"""The public transparency feed and its moderation (S4-01; FR-PUB-01..08).
What is in the feed, who may upvote, comment or report, and what moderation
does are decided in 0031_public_feed; this module filters, sorts and pages
the feed and maps the requests to those routines."""

from datetime import datetime
from typing import Annotated, Literal

from fastapi import APIRouter, Query, status
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from app.db import Conn
from app.errors import api_error
from app.files import stored_path
from app.session import User

router = APIRouter(tags=["public"])

PAGE_SIZE = 20

FEED_SELECT = (
    "SELECT complaint_id, public_ref, title, description, location, display_status, category_id,"
    " category_name, department_name, is_anonymous, author_name, is_mine, upvote_count,"
    " has_upvoted, has_downvoted, downvote_count, is_trending, comment_count, image_id, created_at"
    " FROM v_public_feed"
)
FEED_FILTER = (
    FEED_SELECT + " WHERE (%(category)s::bigint IS NULL OR category_id = %(category)s)"
    " AND (%(status)s::text IS NULL OR display_status = %(status)s)"
    " AND (%(exact_title)s::text IS NULL OR lower(btrim(title)) = lower(%(exact_title)s))"
    " AND (%(title_match)s::text IS NULL OR strpos(lower(title), lower(%(title_match)s)) > 0)"
    " AND (%(search)s::text IS NULL OR title ILIKE %(search)s OR description ILIKE %(search)s"
    "      OR public_ref ILIKE %(search)s)"
)
# Fixed queries, so "newest" and "upvotes" each ORDER BY their index
# (docs/performance.md). "hot" is upvotes weighed down by age in hours (the
# usual "gravity" ranking): a fresh complaint with a few upvotes rises above
# an old one with many. It sorts the filtered feed and uses no index.
FEED_QUERIES = {
    "newest": FEED_FILTER + " ORDER BY created_at DESC LIMIT %(limit)s OFFSET %(offset)s",
    "upvotes": FEED_FILTER
    + " ORDER BY upvote_count DESC, created_at DESC LIMIT %(limit)s OFFSET %(offset)s",
    "hot": FEED_FILTER + " ORDER BY (upvote_count + 1)"
    " / power(extract(epoch FROM now() - created_at)::float8 / 3600 + 2, 1.5) DESC,"
    " created_at DESC LIMIT %(limit)s OFFSET %(offset)s",
}


class FeedCard(BaseModel):
    complaint_id: int
    public_ref: str
    title: str
    description: str
    location: str | None
    # PENDING, IN_PROGRESS or RESOLVED (UI-02).
    display_status: str
    category_id: int
    category_name: str
    department_name: str | None
    is_anonymous: bool
    # None when anonymous (FR-PUB-03).
    author_name: str | None
    is_mine: bool
    upvote_count: int
    has_upvoted: bool
    has_downvoted: bool
    downvote_count: int | None
    is_trending: bool
    comment_count: int
    image_id: int | None
    created_at: datetime


class FeedPage(BaseModel):
    items: list[FeedCard]
    has_more: bool


class TimelineStep(BaseModel):
    created_at: datetime
    new_status: str


class PublicComment(BaseModel):
    comment_id: int
    # The comment this one replies to, or None (0037).
    parent_comment_id: int | None
    body: str
    created_at: datetime
    author_name: str
    is_complainant: bool
    is_mine: bool
    # Only the Complaint Authority receives hidden comments (FR-PUB-06).
    is_hidden: bool
    hidden_reason: str | None


class FeedDetail(FeedCard):
    timeline: list[TimelineStep]
    comments: list[PublicComment]


class CommentIn(BaseModel):
    body: str = Field(max_length=2000)
    parent_comment_id: int | None = None


class VoteIn(BaseModel):
    direction: Literal[-1, 0, 1]


class ReportIn(BaseModel):
    comment_id: int | None = None
    reason: str = Field(max_length=1000)


class Created(BaseModel):
    id: int


class Report(BaseModel):
    report_id: int
    complaint_id: int
    public_ref: str
    title: str
    comment_id: int | None
    comment_body: str | None
    reason: str
    created_at: datetime
    # Other open reports on the same complaint or comment.
    report_count: int


class Resolution(BaseModel):
    action: Literal["HIDE", "PRIVATE", "DISMISS"]
    note: str | None = None


@router.get("/public/complaints")
def feed(
    _: User,
    conn: Conn,
    category_id: int | None = None,
    display_status: Annotated[
        Literal["PENDING", "IN_PROGRESS", "RESOLVED"] | None, Query(alias="status")
    ] = None,
    sort: Literal["hot", "newest", "upvotes"] = "newest",
    q: Annotated[str | None, Query(max_length=100)] = None,
    exact_title: Annotated[str | None, Query(max_length=100)] = None,
    title_match: Annotated[str | None, Query(max_length=100)] = None,
    page: Annotated[int, Query(ge=1, le=500)] = 1,
) -> FeedPage:
    """FR-PUB-07: filter by category and status, search; hot, newest or most upvoted."""
    search = "%" + q.strip() + "%" if q and q.strip() else None
    rows = conn.execute(
        FEED_FILTER + " ORDER BY (lower(btrim(title)) = lower(%(title_match)s)) DESC,"
        " created_at DESC, complaint_id DESC LIMIT %(limit)s OFFSET %(offset)s"
        if title_match and title_match.strip()
        else FEED_QUERIES[sort],
        {
            "category": category_id,
            "status": display_status,
            "search": search,
            "exact_title": exact_title.strip() if exact_title else None,
            "title_match": (title_match or "").strip() or None,
            "limit": PAGE_SIZE + 1,
            "offset": (page - 1) * PAGE_SIZE,
        },
    ).fetchall()
    return FeedPage(items=rows[:PAGE_SIZE], has_more=len(rows) > PAGE_SIZE)


def feed_card(conn: Conn, complaint_id: int) -> dict:
    card = conn.execute(FEED_SELECT + " WHERE complaint_id = %s", (complaint_id,)).fetchone()
    if card is None:
        raise api_error(404, "Complaint not found")
    return card


@router.get("/public/complaints/{complaint_id}")
def feed_detail(complaint_id: int, _: User, conn: Conn) -> FeedDetail:
    """FR-PUB-02: the card with its public timeline and public comments."""
    card = feed_card(conn, complaint_id)
    timeline = conn.execute("SELECT * FROM public_timeline(%s)", (complaint_id,)).fetchall()
    comments = conn.execute("SELECT * FROM public_comments(%s)", (complaint_id,)).fetchall()
    return FeedDetail(**card, timeline=timeline, comments=comments)


@router.get("/public/complaints/{complaint_id}/image")
def feed_image(complaint_id: int, _: User, conn: Conn) -> FileResponse:
    """The card's photo: the complaint's first image (FR-PUB-02)."""
    card = feed_card(conn, complaint_id)
    row = conn.execute(
        "SELECT storage_key, file_name, mime_type FROM attachment WHERE attachment_id = %s",
        (card["image_id"],),
    ).fetchone()
    if row is None:
        raise api_error(404, "This complaint has no photo")
    return FileResponse(
        stored_path(row["storage_key"]),
        media_type=row["mime_type"],
        filename=row["file_name"],
        content_disposition_type="inline",
        headers={"X-Content-Type-Options": "nosniff"},
    )


@router.post("/public/complaints/{complaint_id}/upvote", status_code=status.HTTP_204_NO_CONTENT)
def upvote(complaint_id: int, _: User, conn: Conn) -> None:
    """FR-PUB-04: "me too", once, not on your own complaint."""
    conn.execute("CALL upvote_complaint(%s)", (complaint_id,))


@router.put("/public/complaints/{complaint_id}/vote", status_code=status.HTTP_204_NO_CONTENT)
def set_vote(complaint_id: int, body: VoteIn, _: User, conn: Conn) -> None:
    conn.execute("CALL set_complaint_vote(%s, %s::integer)", (complaint_id, body.direction))


@router.post("/public/complaints/{complaint_id}/comments", status_code=status.HTTP_201_CREATED)
def comment(complaint_id: int, body: CommentIn, _: User, conn: Conn) -> Created:
    """FR-PUB-05: a public comment, or a reply to one (0037)."""
    row = conn.execute(
        "SELECT add_public_comment(%s, %s, %s) AS id",
        (complaint_id, body.body, body.parent_comment_id),
    ).fetchone()
    return Created(id=row["id"])


@router.post("/public/complaints/{complaint_id}/reports", status_code=status.HTTP_201_CREATED)
def report(complaint_id: int, body: ReportIn, _: User, conn: Conn) -> Created:
    """FR-PUB-05: report the complaint, or one of its comments, as abusive."""
    row = conn.execute(
        "SELECT report_abuse(%s, %s, %s) AS id", (complaint_id, body.comment_id, body.reason)
    ).fetchone()
    return Created(id=row["id"])


@router.get("/moderation/reports")
def open_reports(_: User, conn: Conn) -> list[Report]:
    """FR-PUB-06: the Complaint Authority's queue of open reports, oldest first."""
    conn.execute("SELECT require_role('AUTHORITY')")
    return conn.execute(
        "SELECT r.report_id, r.complaint_id, c.public_ref, c.title, r.comment_id,"
        " m.body AS comment_body, r.reason, r.created_at,"
        " (SELECT count(*) FROM abuse_report o WHERE o.status = 'OPEN'"
        "   AND o.complaint_id = r.complaint_id"
        "   AND o.comment_id IS NOT DISTINCT FROM r.comment_id) AS report_count"
        " FROM abuse_report r"
        " JOIN complaint c ON c.complaint_id = r.complaint_id"
        " LEFT JOIN comment m ON m.comment_id = r.comment_id"
        " WHERE r.status = 'OPEN' ORDER BY r.created_at"
    ).fetchall()


@router.post("/moderation/reports/{report_id}", status_code=status.HTTP_204_NO_CONTENT)
def resolve_report(report_id: int, body: Resolution, _: User, conn: Conn) -> None:
    """Hide the comment, make the complaint private, or dismiss; with a reason."""
    conn.execute("CALL resolve_abuse_report(%s, %s, %s)", (report_id, body.action, body.note))
