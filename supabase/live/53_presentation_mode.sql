-- Step 53: presentation mode for the team videos. Run once in the SQL Editor. Nothing changes until it is started.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270216100000') then raise exception 'Step already run: 20270216100000_presentation_mode.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Presentation mode (GM, 26 Dec 2026): record the team presentation on the live OS with real products and orders,
-- then remove every trace of the demo.
--
-- Nothing changes until the GM starts it in the SQL Editor:  select public.os_demo_start('<presenter profile id>');
-- While it is on, and only for actions by the presenter's own sign-in:
--   * every row the demo adds, changes or deletes in a Minimal Stroke OS table is logged (SalaryBox tables are never
--     touched: no trigger is put on them);
--   * no alerts are created, so nobody is pinged by a demo enquiry or quote;
--   * document numbers come from a separate DEMO series (DEMO/QT/26-27/0001…), so real quote, order, GST invoice and
--     receipt numbers keep running with no gap.
-- Afterwards:  select public.os_demo_finish();  removes everything the demo added (and anything that points only at
-- it), puts back every row it changed, takes the logging off every table and switches the mode off. It reports what it
-- did and anything it could not put back because a real person changed that row in between.
-- os_demo_status() shows what has been logged so far. Logging triggers exist only between start and finish.

insert into public.os_settings (key, value, description)
values ('demo.session', '{"active": false}', 'Presentation mode: who is presenting and since when (set by os_demo_start / os_demo_finish)')
on conflict (key) do nothing;

create table if not exists public.os_demo_log (
  seq bigserial primary key,
  tbl text not null,
  op text not null check (op in ('I', 'U', 'D')),
  pk jsonb not null,
  old_row jsonb,
  new_row jsonb,
  at timestamptz not null default clock_timestamp()
);
create table if not exists public.os_demo_counters (
  series_code text not null, brand_code text not null default '', period text not null,
  last_value bigint not null default 0,
  primary key (series_code, brand_code, period)
);
create table if not exists public.os_demo_tables (tbl text primary key, pk_cols text[] not null);
alter table public.os_demo_log enable row level security;
alter table public.os_demo_counters enable row level security;
alter table public.os_demo_tables enable row level security;
revoke all on public.os_demo_log, public.os_demo_counters, public.os_demo_tables from anon, authenticated;

-- SalaryBox's own tables: never logged, never changed by presentation mode
create or replace function public.os_demo_salarybox_tables()
returns text[] language sql immutable as $$
  select array['attendance', 'attendance_corrections', 'audit_logs', 'branches', 'company_settings', 'date_notes', 'employee_notes',
    'engine_state', 'field_expenses', 'field_visit_logs', 'field_visits', 'franchise_leads', 'holiday_requests', 'holidays',
    'leave_balances', 'leave_quotas', 'leave_quotas_backup_', 'leave_requests', 'leaves', 'loan_schedules', 'loans',
    'manual_punch_requests', 'manufacturing_orders', 'notifications', 'odoo_settings', 'password_reset_requests',
    'payroll_adjustments', 'payroll_lockdown', 'payroll_runs', 'profile_update_requests', 'profiles', 'punch_override_requests',
    'qc_logs', 'reimbursements', 'user_odoo_settings']::text[];
$$;

-- Is this request from the presenter while presentation mode is on?
create or replace function public.os_demo_on()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select (value->>'active')::boolean and auth.uid() is not null and (value->>'user')::uuid = auth.uid()
                   from public.os_settings where key = 'demo.session'), false);
$$;

create or replace function public.os_demo_capture()
returns trigger language plpgsql security definer set search_path = public as $$
declare r jsonb; k text; v_pk jsonb := '{}';
begin
  if not public.os_demo_on() then return null; end if;
  r := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  foreach k in array tg_argv loop v_pk := v_pk || jsonb_build_object(k, r->k); end loop;
  if tg_nargs = 0 then v_pk := r; end if;
  insert into public.os_demo_log (tbl, op, pk, old_row, new_row)
  values (tg_table_name, left(tg_op, 1), v_pk,
          case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end,
          case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end);
  return null;
end;
$$;

-- No alerts from the presenter's demo actions
create or replace function public.os_demo_mute()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.os_demo_on() then return null; end if;
  return new;
end;
$$;

-- Document numbers: the DEMO series while the presenter is presenting, the real series for everyone else
create or replace function public.next_document_number(p_series text, p_brand_code text default null, p_on date default current_date)
returns text language plpgsql security definer set search_path = public as $$
declare
  s public.number_series;
  v_brand text := '';
  v_period text;
  v_seq bigint;
  v_demo boolean := public.os_demo_on();
begin
  select * into s from public.number_series where code = p_series and is_active;
  if not found then
    raise exception 'Unknown or inactive number series: %', p_series;
  end if;
  if s.per_brand then
    if p_brand_code is null or not exists (select 1 from public.brands b where b.code = p_brand_code) then
      raise exception 'Series % needs a valid brand code', p_series;
    end if;
    v_brand := p_brand_code;
  end if;
  v_period := case when s.reset_every = 'fy' then public.financial_year_label(p_on) else 'all' end;

  if v_demo then
    insert into public.os_demo_counters as c (series_code, brand_code, period, last_value)
    values (s.code, v_brand, v_period, 1)
    on conflict (series_code, brand_code, period) do update set last_value = c.last_value + 1
    returning c.last_value into v_seq;
  else
    insert into public.number_series_counters as c (series_code, brand_code, period, last_value)
    values (s.code, v_brand, v_period, 1)
    on conflict (series_code, brand_code, period)
    do update set last_value = c.last_value + 1, updated_at = now()
    returning c.last_value into v_seq;
  end if;

  return case when v_demo then 'DEMO/' else '' end || replace(replace(replace(replace(s.format,
    '{BRAND}', v_brand),
    '{FY}', public.financial_year_label(p_on)),
    '{YYYY}', to_char(p_on, 'YYYY')),
    '{SEQ}', lpad(v_seq::text, s.padding, '0'));
end;
$$;

-- The tables presentation mode watches: every table of the public schema except SalaryBox's and its own
create or replace function public.os_demo_watch_list()
returns table (tbl text, pk_cols text[]) language sql stable security definer set search_path = public, pg_catalog as $$
  select c.relname::text,
         coalesce((select array_agg(a.attname::text order by array_position(i.indkey::int2[], a.attnum))
                   from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any (i.indkey)
                   where i.indrelid = c.oid and i.indisprimary), '{}')
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relispartition
    and c.relname <> all (public.os_demo_salarybox_tables())
    and c.relname not in ('os_demo_log', 'os_demo_counters', 'os_demo_tables', 'os_settings');
$$;

create or replace function public.os_demo_start(p_presenter uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t record; n int := 0;
begin
  if auth.uid() is not null then raise exception 'Start presentation mode from the SQL Editor'; end if;
  if not exists (select 1 from public.user_access where user_id = p_presenter and is_active) then raise exception 'That person has no OS login'; end if;
  if coalesce((select (value->>'active')::boolean from public.os_settings where key = 'demo.session'), false) then
    raise exception 'Presentation mode is already on. Run os_demo_finish() first.';
  end if;
  if exists (select 1 from public.os_demo_log) then raise exception 'An earlier demo was not cleaned up. Run os_demo_finish() first.'; end if;
  delete from public.os_demo_tables;
  perform set_config('client_min_messages', 'warning', true);
  for t in select * from public.os_demo_watch_list() loop
    execute format('drop trigger if exists os_demo_capture on public.%I', t.tbl);
    execute format('create trigger os_demo_capture after insert or update or delete on public.%I for each row execute function public.os_demo_capture(%s)',
                   t.tbl, (select string_agg(quote_literal(c), ', ') from unnest(t.pk_cols) c));
    insert into public.os_demo_tables values (t.tbl, t.pk_cols);
    n := n + 1;
  end loop;
  drop trigger if exists os_demo_mute on public.notification_outbox;
  create trigger os_demo_mute before insert on public.notification_outbox for each row execute function public.os_demo_mute();
  delete from public.os_demo_counters;
  update public.os_settings set value = jsonb_build_object('active', true, 'user', p_presenter, 'started_at', now()), updated_at = now()
  where key = 'demo.session';
  return jsonb_build_object('presentation_mode', 'on', 'presenter', (select full_name from public.profiles where id = p_presenter), 'tables_watched', n);
end;
$$;

create or replace function public.os_demo_status()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('session', (select value from public.os_settings where key = 'demo.session'),
    'logged', (select count(*) from public.os_demo_log),
    'by_table', coalesce((select jsonb_object_agg(tbl, n) from (select tbl, count(*) n from public.os_demo_log group by tbl order by 2 desc limit 40) s), '{}'));
$$;

-- Condition matching one row by its key (or by every column when the table has no key)
create or replace function public.os_demo_where(p_tbl text, p_pk jsonb)
returns text language plpgsql stable security definer set search_path = public, pg_catalog as $$
declare k text; out text := ''; v_type text;
begin
  for k in select jsonb_object_keys(p_pk) loop
    select format_type(a.atttypid, a.atttypmod) into v_type from pg_attribute a
    where a.attrelid = format('public.%I', p_tbl)::regclass and a.attname = k and not a.attisdropped;
    if v_type is null then continue; end if;
    out := out || case when out = '' then '' else ' and ' end ||
      case when p_pk->k = 'null'::jsonb then format('%I is null', k)
           when v_type in ('json', 'jsonb') or v_type like '%[]' then format('to_jsonb(%I) = %L::jsonb', k, p_pk->k)
           else format('%I = %L::%s', k, p_pk->>k, v_type) end;
  end loop;
  return coalesce(nullif(out, ''), 'false');
end;
$$;

-- Delete the rows of a table matching a condition, first removing rows elsewhere that point at them and would block it
create or replace function public.os_demo_delete(p_tbl text, p_where text, p_depth int default 0)
returns int language plpgsql security definer set search_path = public, pg_catalog as $$
declare fk record; n int; v_any boolean;
begin
  if p_depth > 8 then raise exception 'Too many linked records under %', p_tbl; end if;
  if p_tbl = any (public.os_demo_salarybox_tables()) then
    execute format('select exists (select 1 from public.%I where %s)', p_tbl, p_where) into v_any;
    if v_any then raise exception 'A SalaryBox record in % points at a demo record', p_tbl; end if;
    return 0;
  end if;
  for fk in
    select cl.relname::text as child,
           (select string_agg(quote_ident(a.attname), ', ' order by k.ord) from unnest(c.conkey) with ordinality k(att, ord)
              join pg_attribute a on a.attrelid = c.conrelid and a.attnum = k.att) as child_cols,
           (select string_agg(quote_ident(a.attname), ', ' order by k.ord) from unnest(c.confkey) with ordinality k(att, ord)
              join pg_attribute a on a.attrelid = c.confrelid and a.attnum = k.att) as parent_cols
    from pg_constraint c join pg_class cl on cl.oid = c.conrelid join pg_namespace ns on ns.oid = cl.relnamespace
    where c.contype = 'f' and c.confrelid = format('public.%I', p_tbl)::regclass and c.confdeltype in ('a', 'r') and ns.nspname = 'public'
  loop
    if fk.child = p_tbl then continue; end if;
    perform public.os_demo_delete(fk.child, format('(%s) in (select %s from public.%I where %s)', fk.child_cols, fk.parent_cols, p_tbl, p_where), p_depth + 1);
  end loop;
  execute format('delete from public.%I where %s', p_tbl, p_where);
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.os_demo_finish()
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare l record; t record; v_where text; v_cur jsonb; v_cols text; n_del int := 0; n_res int := 0; n_back int := 0;
        v_skipped jsonb := '[]'; v_pass int; v_left int;
begin
  if auth.uid() is not null then raise exception 'Finish presentation mode from the SQL Editor'; end if;
  -- stop logging first
  update public.os_settings set value = (value || '{"active": false}'::jsonb) || jsonb_build_object('finished_at', now()), updated_at = now()
  where key = 'demo.session';
  for t in select * from public.os_demo_tables loop
    execute format('drop trigger if exists os_demo_capture on public.%I', t.tbl);
  end loop;
  drop trigger if exists os_demo_mute on public.notification_outbox;
  -- business triggers stay quiet while the demo is taken back (only those that are on now; the same ones are turned back on)
  create temp table _demo_trg on commit drop as
  select c.relname::text as tbl, tg.tgname::text as trg
  from pg_trigger tg join pg_class c on c.oid = tg.tgrelid join public.os_demo_tables d on d.tbl = c.relname
  join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
  where not tg.tgisinternal and tg.tgenabled <> 'D';
  for t in select * from _demo_trg loop
    execute format('alter table public.%I disable trigger %I', t.tbl, t.trg);
  end loop;

  -- 1. put back rows the demo changed or deleted, newest first, only where nobody else changed them since
  for l in select * from public.os_demo_log d where d.op in ('U', 'D')
           and not exists (select 1 from public.os_demo_log i where i.op = 'I' and i.tbl = d.tbl and i.pk = d.pk)
           order by d.seq desc loop
    v_where := public.os_demo_where(l.tbl, l.pk);
    execute format('select to_jsonb(x) from public.%I x where %s', l.tbl, v_where) into v_cur;
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum) into v_cols
    from pg_attribute a where a.attrelid = format('public.%I', l.tbl)::regclass and a.attnum > 0 and not a.attisdropped and a.attgenerated = '';
    if l.op = 'U' then
      if v_cur is null or v_cur <> l.new_row then
        v_skipped := v_skipped || jsonb_build_object('table', l.tbl, 'key', l.pk, 'why', case when v_cur is null then 'row is gone' else 'changed by someone else after the demo' end);
        continue;
      end if;
      execute format('update public.%I x set (%s) = (select %s from jsonb_populate_record(null::public.%I, $1)) where %s', l.tbl, v_cols, v_cols, l.tbl, v_where) using l.old_row;
      n_res := n_res + 1;
    else
      if v_cur is not null then continue; end if;
      execute format('insert into public.%I (%s) overriding system value select %s from jsonb_populate_record(null::public.%I, $1)', l.tbl, v_cols, v_cols, l.tbl) using l.old_row;
      n_back := n_back + 1;
    end if;
  end loop;

  -- 2. remove rows the demo added, newest first; anything blocking (pointing at a demo row) goes too. Retry what failed.
  create temp table _demo_ins on commit drop as
  select distinct on (d.tbl, d.pk) d.seq, d.tbl, d.pk from public.os_demo_log d where d.op = 'I' order by d.tbl, d.pk, d.seq;
  for v_pass in 1..4 loop
    v_left := 0;
    for l in select * from _demo_ins order by seq desc loop
      begin
        n_del := n_del + public.os_demo_delete(l.tbl, public.os_demo_where(l.tbl, l.pk));
        delete from _demo_ins where seq = l.seq;
      exception when others then
        v_left := v_left + 1;
      end;
    end loop;
    exit when v_left = 0;
  end loop;
  select v_skipped || coalesce(jsonb_agg(jsonb_build_object('table', tbl, 'key', pk, 'why', 'could not be removed')), '[]') into v_skipped from _demo_ins;

  for t in select * from _demo_trg loop
    execute format('alter table public.%I enable trigger %I', t.tbl, t.trg);
  end loop;
  delete from public.os_demo_log;
  delete from public.os_demo_counters;
  delete from public.os_demo_tables;
  return jsonb_build_object('presentation_mode', 'off', 'removed', n_del, 'put_back', n_res, 'restored_deleted', n_back,
                            'not_done', jsonb_array_length(v_skipped), 'details', v_skipped);
end;
$$;

revoke all on function public.os_demo_on(), public.os_demo_capture(), public.os_demo_mute(), public.os_demo_watch_list(), public.os_demo_start(uuid),
  public.os_demo_status(), public.os_demo_where(text, jsonb), public.os_demo_delete(text, text, int), public.os_demo_finish(),
  public.os_demo_salarybox_tables() from public, anon, authenticated;
grant execute on function public.os_demo_on() to authenticated;
insert into supabase_migrations.schema_migrations (version, name) values ('20270216100000', 'presentation_mode');
commit;
select (select value->>'active' from public.os_settings where key = 'demo.session') as presentation_mode_on, (select count(*) from public.os_demo_log) as demo_rows_logged;
