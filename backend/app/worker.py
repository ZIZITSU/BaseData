"""The scheduler: what happens because time passes (docker-compose service
`worker`, `python -m app.worker`).

Every minute it calls run_timers() in the database, which releases expired
review claims, closes complaints resolved more than 7 days ago (BR-09),
escalates overdue complaints and checks the log chain. Every 5 seconds it
emails due notifications (FR-NOT-02: handed to the mail server within 60 s);
the database decides which are due and when a failed one is retried
(FR-NOT-05). It logs in as clearissue_app like the API; the routines it
calls are SECURITY DEFINER and act as the SYSTEM actor.
"""

import logging
import time

from app.config import get_settings
from app.db import pool
from app.email import send_email

logger = logging.getLogger("clearissue.worker")

INTERVAL_SECONDS = 60
EMAIL_INTERVAL_SECONDS = 5


def run_once() -> None:
    """One round of the timers, in one transaction."""
    with pool.connection() as conn:
        conn.execute("CALL run_timers()")


def send_notification_emails() -> int:
    """Email the due notifications; returns how many were taken. Taking them
    commits first (booking the retry), so a crash while sending only delays
    them; each result is then recorded on its own."""
    with pool.connection() as conn:
        due = conn.execute("SELECT * FROM take_notification_emails(50)").fetchall()
    base_url = get_settings().web_base_url
    for row in due:
        body = (
            f"Hello {row['full_name']},\n\n{row['message']}\n\n"
            f"Open it in ClearIssue: {base_url}{row['link']}\n"
        )
        sent = send_email(row["email"], f"ClearIssue: {row['message']}"[:150], body)
        with pool.connection() as conn:
            conn.execute("CALL email_result(%s, %s)", (row["notification_id"], sent))
    return len(due)


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(levelname)s %(message)s")
    pool.open()
    logger.info(
        "scheduler started: timers every %s s, emails every %s s",
        INTERVAL_SECONDS,
        EMAIL_INTERVAL_SECONDS,
    )
    last_timers = 0.0
    while True:
        # Keep the scheduler alive on errors; the next round tries again.
        if time.monotonic() - last_timers >= INTERVAL_SECONDS:
            last_timers = time.monotonic()
            try:
                run_once()
            except Exception:
                logger.exception("scheduled jobs failed")
        try:
            send_notification_emails()
        except Exception:
            logger.exception("sending notification emails failed")
        time.sleep(EMAIL_INTERVAL_SECONDS)


if __name__ == "__main__":
    main()
