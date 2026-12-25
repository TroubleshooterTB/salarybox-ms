-- Sales targets for January, February and March 2027 (same as December): Pankul (Pankil) ₹35L, Neha ₹30L, Sakshi ₹25L, Sales Head ₹35L a month.
-- Finds each person by first name among current staff (left staff are skipped); the Sales Head by role, or else by
-- job title. If a name matches nobody or more than one person, nothing is saved and the message lists who it found.
-- Safe to run again: it replaces these four people's targets for those months.
begin;
do $$
declare
  want jsonb := '[{"who":"Pankul","re":"pank[iu]l","amount":3500000},{"who":"Neha","re":"neha","amount":3000000},{"who":"Sakshi","re":"sakshi","amount":2500000},{"who":"Sales Head","re":"@sales_head","amount":3500000}]';
  m date; x jsonb; ids uuid[]; names text;
begin
  for x in select * from jsonb_array_elements(want) loop
    if x->>'re' = '@sales_head' then
      select array_agg(p.id), string_agg(p.full_name || coalesce(' (' || p.employee_id || ')', ''), ', ') into ids, names
      from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id join public.profiles p on p.id = ua.user_id
      where ua.is_active and rt.code = 'sales_head';
      if ids is null then
        select array_agg(p.id), string_agg(p.full_name || coalesce(' (' || p.employee_id || ')', ''), ', ') into ids, names
        from public.profiles p
        where coalesce(p.is_active, true) and p.date_of_leaving is null and coalesce(p.job_title, '') ~* 'sales\s*head';
      end if;
    else
      select array_agg(p.id), string_agg(p.full_name || coalesce(' (' || p.employee_id || ')', ''), ', ') into ids, names
      from public.profiles p
      where coalesce(p.is_active, true) and p.date_of_leaving is null and p.full_name ~* ('^\s*' || (x->>'re') || '\M');
    end if;
    if coalesce(array_length(ids, 1), 0) <> 1 then
      raise exception 'Nothing saved: % matches % people (%). Tell Claude which one.',
        x->>'who', coalesce(array_length(ids, 1), 0), coalesce(names, 'nobody');
    end if;
    foreach m in array array['2027-01-01'::date, '2027-02-01', '2027-03-01'] loop
      delete from public.sales_targets where month = m and user_id = ids[1] and brand_id is null and segment_code is null;
      insert into public.sales_targets (month, user_id, amount) values (m, ids[1], (x->>'amount')::numeric);
    end loop;
    raise notice 'Jan-Mar 2027 target: % = ₹% a month', names, (x->>'amount')::numeric;
  end loop;
end $$;
commit;
select p.full_name as person, to_char(t.month, 'Mon YYYY') as month, to_char(t.amount, 'FM99,99,99,999') as target
from public.sales_targets t join public.profiles p on p.id = t.user_id
where t.month between '2027-01-01' and '2027-03-01' and t.brand_id is null and t.segment_code is null order by t.month, t.amount desc;
