-- Read-only check (changes nothing): does the SalaryBox "attendance correction" request match its table on live?
-- The employee form sends: date, requested_punch_in, requested_punch_out, status 'Pending'.
select
  (select string_agg(column_name, ', ' order by ordinal_position) from information_schema.columns
    where table_schema = 'public' and table_name = 'attendance_corrections') as columns_on_live,
  (select pg_get_constraintdef(oid) from pg_constraint where conname = 'attendance_corrections_status_check') as allowed_status,
  (select count(*) from public.attendance_corrections) as requests_saved,
  (select max(created_at)::date from public.attendance_corrections) as last_request_on;
