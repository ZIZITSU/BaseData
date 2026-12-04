-- Indexes for the queries the screens and audits run most (S3-05, TH-03;
-- FR-AUD-07, NFR performance). Each one is measured before and after with
-- db/perf/explain.sql on the bulk data (50,000 complaints, about 238,000
-- log entries); the plans are in docs/performance.md. Nothing is indexed
-- "just in case": every index here serves a query listed there.

-- Q1 FR-AUD-07: the history of one complaint, in log order.
CREATE INDEX ix_action_log_complaint ON action_log (complaint_id, log_id);
-- Q2 FR-AUD-07: everything one user did over a period.
CREATE INDEX ix_action_log_actor ON action_log (actor_id, created_at);

-- Q3 FR-RPT-01: a complainant's own complaints, newest first.
CREATE INDEX ix_complaint_complainant ON complaint (complainant_id, created_at DESC);
-- Q4 FR-RPT-03: the review queue, oldest first. Partial: only complaints
-- waiting for review are in it, a small share of the table.
CREATE INDEX ix_complaint_review_queue ON complaint (institution_id, created_at)
  WHERE status IN ('SUBMITTED', 'UNDER_REVIEW');
-- Q5, Q6 FR-PUB-07: the public feed, newest first and most upvoted. The
-- predicate is written exactly as the feed's WHERE clause, so the planner
-- can use the partial index.
CREATE INDEX ix_complaint_feed_newest ON complaint (institution_id, created_at DESC)
  WHERE visibility = 'PUBLIC' AND is_public_status(status);
CREATE INDEX ix_complaint_feed_top ON complaint (institution_id, upvote_count DESC, created_at DESC)
  WHERE visibility = 'PUBLIC' AND is_public_status(status);

-- Q7 FR-RPT-05 (a worker's open orders) needs no new index: the partial
-- unique index uq_work_order_one_active covers exactly the open orders and
-- the planner uses it (measured: an extra index on worker_id was not used).

-- Q8 FR-COM-01: one complaint's thread.
CREATE INDEX ix_comment_complaint ON comment (complaint_id, created_at);

-- Q9 FR-NOT-01: the bell. And the scheduler's email queue (only pending rows).
CREATE INDEX ix_notification_user ON notification (user_id, notification_id DESC);
CREATE INDEX ix_notification_email_due ON notification (email_next_at) WHERE email_status = 'PENDING';
