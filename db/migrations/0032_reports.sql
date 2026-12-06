-- Reports R1 (status summary) and R3 (backlog ageing), the top 10 hotspots
-- and the monthly volume, and the profile counters (S4-02; FR-RPT-02,
-- FR-RPT-08, FR-RPT-10, report catalogue 3.12.1).
--
-- Every report reads report_base, which decides whose complaints count:
-- the Institution Admin's whole institution, or the Management user's own
-- department. The reports themselves are plain analytic queries on top of
-- it (ROLLUP, RANK, LAG), so each one can be read and tested on its own.


-- is_open_status: still being worked on. RESOLVED counts as done: it only
-- waits for the complainant or for the automatic close (BR-09).
CREATE FUNCTION is_open_status(p_status complaint_status) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
  SELECT p_status NOT IN ('RESOLVED', 'CLOSED', 'DISCARDED', 'WITHDRAWN')
$$;

-- report_count (FR-RPT-10): a count of a sensitive category below 5 is shown
-- as "<5", so that nobody can be recognised from a report. Zero says
-- nothing about anyone and is shown.
CREATE FUNCTION report_count(p_count bigint, p_sensitive boolean) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN p_sensitive AND p_count BETWEEN 1 AND 4 THEN '<5' ELSE p_count::text END
$$;


-- report_base: the complaints a report may count, filed in [p_from, p_to]
-- (either may be NULL for no limit). SECURITY DEFINER because the
-- Institution Admin has no working scope on complaints (0028): reports see
-- counts, never the complaints themselves.
CREATE FUNCTION report_base(p_from date, p_to date)
RETURNS TABLE (complaint_id bigint, status complaint_status, is_open boolean, category_name text,
               is_sensitive boolean, department_name text, location text, escalation_level smallint,
               created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  PERFORM require_role('MANAGEMENT', 'INSTITUTION_ADMIN');
  IF p_from > p_to THEN
    RAISE EXCEPTION 'The start date must not be after the end date' USING ERRCODE = '22023', COLUMN = 'from';
  END IF;

  RETURN QUERY
  SELECT c.complaint_id, c.status, is_open_status(c.status),
         CASE WHEN parent.name IS NULL THEN cat.name::text ELSE parent.name || ' › ' || cat.name END,
         cat.is_sensitive, d.name::text, nullif(btrim(c.location), '')::text, c.escalation_level, c.created_at
  FROM complaint c
  JOIN category cat ON cat.category_id = c.category_id
  LEFT JOIN category parent ON parent.category_id = cat.parent_id
  LEFT JOIN department d ON d.department_id = c.department_id
  WHERE c.institution_id = app_institution_id()
    AND (app_role() = 'INSTITUTION_ADMIN' OR c.department_id = app_department_id())
    AND (p_from IS NULL OR c.created_at >= p_from)
    AND (p_to IS NULL OR c.created_at < p_to + 1);
END;
$$;
REVOKE EXECUTE ON FUNCTION report_base(date, date) FROM PUBLIC;


-- R1, first part: how many complaints are in each status.
CREATE FUNCTION report_by_status(p_from date, p_to date)
RETURNS TABLE (status complaint_status, complaints bigint)
LANGUAGE sql STABLE AS $$
  SELECT b.status, count(*)
  FROM report_base(p_from, p_to) b
  GROUP BY b.status
  ORDER BY b.status
$$;

-- R1, second part: open and closed per department and category, with a
-- subtotal per department and a grand total (ROLLUP). row_level is
-- GROUPING(): 0 a category row, 1 a department subtotal, 3 the grand total.
-- Category rows of sensitive categories are masked (FR-RPT-10).
CREATE FUNCTION report_status_summary(p_from date, p_to date)
RETURNS TABLE (row_level int, department_name text, category_name text,
               open_count text, closed_count text, total text)
LANGUAGE sql STABLE AS $$
  SELECT GROUPING(b.department_name, b.category_name),
         CASE WHEN GROUPING(b.department_name) = 1 THEN 'All departments'
              ELSE coalesce(b.department_name, 'Not routed yet') END,
         CASE WHEN GROUPING(b.category_name) = 1 THEN 'All categories' ELSE b.category_name END,
         report_count(count(*) FILTER (WHERE b.is_open), GROUPING(b.category_name) = 0 AND bool_or(b.is_sensitive)),
         report_count(count(*) FILTER (WHERE NOT b.is_open), GROUPING(b.category_name) = 0 AND bool_or(b.is_sensitive)),
         report_count(count(*), GROUPING(b.category_name) = 0 AND bool_or(b.is_sensitive))
  FROM report_base(p_from, p_to) b
  GROUP BY ROLLUP (b.department_name, b.category_name)
  ORDER BY GROUPING(b.department_name), b.department_name NULLS LAST,
           GROUPING(b.category_name), b.category_name
$$;

-- R3: the open backlog today, by age and escalation level. Every age
-- bucket is listed, empty ones with zeros.
CREATE FUNCTION report_backlog_ageing()
RETURNS TABLE (age_bucket text, level_0 bigint, level_1 bigint, level_2 bigint, total bigint)
LANGUAGE sql STABLE AS $$
  WITH open_complaint AS (
    SELECT CASE WHEN now() - b.created_at < interval '1 day'  THEN 1
                WHEN now() - b.created_at < interval '3 days' THEN 2
                WHEN now() - b.created_at < interval '7 days' THEN 3
                ELSE 4 END AS bucket,
           b.escalation_level
    FROM report_base(NULL, NULL) b
    WHERE b.is_open
  )
  SELECT v.label,
         count(*) FILTER (WHERE o.escalation_level = 0),
         count(*) FILTER (WHERE o.escalation_level = 1),
         count(*) FILTER (WHERE o.escalation_level = 2),
         count(o.bucket)
  FROM (VALUES (1, '< 1 day'), (2, '1–3 days'), (3, '3–7 days'), (4, '> 7 days')) v(bucket, label)
  LEFT JOIN open_complaint o ON o.bucket = v.bucket
  GROUP BY v.bucket, v.label
  ORDER BY v.bucket
$$;

-- Top 10 hotspots (R5): the places and categories with the most
-- complaints, ranked with RANK() (ties share a rank, so a tie at 10 can
-- show more than ten rows). Locations are compared without case or
-- surrounding spaces.
CREATE FUNCTION report_hotspots(p_from date, p_to date)
RETURNS TABLE (hotspot_rank bigint, location text, category_name text, complaints text)
LANGUAGE sql STABLE AS $$
  SELECT r.hotspot_rank, r.location, r.category_name, report_count(r.n, r.is_sensitive)
  FROM (SELECT RANK() OVER (ORDER BY count(*) DESC) AS hotspot_rank,
               min(b.location) AS location, b.category_name, count(*) AS n, bool_or(b.is_sensitive) AS is_sensitive
        FROM report_base(p_from, p_to) b
        WHERE b.location IS NOT NULL
        GROUP BY lower(b.location), b.category_name) r
  WHERE r.hotspot_rank <= 10
  ORDER BY r.hotspot_rank, r.location, r.category_name
$$;

-- Monthly volume (R6): complaints filed per month and the change from the
-- month before (LAG). Months without complaints are listed with zero, so
-- the change is always against the calendar month before.
CREATE FUNCTION report_monthly_volume(p_from date, p_to date)
RETURNS TABLE (month date, complaints bigint, previous_month bigint, change_pct numeric)
LANGUAGE sql STABLE AS $$
  WITH per_month AS (
    SELECT date_trunc('month', b.created_at) AS month, count(*) AS n
    FROM report_base(p_from, p_to) b
    GROUP BY 1
  ), every_month AS (
    SELECT generate_series(min(month), max(month), interval '1 month') AS month FROM per_month
  ), filled AS (
    SELECT e.month, coalesce(p.n, 0) AS n FROM every_month e LEFT JOIN per_month p ON p.month = e.month
  )
  SELECT f.month::date, f.n, LAG(f.n) OVER w,
         round(100.0 * (f.n - LAG(f.n) OVER w) / nullif(LAG(f.n) OVER w, 0), 1)
  FROM filled f
  WINDOW w AS (ORDER BY f.month)
  ORDER BY f.month
$$;

GRANT EXECUTE ON FUNCTION is_open_status(complaint_status), report_count(bigint, boolean),
  report_base(date, date), report_by_status(date, date), report_status_summary(date, date),
  report_backlog_ageing(), report_hotspots(date, date), report_monthly_volume(date, date) TO clearissue_app;


-- my_complaint_counts (FR-RPT-02): the profile counters of the signed-in
-- complainant. Pending means still open; withdrawn and discarded
-- complaints count only in the total.
CREATE FUNCTION my_complaint_counts(OUT total bigint, OUT resolved bigint, OUT pending bigint)
LANGUAGE sql STABLE AS $$
  SELECT count(*),
         count(*) FILTER (WHERE status IN ('RESOLVED', 'CLOSED')),
         count(*) FILTER (WHERE is_open_status(status))
  FROM complaint
  WHERE complainant_id = app_user_id()
$$;
GRANT EXECUTE ON FUNCTION my_complaint_counts() TO clearissue_app;
