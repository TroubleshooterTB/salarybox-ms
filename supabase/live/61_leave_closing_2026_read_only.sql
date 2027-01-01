-- READ-ONLY. Closing leave statement for 2026: each employee's leave balance by type as it stood on 31 Dec 2026.
-- The 1 January refill starts a fresh 2027 record; the 2026 record is never changed, so this reads it as it was.
-- Changes nothing. Run it, then Export → Download CSV and open the file in Excel.
select
  coalesce(p.employee_id, '')                                   as "Employee ID",
  p.full_name                                                   as "Name",
  coalesce(nullif(p.department, ''), '—')                       as "Department",
  coalesce(nullif(p.branch, ''), '—')                           as "Branch",
  initcap(coalesce(p.status, 'active'))                         as "Status",
  coalesce(q.pl_total, 15)                                      as "PL total",
  coalesce(q.pl_used, 0)                                        as "PL taken",
  coalesce(q.pl_total, 15) - coalesce(q.pl_used, 0)             as "PL balance",
  coalesce(q.sl_total, 12)                                      as "SL total",
  coalesce(q.sl_used, 0)                                        as "SL taken",
  coalesce(q.sl_total, 12) - coalesce(q.sl_used, 0)             as "SL balance",
  coalesce(q.cl_total, 10)                                      as "CL total",
  coalesce(q.cl_used, 0)                                        as "CL taken",
  coalesce(q.cl_total, 10) - coalesce(q.cl_used, 0)             as "CL balance",
  (coalesce(q.pl_total, 15) - coalesce(q.pl_used, 0))
  + (coalesce(q.sl_total, 12) - coalesce(q.sl_used, 0))
  + (coalesce(q.cl_total, 10) - coalesce(q.cl_used, 0))        as "Total balance",
  (select count(*) from public.leave_requests r
    where r.user_id = p.id and r.status = 'Pending' and r.start_date <= date '2026-12-31' and r.end_date >= date '2026-01-01')
                                                                as "2026 requests still pending",
  case when q.id is null then 'No 2026 leave record: standard quota, nothing taken' else '' end as "Note"
from public.profiles p
left join public.leave_quotas q on q.user_id = p.id and q.year = 2026
where p.id not in (select ua.user_id from public.user_access ua where ua.user_type is not null and ua.user_type <> 'staff')
order by (coalesce(p.status, 'active') = 'active') desc, p.department nulls last, p.full_name;
