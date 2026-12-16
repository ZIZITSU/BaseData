# Performance evidence (S3-05, TH-03)

How the indexes in `db/migrations/0029_indexes.sql` and the row policy in
`0028_privacy.sql` were chosen, with before/after measurements. The course
marks indexes only with this evidence (CLAUDE.md), so every index here
serves a measured query.

## How to reproduce

```bash
npm run reset-db
```

```bash
npm run seed:bulk
```

```bash
npm run explain
```

`db/perf/bulk_seed.sql` adds to IUT 200 complainants, 20 workers, 50,000
complaints spread over 18 months, about 100,000 comments, 30,727 work orders
and 238,108 action_log entries (the hash chain is rebuilt and verifies).
`db/perf/explain.sql` runs the ten queries below with `EXPLAIN ANALYZE`.
"Before" is migration 0028 without 0029; "after" is with 0029. Times are on
a laptop (Docker, PostgreSQL 16); compare the plans more than the
milliseconds.

## Results

| Query | What | Before | After |
|---|---|---|---|
| Q1 FR-AUD-07 | the full history of one complaint | 20.717 ms | 0.061 ms |
| Q2 FR-AUD-07 | every action of one user over 12 months | 11.612 ms | 4.011 ms |
| Q3 FR-RPT-01 | a complainant's own complaints, newest first | 4.837 ms | 0.292 ms |
| Q4 FR-RPT-03 | the review queue, oldest first | 16.486 ms | 0.074 ms |
| Q5 FR-PUB-07 | the public feed, newest first | 8.939 ms | 0.027 ms |
| Q6 FR-PUB-07 | the public feed, most upvoted | 8.487 ms | 0.027 ms |
| Q7 FR-RPT-05 | a worker's open work orders by due time | 1.902 ms | 2.115 ms |
| Q8 FR-COM-01 | one complaint's thread | 6.263 ms | 0.047 ms |
| Q9 FR-NOT-01 | the bell (newest 30 of one user) | 0.303 ms | 0.019 ms |
| Q10 SRS 4.4 | open complaints the escalation job scans | 7.286 ms | 7.192 ms |
| Q11 NFR-SEC-06 | one author's comments of the last 10 minutes (before every comment) | 4.880 ms | 0.059 ms (`ix_comment_author`, 0036) |
| Q12 FR-RPT-08 | report R1 summary (ROLLUP) over all 50,000 complaints | 69.165 ms | no index (see below) |
| Q13 FR-PUB-07 | the public feed, "hot" (upvotes weighed down by age) | 12.431 ms | no index (see below) |

- Q1–Q2 are the audit queries of FR-AUD-07 ("within 3 s"): both now read a
  few index entries instead of scanning 238,000 log rows.
- Q4–Q6 use **partial** indexes: only complaints waiting for review, or only
  public feed rows, are indexed. The feed index predicate is written exactly
  like the feed's WHERE clause (`visibility = 'PUBLIC' AND
  is_public_status(status)`), which is what lets the planner use it.
- Q7 needed no new index: the existing partial unique index
  `uq_work_order_one_active` (one open order per complaint) already holds
  exactly the open orders. An index on `(worker_id, due_at)` was tried and
  the planner did not use it, so it was not kept.
- Q10 (the escalation job) reads about half of the table, all open
  complaints; a sequential scan is the right plan, so no index.
- Q11 (TH-03) runs inside `trg_comment_rate_limit` on every new comment.
  Without its own index the planner walked the whole `ix_comment_complaint`
  index filtering on the author; `ix_comment_author (author_id,
  created_at)` turns it into an index-only scan of a few entries.
- Q12 (S4-02) counts every complaint of the institution by design, so it
  reads them all; 69 ms on 50,000 complaints is well inside the report
  refresh target (FR-RPT-09), and no index can avoid reading the rows.
- Q13 (the "Hot" tab) ranks by `(upvote_count + 1) / (age in hours +
  2)^1.5`, which changes with the clock, so no index can hold its order:
  PostgreSQL reads the 16,814 public rows through `ix_complaint_feed_newest`
  and keeps the top 20 (top-N heapsort). Written first with `numeric`
  arithmetic (what `extract()` returns) it took 203.5 ms; casting the age
  to `float8` brought it to 12.4 ms. Through `v_public_feed`, as the API
  runs it, it is 45 ms (Top: 3 ms), so no index was added.

## Row-level security cost (0028)

The complaint policy and the staff views check the user's scope for every
row. Written naively (a function call per row), Management's dashboard over
17,336 Facilities complaints took about 1.2 s with the old tenant-only
policy plus `can_access_complaint` per row, and 2.0 s with a shared scope
function (PostgreSQL does not inline a SQL function whose body has
subqueries, so it ran per row). The final version writes the scope inline
and wraps each per-user value in `(SELECT ...)`, which PostgreSQL computes
once per query (an *InitPlan*):

| Query, as the signed-in user | Rows | Naive | Final |
|---|---|---|---|
| Management dashboard, `SELECT * FROM v_complaint_overview` | 17,336 | 1,232 ms | 544 ms |
| Review queue, overview filtered to SUBMITTED/UNDER_REVIEW (Authority) | 7,734 | 324 ms | 82 ms |
| `SELECT count(*) FROM complaint` (policy alone, Management) | 17,336 | 952 ms | under 10 ms |

The remaining dashboard time is the per-row display work (names through
`user_label`, `sla_used_pct`), all within the 3-second target.

## Plans

### Q1 FR-AUD-07: the full history of one complaint

Before:

```
 Gather Merge (actual time=19.348..20.692 rows=1 loops=1)
   Workers Planned: 2
   Workers Launched: 2
   ->  Sort (actual time=17.754..17.755 rows=0 loops=3)
         Sort Key: log_id
         Sort Method: quicksort  Memory: 25kB
         Worker 0:  Sort Method: quicksort  Memory: 25kB
         Worker 1:  Sort Method: quicksort  Memory: 25kB
         ->  Parallel Seq Scan on action_log (actual time=16.410..17.714 rows=0 loops=3)
               Filter: (complaint_id = 26240)
               Rows Removed by Filter: 80605
 Planning Time: 0.113 ms
 Execution Time: 20.717 ms
```

After:

```
 Index Scan using ix_action_log_complaint on action_log (actual time=0.047..0.049 rows=1 loops=1)
   Index Cond: (complaint_id = 26135)
 Planning Time: 0.148 ms
 Execution Time: 0.061 ms
```

### Q2 FR-AUD-07: every action of one user over 12 months

Before:

```
 Gather Merge (actual time=10.658..11.594 rows=159 loops=1)
   Workers Planned: 2
   Workers Launched: 2
   ->  Sort (actual time=9.313..9.320 rows=53 loops=3)
         Sort Key: created_at DESC
         Sort Method: quicksort  Memory: 40kB
         Worker 0:  Sort Method: quicksort  Memory: 32kB
         Worker 1:  Sort Method: quicksort  Memory: 37kB
         ->  Parallel Seq Scan on action_log (actual time=0.879..9.264 rows=53 loops=3)
               Filter: ((actor_id = 642) AND (created_at > (now() - '1 year'::interval)))
               Rows Removed by Filter: 80553
 Planning Time: 0.054 ms
 Execution Time: 11.612 ms
```

After:

```
 Sort (actual time=3.993..3.998 rows=159 loops=1)
   Sort Key: created_at DESC
   Sort Method: quicksort  Memory: 61kB
   ->  Bitmap Heap Scan on action_log (actual time=0.510..3.917 rows=159 loops=1)
         Recheck Cond: ((actor_id = 216) AND (created_at > (now() - '1 year'::interval)))
         Heap Blocks: exact=304
         ->  Bitmap Index Scan on ix_action_log_actor (actual time=0.065..0.065 rows=318 loops=1)
               Index Cond: ((actor_id = 216) AND (created_at > (now() - '1 year'::interval)))
 Planning Time: 0.038 ms
 Execution Time: 4.011 ms
```

### Q3 FR-RPT-01: a complainant's own complaints, newest first

Before:

```
 Sort (actual time=4.819..4.828 rows=250 loops=1)
   Sort Key: created_at DESC
   Sort Method: quicksort  Memory: 48kB
   ->  Seq Scan on complaint (actual time=0.008..4.787 rows=250 loops=1)
         Filter: (complainant_id = 642)
         Rows Removed by Filter: 49750
 Planning Time: 0.047 ms
 Execution Time: 4.837 ms
```

After:

```
 Sort (actual time=0.277..0.283 rows=250 loops=1)
   Sort Key: created_at DESC
   Sort Method: quicksort  Memory: 48kB
   ->  Bitmap Heap Scan on complaint (actual time=0.041..0.250 rows=250 loops=1)
         Recheck Cond: (complainant_id = 216)
         Heap Blocks: exact=267
         ->  Bitmap Index Scan on ix_complaint_complainant (actual time=0.025..0.025 rows=372 loops=1)
               Index Cond: (complainant_id = 216)
 Planning Time: 0.044 ms
 Execution Time: 0.292 ms
```

### Q4 FR-RPT-03: the review queue, oldest first

Before:

```
 Limit (actual time=16.454..16.468 rows=50 loops=1)
   ->  Sort (actual time=16.453..16.465 rows=50 loops=1)
         Sort Key: created_at
         Sort Method: top-N heapsort  Memory: 36kB
         ->  Seq Scan on complaint (actual time=0.004..15.656 rows=7734 loops=1)
               Filter: ((status = ANY ('{SUBMITTED,UNDER_REVIEW}'::complaint_status[])) AND (institution_id = 1))
               Rows Removed by Filter: 42266
 Planning Time: 0.071 ms
 Execution Time: 16.486 ms
```

After:

```
 Limit (actual time=0.005..0.061 rows=50 loops=1)
   ->  Index Scan using ix_complaint_review_queue on complaint (actual time=0.005..0.059 rows=50 loops=1)
         Index Cond: (institution_id = 1)
 Planning Time: 0.153 ms
 Execution Time: 0.074 ms
```

### Q5 FR-PUB-07: the public feed, newest first

Before:

```
 Limit (actual time=8.927..8.929 rows=20 loops=1)
   ->  Sort (actual time=8.926..8.927 rows=20 loops=1)
         Sort Key: created_at DESC
         Sort Method: top-N heapsort  Memory: 29kB
         ->  Seq Scan on complaint (actual time=0.008..7.752 rows=16814 loops=1)
               Filter: ((institution_id = 1) AND (visibility = 'PUBLIC'::complaint_visibility) AND (status = ANY ('{APPROVED,ASSIGNED,IN_PROGRESS,AWAITING_VERIFICATION,RESOLVED,CLOSED}'::complaint_status[])))
               Rows Removed by Filter: 33186
 Planning Time: 0.122 ms
 Execution Time: 8.939 ms
```

After:

```
 Limit (actual time=0.009..0.024 rows=20 loops=1)
   ->  Index Scan using ix_complaint_feed_newest on complaint (actual time=0.008..0.023 rows=20 loops=1)
         Index Cond: (institution_id = 1)
 Planning Time: 0.076 ms
 Execution Time: 0.027 ms
```

### Q6 FR-PUB-07: the public feed, most upvoted

Before:

```
 Limit (actual time=8.480..8.481 rows=20 loops=1)
   ->  Sort (actual time=8.479..8.480 rows=20 loops=1)
         Sort Key: upvote_count DESC, created_at DESC
         Sort Method: top-N heapsort  Memory: 29kB
         ->  Seq Scan on complaint (actual time=0.004..7.391 rows=16814 loops=1)
               Filter: ((institution_id = 1) AND (visibility = 'PUBLIC'::complaint_visibility) AND (status = ANY ('{APPROVED,ASSIGNED,IN_PROGRESS,AWAITING_VERIFICATION,RESOLVED,CLOSED}'::complaint_status[])))
               Rows Removed by Filter: 33186
 Planning Time: 0.102 ms
 Execution Time: 8.487 ms
```

After:

```
 Limit (actual time=0.005..0.023 rows=20 loops=1)
   ->  Index Scan using ix_complaint_feed_top on complaint (actual time=0.005..0.022 rows=20 loops=1)
         Index Cond: (institution_id = 1)
 Planning Time: 0.055 ms
 Execution Time: 0.027 ms
```

### Q7 FR-RPT-05: a worker's open work orders by due time

Before:

```
 Sort (actual time=1.881..1.892 rows=407 loops=1)
   Sort Key: due_at
   Sort Method: quicksort  Memory: 44kB
   ->  Index Scan using uq_work_order_one_active on work_order (actual time=0.064..1.838 rows=407 loops=1)
         Filter: (worker_id = 828)
         Rows Removed by Filter: 7273
 Planning Time: 0.100 ms
 Execution Time: 1.902 ms
```

After:

```
 Sort (actual time=2.096..2.106 rows=389 loops=1)
   Sort Key: due_at
   Sort Method: quicksort  Memory: 43kB
   ->  Index Scan using uq_work_order_one_active on work_order (actual time=0.005..2.059 rows=389 loops=1)
         Filter: (worker_id = 402)
         Rows Removed by Filter: 7291
 Planning Time: 0.081 ms
 Execution Time: 2.115 ms
```

### Q8 FR-COM-01: one complaint's thread

Before:

```
 Sort (actual time=6.254..6.255 rows=2 loops=1)
   Sort Key: created_at
   Sort Method: quicksort  Memory: 25kB
   ->  Seq Scan on comment (actual time=1.844..6.249 rows=2 loops=1)
         Filter: (complaint_id = 26240)
         Rows Removed by Filter: 99998
 Planning Time: 0.065 ms
 Execution Time: 6.263 ms
```

After:

```
 Index Scan using ix_comment_complaint on comment (actual time=0.033..0.041 rows=2 loops=1)
   Index Cond: (complaint_id = 26135)
 Planning Time: 0.238 ms
 Execution Time: 0.047 ms
```

### Q9 FR-NOT-01: the bell (newest 30 of one user)

Before:

```
 Limit (actual time=0.298..0.299 rows=30 loops=1)
   ->  Sort (actual time=0.297..0.298 rows=30 loops=1)
         Sort Key: notification_id DESC
         Sort Method: top-N heapsort  Memory: 33kB
         ->  Seq Scan on notification (actual time=0.004..0.169 rows=1600 loops=1)
               Filter: (user_id = 2)
 Planning Time: 0.056 ms
 Execution Time: 0.303 ms
```

After:

```
 Limit (actual time=0.012..0.016 rows=30 loops=1)
   ->  Index Scan using ix_notification_user on notification (actual time=0.012..0.015 rows=30 loops=1)
         Index Cond: (user_id = 2)
 Planning Time: 0.051 ms
 Execution Time: 0.019 ms
```

### Q10 SRS 4.4: open complaints the escalation job scans

Before:

```
 Seq Scan on complaint (actual time=0.003..6.885 rows=23168 loops=1)
   Filter: (status = ANY ('{SUBMITTED,UNDER_REVIEW,APPROVED,ASSIGNED,IN_PROGRESS,AWAITING_VERIFICATION}'::complaint_status[]))
   Rows Removed by Filter: 26832
 Planning Time: 0.014 ms
 Execution Time: 7.286 ms
```

After:

```
 Seq Scan on complaint (actual time=0.003..6.710 rows=23168 loops=1)
   Filter: (status = ANY ('{SUBMITTED,UNDER_REVIEW,APPROVED,ASSIGNED,IN_PROGRESS,AWAITING_VERIFICATION}'::complaint_status[]))
   Rows Removed by Filter: 26832
 Planning Time: 0.051 ms
 Execution Time: 7.192 ms
```

### Q11 NFR-SEC-06: one author's comments of the last 10 minutes

Before (no `ix_comment_author`):

```
 Aggregate (actual time=4.873..4.873 rows=1 loops=1)
   ->  Index Scan using ix_comment_complaint on comment (actual time=4.871..4.871 rows=0 loops=1)
         Index Cond: (created_at > (now() - '00:10:00'::interval))
         Filter: (author_id = 939)
         Rows Removed by Filter: 83
 Planning Time: 0.047 ms
 Execution Time: 4.880 ms
```

After (0036):

```
 Aggregate (actual time=0.049..0.050 rows=1 loops=1)
   ->  Index Only Scan using ix_comment_author on comment (actual time=0.048..0.048 rows=0 loops=1)
         Index Cond: ((author_id = 939) AND (created_at > (now() - '00:10:00'::interval)))
         Heap Fetches: 0
 Planning Time: 0.053 ms
 Execution Time: 0.059 ms
```

### Q12 FR-RPT-08: report R1 summary for the Institution Admin

```
 Subquery Scan on report_status_summary (actual time=68.791..68.795 rows=41 loops=1)
   ->  Sort (actual time=68.790..68.791 rows=41 loops=1)
         Sort Key: (GROUPING(b.department_name)), b.department_name, (GROUPING(b.category_name)), b.category_name
         Sort Method: quicksort  Memory: 29kB
         ->  MixedAggregate (actual time=68.690..68.700 rows=41 loops=1)
               Hash Key: b.department_name, b.category_name
               Hash Key: b.department_name
               Group Key: ()
               Batches: 1  Memory Usage: 64kB
               ->  Function Scan on report_base b (actual time=58.530..60.829 rows=50000 loops=1)
 Planning Time: 0.227 ms
 Execution Time: 69.165 ms
```
