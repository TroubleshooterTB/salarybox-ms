-- Step 28: quote hint results screen. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270125140000') then raise exception 'Step already run: 20270125140000_hint_stats.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- How the "customers also took" hints are used (GM request, 24 Dec 2026). For the Sales Head, GM and MD: hints shown
-- and taken by product, by salesperson and by week, the value added to quotes, and how much of it reached orders.

create or replace function public.os_quote_hint_report(p_days int default 90)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not (coalesce(public.os_has_permission('sales.leads', 'approve'), false) or coalesce(public.os_am_super_admin(), false) or public.os_is_top_exec()) then
    raise exception 'Only the Sales Head, GM and MD can see hint results' using errcode = '42501';
  end if;
  with h as (
    select l.*, q.salesperson_id, q.legacy_salesperson_name,
      (select sum(ql.amount) from public.quote_lines ql where ql.quote_id = l.quote_id and ql.product_id = l.product_id) as amount,
      (q.state = 'confirmed' or exists (select 1 from public.orders o where o.quote_id = l.quote_id and o.status <> 'cancelled')) as won
    from public.quote_hint_log l join public.quotes q on q.id = l.quote_id
    where l.shown_at > now() - make_interval(days => greatest(p_days, 1))
  )
  select jsonb_build_object(
    'days', p_days,
    'totals', (select jsonb_build_object('shown', count(*), 'taken', count(taken_at), 'quotes', count(distinct quote_id),
        'value_added', coalesce(sum(amount) filter (where taken_at is not null), 0),
        'value_won', coalesce(sum(amount) filter (where taken_at is not null and won), 0),
        'taken_won', count(*) filter (where taken_at is not null and won)) from h),
    'products', coalesce((select jsonb_agg(x order by x.shown desc, x.name) from (
        select p.id, p.name, coalesce(p.code, p.legacy_code) as code, p.image_path, count(*) as shown, count(h.taken_at) as taken,
               coalesce(sum(h.amount) filter (where h.taken_at is not null), 0) as value_added,
               count(*) filter (where h.taken_at is not null and h.won) as won
        from h join public.products p on p.id = h.product_id group by p.id order by count(*) desc limit 30) x), '[]'),
    'people', coalesce((select jsonb_agg(x order by x.shown desc) from (
        select coalesce(pr.full_name, h.legacy_salesperson_name, sb.full_name, 'Not known') as name, count(*) as shown, count(h.taken_at) as taken,
               coalesce(sum(h.amount) filter (where h.taken_at is not null), 0) as value_added
        from h left join public.profiles pr on pr.id = h.salesperson_id left join public.profiles sb on sb.id = h.shown_by
        group by 1) x), '[]'),
    'weeks', coalesce((select jsonb_agg(x order by x.week) from (
        select to_char(date_trunc('week', shown_at), 'YYYY-MM-DD') as week, count(*) as shown, count(taken_at) as taken
        from h group by 1) x), '[]'))
  into v;
  return v;
end;
$$;

revoke all on function public.os_quote_hint_report(int) from public, anon;
grant execute on function public.os_quote_hint_report(int) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270125140000', 'hint_stats');
commit;
select 'Step 28 done: quote hint results are on' as result;
