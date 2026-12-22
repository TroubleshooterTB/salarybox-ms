-- Imported Odoo enquiries and quotes carry the salesperson's name only. This matches each Odoo name to a person
-- in the app (their SalaryBox profile), so imported enquiries land in the right person's pipeline.
-- Super Admin only; additive; re-runnable (only fills owners that are still empty unless p_overwrite).

create or replace view public.import_owner_names as
select n.name, n.leads, n.open_leads, n.quotes,
  (select p.id from public.profiles p where lower(btrim(p.full_name)) = lower(btrim(n.name)) limit 1) as suggested_id
from (
  select coalesce(l.legacy_owner_name, q.name) as name, coalesce(l.leads, 0) as leads, coalesce(l.open_leads, 0) as open_leads, coalesce(q.quotes, 0) as quotes
  from (select legacy_owner_name, count(*) as leads, count(*) filter (where public.os_lead_is_open(stage_code)) as open_leads
        from public.leads where legacy_owner_name is not null and owner_id is null group by 1) l
  full join (select legacy_salesperson_name as name, count(*) as quotes from public.quotes
             where legacy_salesperson_name is not null and salesperson_id is null group by 1) q on q.name = l.legacy_owner_name
) n
where public.is_super_admin(auth.uid());

create or replace function public.os_import_map_owners(p_map jsonb, p_overwrite boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r record; nl int := 0; nq int := 0; c int;
begin
  if not public.is_super_admin(auth.uid()) then raise exception 'Only the Super Admin can do this' using errcode = '42501'; end if;
  for r in select key as name, nullif(value #>> '{}', '')::uuid as pid from jsonb_each(p_map) loop
    continue when r.pid is null;
    if not exists (select 1 from public.profiles where id = r.pid) then raise exception 'Unknown person for %', r.name; end if;
    update public.leads set owner_id = r.pid
    where legacy_owner_name = r.name and (owner_id is null or p_overwrite);
    get diagnostics c = row_count; nl := nl + c;
    update public.quotes set salesperson_id = r.pid
    where legacy_salesperson_name = r.name and (salesperson_id is null or p_overwrite);
    get diagnostics c = row_count; nq := nq + c;
  end loop;
  return jsonb_build_object('leads', nl, 'quotes', nq);
end;
$$;
grant select on public.import_owner_names to authenticated;
grant execute on function public.os_import_map_owners(jsonb, boolean) to authenticated;
