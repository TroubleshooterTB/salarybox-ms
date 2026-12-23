-- STEP 11 · READ-ONLY RESULT CHECK. Changes nothing. Send me the result.
select 'OS changes recorded (expect 52)' as check_item,
       (select count(*) from supabase_migrations.schema_migrations where version > '20261220130000')::text as result
union all select 'Newest recorded', (select max(version) from supabase_migrations.schema_migrations)
union all select 'SalaryBox people unchanged', (select count(*) from public.profiles)::text
union all select 'OS alerts copy into SalaryBox bell (expect false)', (select value::text from public.os_settings where key = 'notify.salarybox_bell')
union all select 'OS feature switches on (expect 0)', (select count(*) from public.os_feature_flags where enabled)::text;
