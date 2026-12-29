-- Exclude sensitive complaints from exact counts, including adjacent reports
-- that can be compared with the R1 subtotals. Keep only a broad count band
-- in the R1 category breakdown and withhold its open/closed split.


CREATE OR REPLACE FUNCTION report_by_status(p_from date, p_to date)
RETURNS TABLE (status complaint_status, complaints bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT b.status, count(*)
  FROM report_base(p_from, p_to) b
  WHERE NOT b.is_sensitive
  GROUP BY b.status
  ORDER BY b.status
$$;

CREATE OR REPLACE FUNCTION report_status_summary(p_from date, p_to date)
RETURNS TABLE (row_level int, department_name text, category_name text,
               open_count text, closed_count text, total text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT GROUPING(b.department_name, b.category_name),
         CASE WHEN GROUPING(b.department_name) = 1 THEN 'All departments'
              ELSE coalesce(b.department_name, 'Not routed yet') END,
         CASE WHEN GROUPING(b.category_name) = 1 THEN 'All categories' ELSE b.category_name END,
         CASE WHEN GROUPING(b.category_name) = 0 AND bool_or(b.is_sensitive) THEN 'Withheld'
              ELSE (count(*) FILTER (WHERE NOT b.is_sensitive AND b.is_open))::text END,
         CASE WHEN GROUPING(b.category_name) = 0 AND bool_or(b.is_sensitive) THEN 'Withheld'
              ELSE (count(*) FILTER (WHERE NOT b.is_sensitive AND NOT b.is_open))::text END,
         CASE WHEN GROUPING(b.category_name) = 0 AND bool_or(b.is_sensitive)
                THEN CASE WHEN count(*) < 5 THEN '<5' ELSE '5+' END
              ELSE (count(*) FILTER (WHERE NOT b.is_sensitive))::text END
  FROM report_base(p_from, p_to) b
  GROUP BY ROLLUP (b.department_name, b.category_name)
  ORDER BY GROUPING(b.department_name), b.department_name NULLS LAST,
           GROUPING(b.category_name), b.category_name
$$;

CREATE OR REPLACE FUNCTION report_backlog_ageing()
RETURNS TABLE (age_bucket text, level_0 bigint, level_1 bigint, level_2 bigint, total bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  WITH open_complaint AS (
    SELECT CASE WHEN now() - b.created_at < interval '1 day'  THEN 1
                WHEN now() - b.created_at < interval '3 days' THEN 2
                WHEN now() - b.created_at < interval '7 days' THEN 3
                ELSE 4 END AS bucket,
           b.escalation_level
    FROM report_base(NULL, NULL) b
    WHERE b.is_open AND NOT b.is_sensitive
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

CREATE OR REPLACE FUNCTION report_hotspots(p_from date, p_to date)
RETURNS TABLE (hotspot_rank bigint, location text, category_name text, complaints text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT r.hotspot_rank, r.location, r.category_name, r.n::text
  FROM (SELECT RANK() OVER (ORDER BY count(*) DESC) AS hotspot_rank,
               min(b.location) AS location, b.category_name, count(*) AS n
        FROM report_base(p_from, p_to) b
        WHERE NOT b.is_sensitive AND b.location IS NOT NULL
        GROUP BY lower(b.location), b.category_name) r
  WHERE r.hotspot_rank <= 10
  ORDER BY r.hotspot_rank, r.location, r.category_name
$$;

CREATE OR REPLACE FUNCTION report_monthly_volume(p_from date, p_to date)
RETURNS TABLE (month date, complaints bigint, previous_month bigint, change_pct numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  WITH per_month AS (
    SELECT date_trunc('month', b.created_at) AS month, count(*) AS n
    FROM report_base(p_from, p_to) b
    WHERE NOT b.is_sensitive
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

-- Only the aggregate entry points may access the report source.
REVOKE EXECUTE ON FUNCTION report_base(date, date) FROM clearissue_app;
REVOKE EXECUTE ON FUNCTION report_by_status(date, date), report_status_summary(date, date),
  report_backlog_ageing(), report_hotspots(date, date), report_monthly_volume(date, date) FROM PUBLIC;
