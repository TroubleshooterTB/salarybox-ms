-- =========================================================================
-- RESTORE 2026 LEAVE BALANCES  (run STEP 1, review, then STEP 2)
--
-- Rules agreed:
--  * Opening balance 2026 = office sheet columns M/N/O
--    (DEC25_WITH_ADDITION_OF_JAN26.xlsx); leave taken Jan-Apr = columns AC/AD/AE.
--  * Leave from 1 May = leave approved in the app, where:
--      - the employee's weekly off (weekly_off_day, Sunday for everyone) is not leave
--      - a holiday for the employee's branch (or all branches) is not leave
--      - the second weekly off (weekly_off_day_2) is ignored: it is a recent policy change,
--        and no approved leave falls on one after it started (checked 2026-12-12)
--      - an exact duplicate request is counted once
--  * Employees in the sheet: total = opening, used = Jan-Apr + app leave.
--  * Employees with app leave but not in the sheet: total unchanged, used = app leave.
--  * Everyone else: untouched.
-- =========================================================================


-- =========================== STEP 1: PREVIEW (read-only) ==================
WITH sheet(emp, pl_open, sl_open, cl_open, pl_janapr, sl_janapr, cl_janapr) AS (VALUES
  ('MS0101',   11, 5, 5, 1,   3,   2.5),  -- ABHIJEET TIKONE
  ('MS0104',   21, 5, 5, 1.5, 1,   0),    -- AMRISH KENGRI
  ('ADMIN003', 22, 5, 5, 0,   1,   0.5),  -- DATTATRAY BHOSALE
  ('MS0111',   11, 5, 5, 1,   3,   4),    -- DEEPAK YADAV
  ('MS0124',   20, 5, 5, 8.5, 0,   0),    -- NIKHIL BAMBADE
  ('MS0125',   11, 5, 5, 0,   0.5, 0),    -- NIKHIL YENIGURE
  ('MS0126',   14, 5, 5, 1.5, 1,   2.5),  -- PANKIL SHAH
  ('MS0128',   12, 5, 5, 5,   0,   2),    -- RAHUL MARADE
  ('MS0134',   11, 5, 5, 5,   4,   5),    -- RAM SHINDE
  ('MS0139',   18, 5, 5, 2.5, 0,   0),    -- RUJUTA KULKARNI
  ('MS0140',   17, 5, 5, 3,   3.5, 1),    -- SAKSHI SUNIL KANKARIYA
  ('MS0143',   22, 5, 5, 0,   1,   2.5),  -- SHEKHAR MATALE
  ('MS0146',   22, 5, 5, 6,   0,   0.5),  -- SIDDHESHWAR KALE
  ('MS0147',   14, 5, 5, 3,   5,   3.5),  -- SOHAM KADEKAR
  ('MS0149',   22, 5, 5, 0,   2,   1),    -- SURAJ PARDESHI
  ('MS0150',   13, 5, 5, 8.5, 2,   2.5),  -- SWAPNIL TUPE
  ('ADMIN002', 15, 5, 5, 10,  0,   3.5),  -- TUSHAR BANSODE
  ('MS0153',   11, 5, 5, 0,   4,   4.5),  -- VASINEE PILLAY
  ('ADMIN004', 11, 5, 5, 9.5, 5,   5),    -- VIDYA GOVIND BHAGAT
  ('MS0155',   11, 5, 5, 11,  5,   5),    -- VIRAJ NAIKADE
  ('MS0156',   11, 5, 5, 0,   1,   5)     -- YOGESH BODADE
),
leaves AS (
  SELECT DISTINCT user_id, leave_type, start_date::date AS sd, end_date::date AS ed, is_half_day
  FROM public.leave_requests
  WHERE status = 'Approved' AND leave_type <> 'Unpaid'
    AND start_date >= '2026-05-01' AND start_date < '2027-01-01'
),
days AS (
  SELECT l.user_id,
    CASE WHEN l.leave_type IN ('Privileged Leave','PL','Statutory') THEN 'PL'
         WHEN l.leave_type IN ('Sick Leave','SL','Medical') THEN 'SL' ELSE 'CL' END AS t,
    CASE WHEN l.is_half_day THEN 0.5 ELSE 1 END AS raw,
    CASE WHEN EXTRACT(DOW FROM g)::int = COALESCE(p.weekly_off_day, 0) THEN 0
         WHEN EXISTS (SELECT 1 FROM public.holidays h
                      WHERE h.date::date = g::date
                        AND (h.branch IS NULL OR h.branch = 'All Branches' OR h.branch = p.branch
                             OR h.branch = ANY(COALESCE(p.multiple_branches, '{}')))) THEN 0
         WHEN l.is_half_day THEN 0.5 ELSE 1 END AS charged
  FROM leaves l
  JOIN public.profiles p ON p.id = l.user_id
  CROSS JOIN LATERAL generate_series(l.sd, l.ed, interval '1 day') g
),
app AS (
  SELECT user_id,
    SUM(charged) FILTER (WHERE t = 'PL') AS pl, SUM(charged) FILTER (WHERE t = 'SL') AS sl,
    SUM(charged) FILTER (WHERE t = 'CL') AS cl, SUM(raw - charged) AS off_days_not_counted
  FROM days GROUP BY user_id
),
target AS (
  SELECT q.id AS quota_id, p.employee_id, p.full_name,
    CASE WHEN s.emp IS NOT NULL THEN 'sheet' ELSE 'app only' END AS source,
    q.pl_total, q.pl_used, q.sl_total, q.sl_used, q.cl_total, q.cl_used,
    COALESCE(s.pl_open, q.pl_total) AS pl_total_new,
    COALESCE(s.sl_open, q.sl_total) AS sl_total_new,
    COALESCE(s.cl_open, q.cl_total) AS cl_total_new,
    COALESCE(s.pl_janapr, 0) + COALESCE(a.pl, 0) AS pl_used_new,
    COALESCE(s.sl_janapr, 0) + COALESCE(a.sl, 0) AS sl_used_new,
    COALESCE(s.cl_janapr, 0) + COALESCE(a.cl, 0) AS cl_used_new,
    COALESCE(a.off_days_not_counted, 0) AS off_days_not_counted
  FROM public.leave_quotas q
  JOIN public.profiles p ON p.id = q.user_id
  LEFT JOIN sheet s ON s.emp = p.employee_id
  LEFT JOIN app a ON a.user_id = p.id
  WHERE q.year = 2026 AND (s.emp IS NOT NULL OR a.user_id IS NOT NULL)
)
SELECT * FROM (
SELECT employee_id, full_name, source,
  pl_total - pl_used AS pl_bal_now, pl_total_new - pl_used_new AS pl_bal_new,
  sl_total - sl_used AS sl_bal_now, sl_total_new - sl_used_new AS sl_bal_new,
  cl_total - cl_used AS cl_bal_now, cl_total_new - cl_used_new AS cl_bal_new,
  (pl_total_new - pl_used_new) - (pl_total - pl_used)
  + (sl_total_new - sl_used_new) - (sl_total - sl_used)
  + (cl_total_new - cl_used_new) - (cl_total - cl_used) AS total_change,
  off_days_not_counted,
  pl_total_new, pl_used_new, sl_total_new, sl_used_new, cl_total_new, cl_used_new
FROM target
) r
ORDER BY (r.total_change = 0), r.employee_id;


-- =========================== STEP 2: RESTORE ==============================
-- Run only after STEP 1 looks right. Same logic as STEP 1.
-- Undo:
--   UPDATE public.leave_quotas q SET pl_total=b.pl_total, sl_total=b.sl_total, cl_total=b.cl_total,
--     pl_used=b.pl_used, sl_used=b.sl_used, cl_used=b.cl_used
--   FROM public.leave_quotas_backup_20261212_v3 b WHERE b.id = q.id;
BEGIN;

CREATE TABLE public.leave_quotas_backup_20261212_v3 AS SELECT * FROM public.leave_quotas;

WITH sheet(emp, pl_open, sl_open, cl_open, pl_janapr, sl_janapr, cl_janapr) AS (VALUES
  ('MS0101',   11, 5, 5, 1,   3,   2.5),
  ('MS0104',   21, 5, 5, 1.5, 1,   0),
  ('ADMIN003', 22, 5, 5, 0,   1,   0.5),
  ('MS0111',   11, 5, 5, 1,   3,   4),
  ('MS0124',   20, 5, 5, 8.5, 0,   0),
  ('MS0125',   11, 5, 5, 0,   0.5, 0),
  ('MS0126',   14, 5, 5, 1.5, 1,   2.5),
  ('MS0128',   12, 5, 5, 5,   0,   2),
  ('MS0134',   11, 5, 5, 5,   4,   5),
  ('MS0139',   18, 5, 5, 2.5, 0,   0),
  ('MS0140',   17, 5, 5, 3,   3.5, 1),
  ('MS0143',   22, 5, 5, 0,   1,   2.5),
  ('MS0146',   22, 5, 5, 6,   0,   0.5),
  ('MS0147',   14, 5, 5, 3,   5,   3.5),
  ('MS0149',   22, 5, 5, 0,   2,   1),
  ('MS0150',   13, 5, 5, 8.5, 2,   2.5),
  ('ADMIN002', 15, 5, 5, 10,  0,   3.5),
  ('MS0153',   11, 5, 5, 0,   4,   4.5),
  ('ADMIN004', 11, 5, 5, 9.5, 5,   5),
  ('MS0155',   11, 5, 5, 11,  5,   5),
  ('MS0156',   11, 5, 5, 0,   1,   5)
),
leaves AS (
  SELECT DISTINCT user_id, leave_type, start_date::date AS sd, end_date::date AS ed, is_half_day
  FROM public.leave_requests
  WHERE status = 'Approved' AND leave_type <> 'Unpaid'
    AND start_date >= '2026-05-01' AND start_date < '2027-01-01'
),
days AS (
  SELECT l.user_id,
    CASE WHEN l.leave_type IN ('Privileged Leave','PL','Statutory') THEN 'PL'
         WHEN l.leave_type IN ('Sick Leave','SL','Medical') THEN 'SL' ELSE 'CL' END AS t,
    CASE WHEN EXTRACT(DOW FROM g)::int = COALESCE(p.weekly_off_day, 0) THEN 0
         WHEN EXISTS (SELECT 1 FROM public.holidays h
                      WHERE h.date::date = g::date
                        AND (h.branch IS NULL OR h.branch = 'All Branches' OR h.branch = p.branch
                             OR h.branch = ANY(COALESCE(p.multiple_branches, '{}')))) THEN 0
         WHEN l.is_half_day THEN 0.5 ELSE 1 END AS charged
  FROM leaves l
  JOIN public.profiles p ON p.id = l.user_id
  CROSS JOIN LATERAL generate_series(l.sd, l.ed, interval '1 day') g
),
app AS (
  SELECT user_id,
    SUM(charged) FILTER (WHERE t = 'PL') AS pl, SUM(charged) FILTER (WHERE t = 'SL') AS sl,
    SUM(charged) FILTER (WHERE t = 'CL') AS cl
  FROM days GROUP BY user_id
),
target AS (
  SELECT q.id AS quota_id,
    COALESCE(s.pl_open, q.pl_total) AS pl_total_new,
    COALESCE(s.sl_open, q.sl_total) AS sl_total_new,
    COALESCE(s.cl_open, q.cl_total) AS cl_total_new,
    COALESCE(s.pl_janapr, 0) + COALESCE(a.pl, 0) AS pl_used_new,
    COALESCE(s.sl_janapr, 0) + COALESCE(a.sl, 0) AS sl_used_new,
    COALESCE(s.cl_janapr, 0) + COALESCE(a.cl, 0) AS cl_used_new
  FROM public.leave_quotas q
  JOIN public.profiles p ON p.id = q.user_id
  LEFT JOIN sheet s ON s.emp = p.employee_id
  LEFT JOIN app a ON a.user_id = p.id
  WHERE q.year = 2026 AND (s.emp IS NOT NULL OR a.user_id IS NOT NULL)
)
UPDATE public.leave_quotas q
SET pl_total = t.pl_total_new, sl_total = t.sl_total_new, cl_total = t.cl_total_new,
    pl_used  = t.pl_used_new,  sl_used  = t.sl_used_new,  cl_used  = t.cl_used_new
FROM target t
WHERE q.id = t.quota_id;

COMMIT;
