-- Step 54: presentation mode gives way when the app is busy (fixes the deadlock in 53a). Run once, then run 53a again.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270217100000') then raise exception 'Step already run: 20270217100000_presentation_mode_busy_safe.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Presentation mode: start and finish give way when the app is busy instead of deadlocking with staff.
-- The old bodies become os_demo__start_once / os_demo__finish_once; the public functions retry them with a short lock wait.
create or replace function public.os_demo__start_once(p_presenter uuid)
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

create or replace function public.os_demo__finish_once()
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
      exception when lock_not_available or deadlock_detected then raise;
      when others then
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

create or replace function public.os_demo_start(p_presenter uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb; i int;
begin
  if auth.uid() is not null then raise exception 'Start presentation mode from the SQL Editor'; end if;
  perform set_config('lock_timeout', '300ms', true);
  for i in 1..60 loop
    begin
      r := public.os_demo__start_once(p_presenter);
      perform set_config('lock_timeout', '0', true);
      return r || jsonb_build_object('tries', i);
    exception when lock_not_available or deadlock_detected then
      perform pg_sleep(0.3 + random() * 0.7);
    end;
  end loop;
  raise exception 'The app is busy right now. Nothing was changed. Run this again in a minute.';
end;
$$;

create or replace function public.os_demo_finish()
returns jsonb language plpgsql security definer set search_path = public, pg_catalog as $$
declare r jsonb; i int;
begin
  if auth.uid() is not null then raise exception 'Finish presentation mode from the SQL Editor'; end if;
  perform set_config('lock_timeout', '300ms', true);
  for i in 1..60 loop
    begin
      r := public.os_demo__finish_once();
      perform set_config('lock_timeout', '0', true);
      return r || jsonb_build_object('tries', i);
    exception when lock_not_available or deadlock_detected then
      perform pg_sleep(0.3 + random() * 0.7);
    end;
  end loop;
  raise exception 'The app is busy right now. Nothing was changed. Run this again in a minute.';
end;
$$;

revoke all on function public.os_demo__start_once(uuid), public.os_demo__finish_once(), public.os_demo_start(uuid), public.os_demo_finish()
  from public, anon, authenticated;
insert into supabase_migrations.schema_migrations (version, name) values ('20270217100000', 'presentation_mode_busy_safe');
commit;
select (select value->>'active' from public.os_settings where key = 'demo.session') as presentation_mode_on, (select count(*) from public.os_demo_log) as demo_rows_logged, (select count(*) from pg_proc where proname in ('os_demo__start_once','os_demo__finish_once')) as safe_parts;
