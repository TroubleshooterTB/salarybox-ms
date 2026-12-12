-- =========================================================================
-- RESTORE: leave balances over-deducted by repeated "Approve" taps
-- Run once in the Supabase SQL Editor. Review the numbers before running.
--
-- Over-deducted days found by audit on 2026-12-12 (year 2026):
--   MS0139  Rujuta Kulkarni     PL 5.5, CL 0.5
--   ADMIN003 Dattatray Bhosale  PL 1,   SL 1,  CL 1
--   ADMIN002 Tushar Bansode     SL 0.5
--   MS0147  Soham Kadekar       PL 0.5 (same half-day PL on 2026-05-03 submitted twice)
--   MS0101  Abhijeet Tikone     NOT changed (half CL + half PL on 2026-08-13 looks legitimate)
--
-- Safety: the backup table is created first. If it already exists, the whole
-- transaction fails, so this script cannot be applied twice by accident.
-- Undo:   UPDATE leave_quotas q SET pl_used = b.pl_used, sl_used = b.sl_used, cl_used = b.cl_used
--           FROM leave_quotas_backup_20261212 b WHERE b.id = q.id;
-- =========================================================================

-- PART 1: give back the over-deducted days
BEGIN;

CREATE TABLE public.leave_quotas_backup_20261212 AS SELECT * FROM public.leave_quotas;

UPDATE public.leave_quotas q SET pl_used = pl_used - 5.5, cl_used = cl_used - 0.5
  FROM public.profiles p WHERE p.id = q.user_id AND p.employee_id = 'MS0139' AND q.year = 2026;

UPDATE public.leave_quotas q SET pl_used = pl_used - 1, sl_used = sl_used - 1, cl_used = cl_used - 1
  FROM public.profiles p WHERE p.id = q.user_id AND p.employee_id = 'ADMIN003' AND q.year = 2026;

UPDATE public.leave_quotas q SET sl_used = sl_used - 0.5
  FROM public.profiles p WHERE p.id = q.user_id AND p.employee_id = 'ADMIN002' AND q.year = 2026;

UPDATE public.leave_quotas q SET pl_used = pl_used - 0.5
  FROM public.profiles p WHERE p.id = q.user_id AND p.employee_id = 'MS0147' AND q.year = 2026;

COMMIT;

-- PART 2: mark Soham's duplicate 2026-05-03 request as Rejected.
-- Kept separate: if May 2026 payroll is locked, this statement is refused by the
-- lockdown trigger, but Part 1 has already been applied. That is fine to leave.
UPDATE public.leave_requests SET status = 'Rejected'
WHERE id = (
  SELECT l.id FROM public.leave_requests l
  JOIN public.profiles p ON p.id = l.user_id
  WHERE p.employee_id = 'MS0147' AND l.start_date = '2026-05-03' AND l.status = 'Approved'
  ORDER BY l.created_at DESC LIMIT 1
);

-- PART 3: check. MS0139, ADMIN003, ADMIN002 should now show the expected values;
-- rerun the audit query to confirm every excess column is 0 (except MS0147 if Part 2 was refused).
SELECT p.employee_id, p.full_name, q.pl_used, q.sl_used, q.cl_used
FROM public.leave_quotas q JOIN public.profiles p ON p.id = q.user_id
WHERE q.year = 2026 AND p.employee_id IN ('MS0139','ADMIN003','ADMIN002','MS0147')
ORDER BY p.employee_id;
