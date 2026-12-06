"""Reports for Management and the Institution Admin (S4-02; FR-RPT-08,
FR-RPT-10). The figures come from the report functions in 0032_reports,
which check the role, scope the complaints (the admin's institution, the
manager's department) and mask small counts of sensitive categories. The
API only passes the date range through."""

from datetime import date
from typing import Annotated

from fastapi import APIRouter, Query
from pydantic import BaseModel

from app.db import Conn
from app.session import User

router = APIRouter(prefix="/reports", tags=["reports"])


class StatusCount(BaseModel):
    status: str
    complaints: int


class SummaryRow(BaseModel):
    row_level: int  # 0 category, 1 department subtotal, 3 grand total
    department_name: str
    category_name: str
    open_count: str  # text: may be "<5" (FR-RPT-10)
    closed_count: str
    total: str


class AgeingRow(BaseModel):
    age_bucket: str
    level_0: int
    level_1: int
    level_2: int
    total: int


class Hotspot(BaseModel):
    hotspot_rank: int
    location: str
    category_name: str
    complaints: str


class MonthRow(BaseModel):
    month: date
    complaints: int
    previous_month: int | None
    change_pct: float | None


class Reports(BaseModel):
    by_status: list[StatusCount]
    summary: list[SummaryRow]
    ageing: list[AgeingRow]
    hotspots: list[Hotspot]
    monthly: list[MonthRow]


@router.get("")
def reports(
    _: User,
    conn: Conn,
    date_from: Annotated[date | None, Query(alias="from")] = None,
    date_to: Annotated[date | None, Query(alias="to")] = None,
) -> Reports:
    """R1 status summary, R3 backlog ageing (always today's backlog), the
    top 10 hotspots and the monthly volume, for complaints filed in the
    date range."""
    period = (date_from, date_to)
    return Reports(
        by_status=conn.execute("SELECT * FROM report_by_status(%s, %s)", period).fetchall(),
        summary=conn.execute("SELECT * FROM report_status_summary(%s, %s)", period).fetchall(),
        ageing=conn.execute("SELECT * FROM report_backlog_ageing()").fetchall(),
        hotspots=conn.execute("SELECT * FROM report_hotspots(%s, %s)", period).fetchall(),
        monthly=conn.execute("SELECT * FROM report_monthly_volume(%s, %s)", period).fetchall(),
    )
