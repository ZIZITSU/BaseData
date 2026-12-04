"""The scheduler: what happens because time passes (docker-compose service
`worker`, `python -m app.worker`).

Every minute it calls run_timers() in the database, which releases expired
review claims, closes complaints resolved more than 7 days ago (BR-09) and
runs the other timers. The rules are in the database; this loop only rings
the bell. It logs in as clearissue_app like the API; run_timers is a
SECURITY DEFINER procedure that acts as the SYSTEM actor.
"""

import logging
import time

from app.db import pool

logger = logging.getLogger("clearissue.worker")

INTERVAL_SECONDS = 60


def run_once() -> None:
    """One round of every scheduled job, each in its own transaction."""
    with pool.connection() as conn:
        conn.execute("CALL run_timers()")


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(levelname)s %(message)s")
    pool.open()
    logger.info("scheduler started, every %s s", INTERVAL_SECONDS)
    while True:
        try:
            run_once()
        except Exception:
            # Keep the scheduler alive; the next round tries again.
            logger.exception("scheduled jobs failed")
        time.sleep(INTERVAL_SECONDS)


if __name__ == "__main__":
    main()
