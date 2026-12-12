-- =========================================================================
-- RESTORE 2026 LEAVE BALANCES FROM OFFICE RECORDS
-- Source: DEC25_WITH_ADDITION_OF_JAN26.xlsx
--   opening balance  = columns M, N, O (2026 PL / SL / CL)
--   used Jan-Apr     = columns AC, AD, AE ("JAN26 TO APR26")
--   used from May    = leave approved in the app (exact duplicate requests counted once)
-- For each employee below: total = opening, used = Jan-Apr + app leave from 1 May.
-- Employees not listed are not touched. Safe to re-run (sets absolute values),
-- but the backup step stops a second run; drop the backup table first if needed.
-- Undo:
--   UPDATE public.leave_quotas q SET pl_total=b.pl_total, sl_total=b.sl_total, cl_total=b.cl_total,
--     pl_used=b.pl_used, sl_used=b.sl_used, cl_used=b.cl_used
--   FROM public.leave_quotas_backup_20261212_v2 b WHERE b.id = q.id;
-- =========================================================================
BEGIN;

CREATE TABLE public.leave_quotas_backup_20261212_v2 AS SELECT * FROM public.leave_quotas;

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
app AS (
  SELECT user_id,
    SUM(CASE WHEN leave_type IN ('Privileged Leave','PL','Statutory') THEN d ELSE 0 END) AS pl_app,
    SUM(CASE WHEN leave_type IN ('Sick Leave','SL','Medical') THEN d ELSE 0 END) AS sl_app,
    SUM(CASE WHEN leave_type NOT IN ('Privileged Leave','PL','Statutory','Sick Leave','SL','Medical') THEN d ELSE 0 END) AS cl_app
  FROM (
    SELECT DISTINCT user_id, leave_type, start_date, end_date, is_half_day,
           CASE WHEN is_half_day THEN 0.5 ELSE (end_date::date - start_date::date + 1) END AS d
    FROM public.leave_requests
    WHERE status = 'Approved' AND leave_type <> 'Unpaid'
      AND start_date >= '2026-05-01' AND start_date < '2027-01-01'
  ) r
  GROUP BY user_id
)
UPDATE public.leave_quotas q
SET pl_total = s.pl_open,
    sl_total = s.sl_open,
    cl_total = s.cl_open,
    pl_used  = s.pl_janapr + COALESCE(a.pl_app, 0),
    sl_used  = s.sl_janapr + COALESCE(a.sl_app, 0),
    cl_used  = s.cl_janapr + COALESCE(a.cl_app, 0)
FROM sheet s
JOIN public.profiles p ON p.employee_id = s.emp
LEFT JOIN app a ON a.user_id = p.id
WHERE q.user_id = p.id AND q.year = 2026;

COMMIT;

-- Check: balances before vs after
SELECT p.employee_id, p.full_name,
  b.pl_total - b.pl_used AS pl_before, q.pl_total - q.pl_used AS pl_after,
  b.sl_total - b.sl_used AS sl_before, q.sl_total - q.sl_used AS sl_after,
  b.cl_total - b.cl_used AS cl_before, q.cl_total - q.cl_used AS cl_after
FROM public.leave_quotas q
JOIN public.leave_quotas_backup_20261212_v2 b ON b.id = q.id
JOIN public.profiles p ON p.id = q.user_id
WHERE q.year = 2026
  AND (b.pl_total - b.pl_used, b.sl_total - b.sl_used, b.cl_total - b.cl_used)
   IS DISTINCT FROM (q.pl_total - q.pl_used, q.sl_total - q.sl_used, q.cl_total - q.cl_used)
ORDER BY p.employee_id;
