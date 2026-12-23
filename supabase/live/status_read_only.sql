-- READ-ONLY. Shows which Minimal Stroke OS changes are on live, and whether each file of step 04 is complete.
select 'Recorded: ' || count(*) || ' changes, newest ' || max(version) as status
  from supabase_migrations.schema_migrations
union all select 'Step 04 file ' || v || ': ' ||
  case when exists (select 1 from supabase_migrations.schema_migrations where version = v) then 'done' else 'not done' end
  from unnest(array['20261228100000','20261228110000','20261228120000','20261229100000']) v
union all select 'Purchase tables present: ' || count(*) from pg_tables where schemaname = 'public'
  and tablename in ('vendor_profiles','purchase_orders','goods_receipts','stock_moves')
union all select 'Outside-work tables present: ' || count(*) from pg_tables where schemaname = 'public'
  and tablename in ('job_work_needs','job_work_challans','vendor_links')
union all select 'Scratch table left over: ' || count(*) from pg_tables where schemaname = 'public' and tablename = 'os_tmp_plain_phrases';
