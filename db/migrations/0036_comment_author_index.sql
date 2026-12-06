-- Q11 NFR-SEC-06: trg_comment_rate_limit counts the author's comments of
-- the last 10 minutes before every new comment. Measured on the bulk data
-- (docs/performance.md): 4.9 ms through ix_comment_complaint, which reads
-- the whole index; with this index a few rows.
CREATE INDEX ix_comment_author ON comment (author_id, created_at);
