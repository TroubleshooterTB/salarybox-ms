-- STEP 11 · READ-ONLY RESULT CHECK. Changes nothing. Send me the result.
-- (No label uses the word "in-to": the SQL Editor reads it as a new table and adds a line that fails.)
select 'Tables/views: ' || count(*) || ' · ' || left(md5(string_agg(x, ',' order by x)), 10) from (select c.relkind::text || ':' || c.relname x from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind in ('r','v','S')) a
union all select 'Functions: ' || count(*) || ' · ' || left(md5(string_agg(x, ',' order by x)), 10) from (select distinct p.proname x from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public') b
union all select 'Access rules: ' || count(*) || ' · ' || left(md5(string_agg(x, ',' order by x)), 10) from (select tablename || ':' || policyname x from pg_policies where schemaname = 'public' or (schemaname = 'storage' and policyname like 'OS %')) c
union all select 'Triggers: ' || count(*) || ' · ' || left(md5(string_agg(x, ',' order by x)), 10) from (select c.relname || ':' || t.tgname x from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname = 'public') d
union all select 'Tables with access rules on: ' || count(*) || ' · ' || left(md5(string_agg(c.relname, ',' order by c.relname)), 10) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r' and c.relrowsecurity
union all select 'Recorded changes (expect 56): ' || count(*) from supabase_migrations.schema_migrations
union all select 'Staff logins (expect 78): ' || count(*) from public.profiles
union all select 'OS alerts also on SalaryBox bell (expect false): ' || coalesce((select value::text from public.os_settings where key = 'notify.salarybox_bell'), 'missing')
union all select 'OS areas switched on (expect 0): ' || count(*) from public.os_feature_flags where enabled;
