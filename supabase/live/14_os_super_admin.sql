-- Step 14: Minimal Stroke OS decides its own Super Admin (GM decision, 23 Dec 2026).
-- SalaryBox is not changed: Dattatray Bhosale keeps full SalaryBox rights; in Minimal Stroke OS he gets his Accountant role.
-- Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270124120000') then raise exception 'Step already run: 20270124120000_os_super_admin.sql is on live. Stop and tell Claude.'; end if; end $guard$;
create or replace function public.os_is_super_admin(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_super_admin(p_user)
     and not exists (select 1 from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                     where ua.user_id = p_user and ua.is_active and rt.code not in ('gm', 'md'));
$$;
create or replace function public.os_am_super_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select auth.uid() is not null and public.os_is_super_admin(auth.uid());
$$;
revoke all on function public.os_is_super_admin(uuid), public.os_am_super_admin() from public, anon;
grant execute on function public.os_is_super_admin(uuid), public.os_am_super_admin() to authenticated;

CREATE OR REPLACE FUNCTION public.os_birthday_save(p_date date, p_show boolean, p_user uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_user uuid := coalesce(p_user, auth.uid());
begin
  if v_user <> auth.uid() and not (public.os_has_permission('hr.recruitment', 'edit') or public.os_is_super_admin(auth.uid())) then
    raise exception 'Only HR can set someone else''s birthday' using errcode = '42501';
  end if;
  if p_date is null then delete from public.staff_birthdays where user_id = v_user; return; end if;
  if p_date > current_date - interval '15 years' or p_date < date '1940-01-01' then raise exception 'Check the date'; end if;
  insert into public.staff_birthdays (user_id, birth_date, show_to_team) values (v_user, p_date, coalesce(p_show, true))
  on conflict (user_id) do update set birth_date = excluded.birth_date, show_to_team = excluded.show_to_team, updated_at = now();
end;
$function$
;
CREATE OR REPLACE FUNCTION public.os_device_decide(p_id uuid, p_status text, p_label text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.os_is_super_admin(auth.uid()) or public.os_has_permission('studio.users', 'edit')) then raise exception 'Only the Super Admin' using errcode = '42501'; end if;
  if p_status not in ('approved', 'blocked', 'pending') then raise exception 'Unknown status'; end if;
  update public.os_devices set status = p_status, label = coalesce(nullif(btrim(p_label), ''), label), decided_by = auth.uid(), decided_at = now() where id = p_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.os_discount_limit(p_user uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with u as (select coalesce(p_user, auth.uid()) as id)
  select greatest(
    coalesce((select l.max_pct from public.user_access ua
              join public.role_templates rt on rt.id = ua.role_template_id
              join public.sales_discount_limits l on l.role_code = rt.code, u
              where ua.user_id = u.id and ua.is_active), 0),
    case when public.os_is_super_admin((select id from u))
         then coalesce((select max_pct from public.sales_discount_limits where role_code = 'gm'), 50) else 0 end);
$function$
;
CREATE OR REPLACE FUNCTION public.os_feature_enabled(p_key text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce((
    select f.enabled
        or auth.uid() = any (f.enabled_user_ids)
        or exists (select 1 from public.user_access ua
                   where ua.user_id = auth.uid() and ua.is_active and ua.department_code = any (f.enabled_departments))
        or public.os_is_super_admin(auth.uid())
    from public.os_feature_flags f where f.key = p_key
  ), false);
$function$
;
CREATE OR REPLACE FUNCTION public.os_import_map_owners(p_map jsonb, p_overwrite boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; nl int := 0; nq int := 0; c int;
begin
  if not public.os_is_super_admin(auth.uid()) then raise exception 'Only the Super Admin can do this' using errcode = '42501'; end if;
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
$function$
;
CREATE OR REPLACE FUNCTION public.os_is_top_exec(p_user uuid DEFAULT NULL::uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(p_user, auth.uid()) is not null and (
    public.os_is_super_admin(coalesce(p_user, auth.uid()))
    or exists (select 1 from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
               where ua.user_id = coalesce(p_user, auth.uid()) and ua.is_active and rt.code in ('gm', 'md')));
$function$
;
CREATE OR REPLACE FUNCTION public.os_mailbox_save(p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if not (public.os_has_permission('studio.settings', 'edit') or public.os_is_super_admin(auth.uid())) then raise exception 'Only the Super Admin sets up mailboxes' using errcode = '42501'; end if;
  if coalesce(p->>'code', '') !~ '^[a-z0-9_]+$' then raise exception 'Give it a short code: small letters, numbers, _'; end if;
  if nullif(btrim(p->>'address'), '') is null or position('@' in p->>'address') = 0 then raise exception 'Enter the email address'; end if;
  if coalesce(p->>'provider', '') = 'imap' and nullif(btrim(p->>'imap_host'), '') is null then raise exception 'Enter the mail server (for GoDaddy: imap.secureserver.net)'; end if;
  if p->>'kind' = 'sales' and nullif(p->>'channel_code', '') is null then raise exception 'Pick the inbox channel sales emails go to'; end if;
  insert into public.mailboxes (code, name, kind, address, provider, imap_host, imap_port, username, secret_env, channel_code, enabled)
  values (p->>'code', coalesce(nullif(btrim(p->>'name'), ''), p->>'address'), p->>'kind', lower(btrim(p->>'address')), p->>'provider',
    nullif(btrim(p->>'imap_host'), ''), coalesce(nullif(p->>'imap_port', '')::int, 993), nullif(btrim(p->>'username'), ''),
    coalesce(nullif(upper(btrim(p->>'secret_env')), ''), 'MAILBOX_' || upper(p->>'code') || '_SECRET'), nullif(p->>'channel_code', ''),
    coalesce((p->>'enabled')::boolean, false))
  on conflict (code) do update set name = excluded.name, kind = excluded.kind, address = excluded.address, provider = excluded.provider,
    imap_host = excluded.imap_host, imap_port = excluded.imap_port, username = excluded.username, secret_env = excluded.secret_env,
    channel_code = excluded.channel_code, enabled = excluded.enabled, updated_at = now();
end;
$function$
;
CREATE OR REPLACE FUNCTION public.os_my_menu()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select jsonb_build_object(
    'features', coalesce((select jsonb_agg(f.key order by f.key) from public.os_feature_flags f where public.os_feature_enabled(f.key)), '[]'::jsonb),
    'role_code', (select rt.code from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                  where ua.user_id = auth.uid() and ua.is_active),
    'role_name', (select rt.name from public.user_access ua join public.role_templates rt on rt.id = ua.role_template_id
                  where ua.user_id = auth.uid() and ua.is_active),
    'user_type', (select ua.user_type from public.user_access ua where ua.user_id = auth.uid()),
    'super_admin', coalesce(public.os_is_super_admin(auth.uid()), false)
  );
$function$
;
CREATE OR REPLACE FUNCTION public.os_npd_signer_role()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case
    when public.os_my_role_code() = 'md' or public.os_is_super_admin(auth.uid()) then 'md'
    when public.os_my_role_code() = any (public.os_setting_list('npd.signoff_roles')) then public.os_my_role_code()
  end;
$function$
;
CREATE OR REPLACE FUNCTION public.os_npd_submit(p jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_id uuid;
begin
  v_id := gen_random_uuid();
  if public.os_my_role_code() is null and not public.os_is_super_admin(auth.uid()) then
    raise exception 'Only staff can submit ideas' using errcode = '42501';
  end if;
  if nullif(btrim(p->>'title'), '') is null then raise exception 'Give the idea a name'; end if;
  insert into public.npd_ideas (id, number, title, description, brand_id, category_id, target_mrp, expected_per_month, proposed_by)
  values (v_id, public.next_document_number('npd_idea'), btrim(p->>'title'), nullif(btrim(p->>'description'), ''),
          nullif(p->>'brand_id', '')::uuid, nullif(p->>'category_id', '')::uuid, nullif(p->>'target_mrp', '')::numeric,
          nullif(p->>'expected_per_month', '')::int, auth.uid());
  perform public.os_npd_event(v_id, 'submitted', btrim(p->>'title'));
  perform public.os_notify('npd.submitted', 'New product idea · ' || btrim(p->>'title'),
    left(coalesce(nullif(btrim(p->>'description'), ''), ''), 140), '/design/npd/' || v_id, null, 'npd_idea', v_id);
  return v_id;
end;
$function$
;
CREATE OR REPLACE FUNCTION public.os_permission_scope(p_module text, p_action text, p_user uuid DEFAULT NULL::uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with u as (select coalesce(p_user, auth.uid()) as id),
  ov as (
    select o.effect, o.scope from public.user_permission_overrides o, u
    where o.user_id = u.id and o.module_code = p_module and o.action = p_action
      and (o.expires_at is null or o.expires_at > now())
  ),
  scopes as (
    select p.scope
    from u
    join public.user_access ua on ua.user_id = u.id and ua.is_active
    join public.role_templates rt on rt.id = ua.role_template_id and rt.is_active
    join public.role_template_permissions p on p.role_template_id = rt.id
    where p.module_code = p_module and p.action = p_action
    union all
    select scope from ov where effect = 'grant'
  )
  select case
    when (select id from u) is null then null
    when public.os_is_super_admin((select id from u)) then 'all'
    when exists (select 1 from ov where effect = 'deny') then null
    else (select s.scope from scopes s
          order by array_position(array['own','team','branch','plant','brand','all'], s.scope) desc limit 1)
  end;
$function$
;
CREATE OR REPLACE FUNCTION public.os_phone_visible(p_owner uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select auth.uid() is not null and (
    p_owner = auth.uid()
    or public.os_is_manager_of(auth.uid(), p_owner)
    or public.os_has_permission('accounts', 'view')
    or public.os_is_super_admin(auth.uid()));
$function$
;
CREATE OR REPLACE FUNCTION public.os_super_or_dev()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select auth.uid() is not null and (public.os_is_super_admin(auth.uid()) or public.os_my_role_code() in ('gm', 'developer'));
$function$
;
CREATE OR REPLACE FUNCTION public.os_year_lock(p_fy text, p_lock boolean, p_reason text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if p_lock then
    if not public.os_is_top_exec() then raise exception 'Only the GM or MD lock the year' using errcode = '42501'; end if;
    if exists (select 1 from public.year_end_items where fy = p_fy and done_at is null) or not exists (select 1 from public.year_end_items where fy = p_fy) then
      raise exception 'Finish the year-end checklist first';
    end if;
    update public.fy_locks set locked_at = now(), locked_by = auth.uid(), reopened_at = null, reopened_by = null, reopen_reason = null where fy = p_fy;
  else
    if not public.os_is_super_admin(auth.uid()) then raise exception 'Only the Super Admin reopens a year' using errcode = '42501'; end if;
    if nullif(btrim(p_reason), '') is null then raise exception 'Say why'; end if;
    update public.fy_locks set reopened_at = now(), reopened_by = auth.uid(), reopen_reason = btrim(p_reason) where fy = p_fy and locked_at is not null;
  end if;
end;
$function$
;
create or replace view public.import_owner_names as  SELECT name,
    leads,
    open_leads,
    quotes,
    ( SELECT p.id
           FROM profiles p
          WHERE (lower(btrim(p.full_name)) = lower(btrim(n.name)))
         LIMIT 1) AS suggested_id
   FROM ( SELECT COALESCE(l.legacy_owner_name, q.name) AS name,
            COALESCE(l.leads, (0)::bigint) AS leads,
            COALESCE(l.open_leads, (0)::bigint) AS open_leads,
            COALESCE(q.quotes, (0)::bigint) AS quotes
           FROM (( SELECT leads.legacy_owner_name,
                    count(*) AS leads,
                    count(*) FILTER (WHERE os_lead_is_open(leads.stage_code)) AS open_leads
                   FROM leads
                  WHERE ((leads.legacy_owner_name IS NOT NULL) AND (leads.owner_id IS NULL))
                  GROUP BY leads.legacy_owner_name) l
             FULL JOIN ( SELECT quotes.legacy_salesperson_name AS name,
                    count(*) AS quotes
                   FROM quotes
                  WHERE ((quotes.legacy_salesperson_name IS NOT NULL) AND (quotes.salesperson_id IS NULL))
                  GROUP BY quotes.legacy_salesperson_name) q ON ((q.name = l.legacy_owner_name)))) n
  WHERE public.os_is_super_admin(auth.uid());
create or replace view public.mailbox_list as  SELECT code,
    name,
    kind,
    address,
    provider,
    imap_host,
    imap_port,
    username,
    secret_env,
    channel_code,
    enabled,
    last_ok_at,
    last_error,
    ( SELECT count(*) AS count
           FROM mail_items i
          WHERE ((i.mailbox_code = m.code) AND (i.status = 'new'::text))) AS waiting
   FROM mailboxes m
  WHERE (os_has_permission('studio.settings'::text, 'view'::text) OR public.os_is_super_admin(auth.uid()));
create or replace view public.os_device_list as  SELECT d.id,
    d.user_id,
    p.full_name AS person,
    d.label,
    d.user_agent,
    d.status,
    d.first_seen,
    d.last_seen,
    b.full_name AS decided_by_name,
    d.decided_at
   FROM ((os_devices d
     JOIN profiles p ON ((p.id = d.user_id)))
     LEFT JOIN profiles b ON ((b.id = d.decided_by)))
  WHERE ((d.user_id = auth.uid()) OR public.os_is_super_admin(auth.uid()) OR os_has_permission('studio.users'::text, 'edit'::text));
create or replace view public.route_template_list as  SELECT t.id,
    t.name,
    t.category_id,
    t.brand_id,
    t.keywords,
    t.product_type,
    t.is_default,
    t.priority,
    t.is_active,
    t.notes,
    t.created_at,
    t.updated_at,
    t.updated_by,
    pc.name AS category_name,
    b.code AS brand_code,
    COALESCE(( SELECT jsonb_agg(jsonb_build_object('work_centre_id', s.work_centre_id, 'work_centre_name', w.name, 'code', w.code, 'mode', COALESCE(s.mode, w.default_mode), 'std_days', s.std_days, 'note', s.note) ORDER BY w.sort) AS jsonb_agg
           FROM (route_template_steps s
             JOIN work_centres w ON ((w.id = s.work_centre_id)))
          WHERE (s.template_id = t.id)), '[]'::jsonb) AS steps
   FROM ((route_templates t
     LEFT JOIN product_categories pc ON ((pc.id = t.category_id)))
     LEFT JOIN brands b ON ((b.id = t.brand_id)))
  WHERE ((os_my_role_code() IS NOT NULL) OR public.os_is_super_admin(auth.uid()));
create or replace view public.team_today_list as  WITH ppl AS (
         SELECT p_1.id,
            p_1.full_name,
            p_1.job_title,
            p_1.department,
            p_1.branch
           FROM profiles p_1
          WHERE (COALESCE(p_1.is_active, true) AND (p_1.date_of_leaving IS NULL) AND (p_1.id <> auth.uid()) AND (os_is_manager_of(auth.uid(), p_1.id) OR os_is_top_exec() OR public.os_is_super_admin(auth.uid())))
        ), att AS (
         SELECT a.user_id,
            min(a."timestamp") FILTER (WHERE (a.type ~~* 'in%'::text)) AS first_in,
            max(a."timestamp") FILTER (WHERE (a.type ~~* 'out%'::text)) AS last_out
           FROM attendance a
          WHERE ((a."timestamp" >= (date_trunc('day'::text, (now() AT TIME ZONE 'Asia/Kolkata'::text)) AT TIME ZONE 'Asia/Kolkata'::text)) AND (a.user_id IN ( SELECT ppl.id
                   FROM ppl)))
          GROUP BY a.user_id
        )
 SELECT p.id,
    p.full_name,
    p.job_title,
    p.department,
    p.branch,
    ((att.first_in AT TIME ZONE 'Asia/Kolkata'::text))::time without time zone AS in_at,
    ((att.last_out AT TIME ZONE 'Asia/Kolkata'::text))::time without time zone AS out_at,
    (EXISTS ( SELECT 1
           FROM leave_requests r
          WHERE ((r.user_id = p.id) AND (r.status ~~* 'approved'::text) AND ((CURRENT_DATE >= r.start_date) AND (CURRENT_DATE <= r.end_date))))) AS on_leave,
    ( SELECT count(*) AS count
           FROM order_tasks t
          WHERE ((t.assigned_to = p.id) AND (t.status = 'open'::text))) AS open_tasks,
    ( SELECT count(*) AS count
           FROM order_tasks t
          WHERE ((t.assigned_to = p.id) AND (t.status = 'open'::text) AND (t.due_at < now()))) AS late_tasks,
    ( SELECT count(*) AS count
           FROM leads l
          WHERE ((l.owner_id = p.id) AND (l.deleted_at IS NULL) AND os_lead_is_open(l.stage_code) AND (l.next_followup_at < now()))) AS late_followups,
    ( SELECT count(*) AS count
           FROM job_cards j
          WHERE ((j.assigned_to = p.id) AND (j.status = ANY (ARRAY['ready'::text, 'in_progress'::text])))) AS job_cards
   FROM (ppl p
     LEFT JOIN att ON ((att.user_id = p.id)));
create or replace view public.work_centre_list as  SELECT w.id,
    w.code,
    w.name,
    w.plant_id,
    w.process,
    w.default_mode,
    w.sort,
    w.is_active,
    w.notes,
    w.created_at,
    w.updated_at,
    w.updated_by,
    pl.code AS plant_code,
    pl.name AS plant_name,
    ( SELECT (count(*))::integer AS count
           FROM route_template_steps s
          WHERE (s.work_centre_id = w.id)) AS template_count
   FROM (work_centres w
     LEFT JOIN plants pl ON ((pl.id = w.plant_id)))
  WHERE ((os_my_role_code() IS NOT NULL) OR public.os_is_super_admin(auth.uid()));
alter policy "Read: staff" on public.kickoff_task_templates using (((os_my_role_code() IS NOT NULL) OR public.os_is_super_admin(auth.uid())));
alter policy "Change: Super Admin" on public.os_modules using (public.os_is_super_admin(auth.uid())) with check (public.os_is_super_admin(auth.uid()));
alter policy "Change: Super Admin" on public.role_template_permissions using (public.os_is_super_admin(auth.uid())) with check (public.os_is_super_admin(auth.uid()));
alter policy "Change: Super Admin" on public.role_templates using (public.os_is_super_admin(auth.uid())) with check (public.os_is_super_admin(auth.uid()));
alter policy "Read: staff" on public.route_template_steps using (((os_my_role_code() IS NOT NULL) OR public.os_is_super_admin(auth.uid())));
alter policy "Read: staff" on public.route_templates using (((os_my_role_code() IS NOT NULL) OR public.os_is_super_admin(auth.uid())));
alter policy "User access: Super Admin changes" on public.user_access using (public.os_is_super_admin(auth.uid())) with check (public.os_is_super_admin(auth.uid()));
alter policy "Overrides: Super Admin changes" on public.user_permission_overrides using (public.os_is_super_admin(auth.uid())) with check (public.os_is_super_admin(auth.uid()));
alter policy "Read: staff" on public.work_centres using (((os_my_role_code() IS NOT NULL) OR public.os_is_super_admin(auth.uid())));

insert into supabase_migrations.schema_migrations (version, name) values ('20270124120000', 'os_super_admin');
commit;
select 'Step 14 done: Minimal Stroke OS now uses its own Super Admin check' as result;
