-- Step 38: Sales Head team bonus works before OS roles are set up (Sales Head by job title, team = everyone with a target). Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270204100000') then raise exception 'Step already run: 20270204100000_incentive_team_fallback.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Sales Head team bonus without OS roles set up yet (GM, 25 Dec 2026).
--   The Sales Head is whoever has the Sales Head role in OS, or else the job title "Sales Head" in SalaryBox.
--   The team is the people who report to them in OS; if nobody does yet, it is everyone with a personal target
--   that month (one sales team, as today).


create or replace function public.os_incentive_is_team_head(p_user uuid, p_plan jsonb)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_plan->>'team_bonus_role', '') <> ''
     and (public.os_my_role_code(p_user) is not distinct from p_plan->>'team_bonus_role'
          or (p_plan->>'team_bonus_role' = 'sales_head' and public.os_my_role_code(p_user) is null
              and exists (select 1 from public.profiles p where p.id = p_user and coalesce(p.job_title, '') ~* 'sales\s*head')));
$$;

create or replace function public.os_incentive_team(p_user uuid, p_month date, p_plan jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare m date := date_trunc('month', p_month)::date; r record; c jsonb; v_t numeric := 0; v_c numeric := 0; v_people jsonb := '[]'; v_pct numeric; v_bonus numeric := 0;
  v_has_reports boolean;
begin
  if not public.os_incentive_is_team_head(p_user, p_plan) then return null; end if;
  select exists (select 1 from public.sales_targets st where st.month = m and st.user_id is not null and st.user_id <> p_user
                 and public.os_is_manager_of(p_user, st.user_id)) into v_has_reports;
  for r in select st.user_id, p.full_name from public.sales_targets st join public.profiles p on p.id = st.user_id
           where st.month = m and st.user_id is not null
             and (st.user_id = p_user or not v_has_reports or public.os_is_manager_of(p_user, st.user_id))
           group by st.user_id, p.full_name loop
    c := public.os_incentive_calc(r.user_id, m, p_plan);
    v_t := v_t + (c->>'target')::numeric; v_c := v_c + (c->>'counted')::numeric;
    v_people := v_people || jsonb_build_object('name', r.full_name, 'target', c->'target', 'counted', c->'counted', 'pct', c->'achievement_pct');
  end loop;
  v_pct := case when v_t > 0 then round(v_c / v_t * 100, 1) else 0 end;
  select coalesce((x->>'amount')::numeric, 0) into v_bonus from jsonb_array_elements(coalesce(p_plan->'team_bonus', '[]')) x
  where (x->>'min')::numeric <= v_pct order by (x->>'min')::numeric desc limit 1;
  return jsonb_build_object('target', v_t, 'counted', v_c, 'pct', v_pct, 'bonus', coalesce(v_bonus, 0), 'people', v_people);
end;
$$;

revoke all on function public.os_incentive_is_team_head(uuid, jsonb), public.os_incentive_team(uuid, date, jsonb) from public, anon, authenticated;



insert into supabase_migrations.schema_migrations (version, name) values ('20270204100000', 'incentive_team_fallback');
commit;
select 'Step 38 done: team bonus fallback' as result;
