-- Step 12: let the Cost Accountant set the Pepperfry multiplier (GM decision, 23 Dec 2026). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124100000') then raise exception 'Step already run: 20270124100000_pepperfry_multiplier.sql is on live. Stop and tell Claude.'; end if; end $guard$;

create or replace function public.os_can_set_multiplier(p_group text, p_brand uuid default null, p_category uuid default null)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and (public.os_is_top_exec()
    or (public.os_my_role_code() = 'cost_accountant' and coalesce(public.os_has_permission('costing', 'edit'), false)
        and nullif(btrim(p_group), '') = 'pepperfry' and p_brand is null and p_category is null));
$$;
revoke all on function public.os_can_set_multiplier(text, uuid, uuid) from public, anon;
grant execute on function public.os_can_set_multiplier(text, uuid, uuid) to authenticated, service_role;

create or replace function public.os_cost_multiplier_save(p_id uuid, p_brand uuid, p_category uuid, p_group text,
                                                         p_multiplier numeric, p_note text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare v_id uuid := p_id; v_ok boolean;
begin
  if not public.os_can_set_multiplier(p_group, p_brand, p_category) then
    raise exception 'Only the GM or MD change multipliers (the Cost Accountant may set the Pepperfry one)' using errcode = '42501';
  end if;
  if v_id is not null then
    v_ok := (select public.os_can_set_multiplier(m.price_group, m.brand_id, m.category_id) from public.cost_multipliers m where m.id = v_id);
    if v_ok is false then
      raise exception 'Only the GM or MD change multipliers (the Cost Accountant may set the Pepperfry one)' using errcode = '42501';
    end if;
  end if;
  if p_multiplier is null or p_multiplier < 1 then raise exception 'The multiplier must be at least 1'; end if;
  if v_id is null then
    v_id := gen_random_uuid();
    insert into public.cost_multipliers (id, brand_id, category_id, price_group, multiplier, note, updated_by)
    values (v_id, p_brand, p_category, nullif(btrim(p_group), ''), p_multiplier, nullif(btrim(p_note), ''), auth.uid());
  else
    update public.cost_multipliers set brand_id = p_brand, category_id = p_category, price_group = nullif(btrim(p_group), ''),
      multiplier = p_multiplier, note = nullif(btrim(p_note), ''), updated_by = auth.uid(), updated_at = now() where id = v_id;
  end if;
  perform public.os_cost_sheets_refresh(null);
  return v_id;
end;
$$;

create or replace function public.os_cost_multiplier_delete(p_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_ok boolean;
begin
  v_ok := (select public.os_can_set_multiplier(m.price_group, m.brand_id, m.category_id) from public.cost_multipliers m where m.id = p_id);
  if v_ok is null then return; end if;
  if not v_ok then
    raise exception 'Only the GM or MD change multipliers (the Cost Accountant may set the Pepperfry one)' using errcode = '42501';
  end if;
  delete from public.cost_multipliers where id = p_id;
  perform public.os_cost_sheets_refresh(null);
end;
$$;
insert into supabase_migrations.schema_migrations (version, name) values ('20270124100000', 'pepperfry_multiplier');
commit;
select 'Step 12 done: Nikhil can set the Pepperfry multiplier' as result;
