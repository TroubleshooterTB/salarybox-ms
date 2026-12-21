-- Phase 4a fix: the job card list used counting rules that signed-in users may not run, so the list failed for everyone.
-- The three counting rules return only piece counts and a yes/no; they are opened to signed-in users. The step before
-- gets a small rule that returns only the work centre name. The list keeps the same columns.

grant execute on function public.os_card_available(uuid), public.os_card_good(uuid), public.os_card_needs_check(uuid) to authenticated;

create or replace function public.os_card_prev_step_name(p_card uuid)
returns text language sql stable security definer set search_path = public as $$
  select w.name from public.work_centres w where w.id = (public.os_card_prev_step(p_card)).work_centre_id;
$$;
revoke all on function public.os_card_prev_step_name(uuid) from public, anon;
grant execute on function public.os_card_prev_step_name(uuid) to authenticated, service_role;

create or replace view public.job_card_list as
select c.id, c.number, c.kind, c.status, c.order_id, o.number as order_number, c.order_line_id, c.bom_id, c.route_step_id,
       c.parent_card_id, pc.number as parent_number, c.work_centre_id, w.code as work_centre_code, w.name as work_centre_name,
       c.plant_id, pl.code as plant_code, c.seq, c.description, c.note, c.qty, c.done_qty, c.passed_qty, c.failed_qty,
       public.os_card_available(c.id) as available_qty, public.os_card_good(c.id) as good_qty,
       public.os_card_needs_check(c.id) as needs_check,
       greatest(c.done_qty - coalesce((select sum(i.qty_checked) from public.qc_inspections i where i.job_card_id = c.id), 0), 0)
         * (case when public.os_card_needs_check(c.id) then 1 else 0 end) as to_check_qty,
       c.priority, c.assigned_to, ap.full_name as assigned_name, c.planned_start, c.due_date,
       (c.due_date < current_date and c.status in ('waiting', 'ready', 'in_progress')) as late,
       public.os_card_prev_step_name(c.id) as prev_step_name,
       (select string_agg(p.full_name, ', ' order by t.started_at) from public.job_time_logs t join public.profiles p on p.id = t.worker_id
        where t.job_card_id = c.id and t.ended_at is null) as working_now,
       (select coalesce(sum(coalesce(t.minutes, extract(epoch from now() - t.started_at) / 60.0)), 0) from public.job_time_logs t
        where t.job_card_id = c.id) as minutes_total,
       c.started_at, c.finished_at, c.cancel_reason, c.created_at,
       public.os_floor_runner() as can_run, public.os_qc_inspector() as can_check
from public.job_cards c
join public.work_centres w on w.id = c.work_centre_id
left join public.orders o on o.id = c.order_id
left join public.plants pl on pl.id = c.plant_id
left join public.job_cards pc on pc.id = c.parent_card_id
left join public.profiles ap on ap.id = c.assigned_to
where public.os_floor_viewer() or (c.order_id is not null and public.os_order_visible(c.order_id) and public.os_bom_viewer());
revoke all on public.job_card_list from anon, public;
grant select on public.job_card_list to authenticated;
