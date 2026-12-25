-- Sales targets for January, February and March 2027 (personal, per month, same as December): Pankul ₹35L, Neha ₹30L, Sakshi ₹25L, Sales Head ₹35L.
-- Finds each person by first name among active staff (the Sales Head by role). If a name matches nobody or more
-- than one person, nothing is saved and the message says which name to fix. Safe to run again: it replaces these
-- four people's targets for those months.
begin;
do $$
declare
  want jsonb := '[{"who":"Pankul","amount":3500000},{"who":"Neha","amount":3000000},{"who":"Sakshi","amount":2500000},{"who":"@sales_head","amount":3500000}]';
  m date; x jsonb; ids uuid[]; names text; n int := 0;
begin
  for x in select * from jsonb_array_elements(want) loop
    if x->>'who' = '@sales_head' then
      select array_agg(p.id), string_agg(p.full_name, ', ') into ids, names
      from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id join public.profiles p on p.id = ua.user_id
      where ua.is_active and rt.code = 'sales_head';
    else
      select array_agg(p.id), string_agg(p.full_name, ', ') into ids, names
      from public.profiles p join public.user_access ua on ua.user_id = p.id and ua.is_active
      where p.full_name ~* ('^\s*' || (x->>'who') || '\M');
    end if;
    if coalesce(array_length(ids, 1), 0) <> 1 then
      raise exception 'Target not saved: % matches % (%). Tell Claude the full name.',
        case when x->>'who' = '@sales_head' then 'Sales Head' else x->>'who' end, coalesce(array_length(ids, 1), 0), coalesce(names, 'nobody');
    end if;
    foreach m in array array['2027-01-01'::date, '2027-02-01', '2027-03-01'] loop
      delete from public.sales_targets where month = m and user_id = ids[1] and brand_id is null and segment_code is null;
      insert into public.sales_targets (month, user_id, amount) values (m, ids[1], (x->>'amount')::numeric);
    end loop;
    raise notice 'Jan-Mar 2027 target: % = ₹% a month', names, (x->>'amount')::numeric;
    n := n + 1;
  end loop;
end $$;
commit;
select p.full_name as person, to_char(t.month, 'Mon YYYY') as month, to_char(t.amount, 'FM99,99,99,999') as target
from public.sales_targets t join public.profiles p on p.id = t.user_id
where t.month between '2027-01-01' and '2027-03-01' and t.brand_id is null and t.segment_code is null order by t.month, t.amount desc;
