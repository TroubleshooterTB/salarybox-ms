-- Neha Rupesh Dayma and Sakshi Sunil Kankariya → Store Manager (Showroom), discount up to 22% (GM, 25 Dec 2026).
-- Still report to Nandeep Popale. Changes nothing in SalaryBox. Safe to run again.
begin;
do $$
declare x text; ids uuid[]; names text; n int;
begin
  foreach x in array array['neha', 'sakshi'] loop
    select array_agg(ua.user_id), string_agg(p.full_name, ', ') into ids, names
    from public.user_access ua join public.profiles p on p.id = ua.user_id
    where ua.is_active and ua.department_code = 'sales' and p.full_name ~* ('^\s*' || x || '\M');
    if coalesce(array_length(ids, 1), 0) <> 1 then
      raise exception 'Nothing saved: % matches % people in the sales team (%). Tell Claude.', initcap(x), coalesce(array_length(ids, 1), 0), coalesce(names, 'nobody');
    end if;
    update public.user_access set role_template_id = (select id from public.role_templates where code = 'store_manager'), updated_at = now()
    where user_id = ids[1];
  end loop;
end $$;
commit;
select p.full_name as person, rt.name as role, h.full_name as reports_to
from public.user_access ua join public.profiles p on p.id = ua.user_id
left join public.role_templates rt on rt.id = ua.role_template_id left join public.profiles h on h.id = ua.reports_to
where ua.is_active and ua.department_code = 'sales' order by rt.name;
