-- Minimal Stroke OS access for the sales team (GM, 25 Dec 2026).
--   Nandeep Popale → Sales Head (discount up to 40%)
--   Pankil Shah    → BDM (up to 30%), reports to Nandeep
--   Neha Dayma, Sakshi Kankariya → role from their SalaryBox job title (Store Manager 22%, Assistant Store Manager 15%,
--                    BDM 30%), otherwise Field Sales Executive (15%); both report to Nandeep
--   All four: Sales department, and the Sales area switched on for them.
-- Changes nothing in SalaryBox (attendance, payroll and logins stay as they are). Safe to run again.
-- If a name matches nobody or more than one person, nothing is saved and the message lists who it found.
begin;
do $$
declare
  want jsonb := '[{"who":"Nandeep","re":"nandeep","role":"sales_head"},{"who":"Pankil","re":"pank[iu]l","role":"bdm"},{"who":"Neha","re":"neha","role":null},{"who":"Sakshi","re":"sakshi","role":null}]';
  x jsonb; ids uuid[]; names text; v_title text; v_role text; v_head uuid; v_rt uuid;
begin
  for x in select * from jsonb_array_elements(want) loop
    select array_agg(p.id), string_agg(p.full_name || coalesce(' (' || p.employee_id || ')', ''), ', ') into ids, names
    from public.profiles p
    where coalesce(p.is_active, true) and p.date_of_leaving is null and p.full_name ~* ('^\s*' || (x->>'re') || '\M');
    if coalesce(array_length(ids, 1), 0) <> 1 then
      raise exception 'Nothing saved: % matches % people (%). Tell Claude which one.', x->>'who', coalesce(array_length(ids, 1), 0), coalesce(names, 'nobody');
    end if;
    select coalesce(job_title, '') into v_title from public.profiles where id = ids[1];
    v_role := coalesce(x->>'role', case
      when v_title ~* 'sales\s*head' then 'sales_head'
      when v_title ~* '(bdm|business\s*development)' then 'bdm'
      when v_title ~* '(asst|assistant)\.?\s*(store|showroom)\s*manager' then 'asst_store_manager'
      when v_title ~* '(store|showroom)\s*manager' then 'store_manager'
      else 'field_sales' end);
    select id into v_rt from public.role_templates where code = v_role;
    if x->>'role' = 'sales_head' then v_head := ids[1]; end if;
    insert into public.user_access (user_id, user_type, role_template_id, department_code, reports_to, is_active, notes)
    values (ids[1], 'staff', v_rt, 'sales', case when ids[1] = v_head then null else v_head end, true, 'Sales team access, 25 Dec 2026')
    on conflict (user_id) do update set role_template_id = excluded.role_template_id, department_code = 'sales',
      reports_to = excluded.reports_to, is_active = true, user_type = 'staff', updated_at = now();
    update public.os_feature_flags set enabled_user_ids = array(select distinct unnest(enabled_user_ids || ids[1])), updated_at = now()
    where key = 'module_sales';
    raise notice '% → % (job title: %)', names, (select name from public.role_templates where id = v_rt), nullif(v_title, '');
  end loop;
end $$;
commit;
select p.full_name as person, rt.name as role, h.full_name as reports_to,
  case when f.enabled or p.id = any (f.enabled_user_ids) then 'on' else 'off' end as sales_area
from public.user_access ua join public.profiles p on p.id = ua.user_id
left join public.role_templates rt on rt.id = ua.role_template_id
left join public.profiles h on h.id = ua.reports_to
cross join (select enabled, enabled_user_ids from public.os_feature_flags where key = 'module_sales') f
where ua.is_active and ua.department_code = 'sales' and rt.code in ('sales_head', 'bdm', 'store_manager', 'asst_store_manager', 'field_sales')
order by rt.name;
