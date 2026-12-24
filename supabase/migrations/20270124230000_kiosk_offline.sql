-- Factory tablets keep working without network (GM request, 24 Dec 2026). A start, stop or material request made
-- while offline is saved on the tablet with the time it happened and sent when the network is back. This wrapper
-- records the real time (not the time it arrived), within the last 12 hours and never in the future.
begin;

create or replace function public.os_kiosk_act_at(p_token text, p_badge text, p_action text, p jsonb, p_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k public.production_kiosks;
  v_worker uuid;
  t public.job_time_logs;
  v_at timestamptz;
  v_res jsonb;
  v_prev timestamptz;
begin
  if p_at is null or p_at > now() + interval '2 minutes' or p_at < now() - interval '12 hours' then
    return public.os_kiosk_act(p_token, p_badge, p_action, p);      -- too old or odd: treat as now
  end if;
  v_at := least(p_at, now());
  k := public.os_kiosk_find(p_token);
  if k.id is null then raise exception 'This tablet is not set up. Ask the supervisor.'; end if;
  v_worker := public.os_kiosk_worker(k.id, p_badge);
  if v_worker is null then raise exception 'Badge not recognised'; end if;
  if p_action = 'stop' then
    select * into t from public.job_time_logs where worker_id = v_worker and ended_at is null;
    if not found then raise exception 'You are not working on a card'; end if;
    perform public.os_log_close(t.id, coalesce(nullif(p->>'pieces', '')::numeric, 0), greatest(v_at, t.started_at));
    return jsonb_build_object('ok', true);
  end if;
  v_res := public.os_kiosk_act(p_token, p_badge, p_action, p);
  if p_action = 'start' and v_res ? 'log_id' then
    -- Start at the real time, but never before this worker's previous stop.
    select max(ended_at) into v_prev from public.job_time_logs where worker_id = v_worker and id <> (v_res->>'log_id')::uuid;
    update public.job_time_logs set started_at = greatest(v_at, coalesce(v_prev, v_at))
    where id = (v_res->>'log_id')::uuid and ended_at is null and started_at > v_at;
  end if;
  return v_res;
end;
$$;
revoke all on function public.os_kiosk_act_at(text, text, text, jsonb, timestamptz) from public, anon, authenticated;
grant execute on function public.os_kiosk_act_at(text, text, text, jsonb, timestamptz) to service_role;

commit;
