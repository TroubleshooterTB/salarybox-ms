-- Step 27: report builder. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270125130000') then raise exception 'Step already run: 20270125130000_report_builder.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Report builder (GM request, 24 Dec 2026; plan: "Report builder within permissions").
--
-- Managers pick a list (enquiries, quotes, orders, payments, invoices, purchase orders, stock, job cards, after-sales
-- tickets, installations, vendor bills), the columns, filters, grouping and a chart. The screen reads the same list
-- views the workspaces use, with the person's own sign-in, so it shows only what they may already see (masked phones,
-- hidden rates). This migration adds only what the screen cannot do alone:
--   * saved reports, private or shared with chosen roles, optionally sent as an alert daily / weekly / monthly;
--   * downloads: allowed only with the "export" permission on that list's module, and every download is logged.

create table if not exists public.saved_reports (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id),
  name text not null check (length(btrim(name)) between 1 and 120),
  dataset text not null,
  config jsonb not null default '{}',
  share_roles text[] not null default '{}',
  schedule text not null default 'none' check (schedule in ('none', 'daily', 'weekly', 'monthly')),
  last_sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.saved_reports enable row level security;
revoke all on public.saved_reports from anon, authenticated, public;

create table if not exists public.report_exports (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid(),
  dataset text not null,
  module_code text not null,
  report_id uuid references public.saved_reports(id) on delete set null,
  row_count int not null default 0,
  created_at timestamptz not null default now()
);
alter table public.report_exports enable row level security;
revoke all on public.report_exports from anon, authenticated, public;

-- The lists the builder may read and the module that decides who may download them.
create or replace function public.os_report_dataset_module(p_dataset text)
returns text language sql immutable as $$
  select case p_dataset
    when 'leads' then 'sales.leads' when 'quotes' then 'sales.quotes' when 'orders' then 'sales.orders'
    when 'payments' then 'sales.orders' when 'invoices' then 'accounts' when 'purchase_orders' then 'purchase'
    when 'stock' then 'inventory' when 'job_cards' then 'production' when 'service' then 'service'
    when 'installations' then 'installation' when 'vendor_bills' then 'accounts' end;
$$;

create or replace function public.os_report_user()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and (public.os_is_top_exec() or coalesce(public.os_am_super_admin(), false)
    or coalesce(public.os_has_permission('mis.reports', 'view'), false));
$$;

create or replace view public.saved_report_list as
select r.id, r.name, r.dataset, r.config, r.share_roles, r.schedule, r.last_sent_at, r.owner_id, p.full_name as owner_name,
       r.created_at, r.updated_at, (r.owner_id = auth.uid()) as is_mine
from public.saved_reports r
left join public.profiles p on p.id = r.owner_id
where auth.uid() is not null and (r.owner_id = auth.uid() or public.os_my_role_code() = any(r.share_roles)
  or public.os_is_top_exec() or coalesce(public.os_am_super_admin(), false));
revoke all on public.saved_report_list from anon, public;
grant select on public.saved_report_list to authenticated;

create or replace function public.os_report_save(p jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_roles text[];
begin
  if not public.os_report_user() then raise exception 'You cannot save reports' using errcode = '42501'; end if;
  if public.os_report_dataset_module(p->>'dataset') is null then raise exception 'Choose what the report is about'; end if;
  if nullif(btrim(p->>'name'), '') is null then raise exception 'Give the report a name'; end if;
  select coalesce(array_agg(distinct x), '{}') into v_roles
  from jsonb_array_elements_text(coalesce(p->'share_roles', '[]')) x where exists (select 1 from public.role_templates where code = x);
  if v_id is null then
    insert into public.saved_reports (name, dataset, config, share_roles, schedule)
    values (btrim(p->>'name'), p->>'dataset', coalesce(p->'config', '{}'), v_roles, coalesce(nullif(p->>'schedule', ''), 'none'))
    returning id into v_id;
  else
    update public.saved_reports set name = btrim(p->>'name'), dataset = p->>'dataset', config = coalesce(p->'config', '{}'),
      share_roles = v_roles, schedule = coalesce(nullif(p->>'schedule', ''), 'none'), updated_at = now()
    where id = v_id and (owner_id = auth.uid() or public.os_is_top_exec());
    if not found then raise exception 'Only the person who made this report can change it'; end if;
  end if;
  return v_id;
end;
$$;

create or replace function public.os_report_delete(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.saved_reports where id = p_id and (owner_id = auth.uid() or public.os_is_top_exec());
  if not found then raise exception 'Only the person who made this report can remove it'; end if;
end;
$$;

-- Asked before a download: refuses without the export permission, otherwise logs it.
create or replace function public.os_report_export(p_dataset text, p_rows int, p_report uuid default null)
returns void language plpgsql security definer set search_path = public as $$
declare m text := public.os_report_dataset_module(p_dataset);
begin
  if m is null then raise exception 'Unknown list'; end if;
  if not (coalesce(public.os_has_permission(m, 'export'), false) or coalesce(public.os_am_super_admin(), false)) then
    raise exception 'You do not have permission to download this list' using errcode = '42501';
  end if;
  insert into public.report_exports (dataset, module_code, report_id, row_count) values (p_dataset, m, p_report, greatest(coalesce(p_rows, 0), 0));
end;
$$;

create or replace function public.os_report_can_export(p_dataset text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.os_has_permission(public.os_report_dataset_module(p_dataset), 'export'), false)
      or coalesce(public.os_am_super_admin(), false);
$$;

create or replace view public.report_export_list as
select e.id, e.created_at, e.dataset, e.module_code, e.row_count, e.user_id, p.full_name as user_name, r.name as report_name
from public.report_exports e left join public.profiles p on p.id = e.user_id left join public.saved_reports r on r.id = e.report_id
where public.os_is_top_exec() or coalesce(public.os_am_super_admin(), false) or coalesce(public.os_has_permission('studio.audit', 'view'), false);
revoke all on public.report_export_list from anon, public;
grant select on public.report_export_list to authenticated;

-- Scheduled reports: an alert to the owner (and email once an email service is connected) with the link.
create or replace function public.os_report_sweep()
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0;
begin
  for r in select * from public.saved_reports
           where schedule <> 'none' and (last_sent_at is null or last_sent_at < case schedule
             when 'daily' then now() - interval '20 hours'
             when 'weekly' then now() - interval '6 days 20 hours'
             else now() - interval '27 days' end)
             and (schedule <> 'weekly' or extract(isodow from public.os_today()) = 1)
             and (schedule <> 'monthly' or extract(day from public.os_today()) = 1) loop
    perform public.os_notify('report.scheduled', 'Your report: ' || r.name, 'Open it to see the latest figures.',
      '/mis/builder?report=' || r.id, r.owner_id, 'saved_report', r.id);
    update public.saved_reports set last_sent_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end;
$$;

insert into public.notification_events (key, module_code, name, description, urgent, sort) values
  ('report.scheduled', 'mis.reports', 'Scheduled report', 'A saved report you asked to receive daily, weekly or monthly', false, 300)
on conflict (key) do nothing;
insert into public.notification_rules (event_key, audience_type, audience_value, channels)
select 'report.scheduled', 'owner', null, '{in_app,email}'::text[]
where not exists (select 1 from public.notification_rules where event_key = 'report.scheduled' and audience_type = 'owner');

revoke all on function public.os_report_dataset_module(text), public.os_report_user(), public.os_report_save(jsonb),
  public.os_report_delete(uuid), public.os_report_export(text, int, uuid), public.os_report_can_export(text) from public, anon;
grant execute on function public.os_report_dataset_module(text), public.os_report_user(), public.os_report_save(jsonb),
  public.os_report_delete(uuid), public.os_report_export(text, int, uuid), public.os_report_can_export(text) to authenticated;
revoke all on function public.os_report_sweep() from public, anon, authenticated;
grant execute on function public.os_report_sweep() to service_role;

insert into supabase_migrations.schema_migrations (version, name) values ('20270125130000', 'report_builder');
commit;
select 'Step 27 done: report builder is on' as result;
