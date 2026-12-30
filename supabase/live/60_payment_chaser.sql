-- Step 60: payment chaser. Adds the list of advances and balances still to come, and a record of each payment reminder sent. Adds one setting (remind every 3 days). Changes no existing data.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270224100000') then raise exception 'Step already run: Step 60 is on live already. Nothing was changed.'; end if;
if not exists (select 1 from supabase_migrations.schema_migrations where version = '20270223100000') then raise exception 'Run Step 59 first. Nothing was changed.'; end if; end $guard$;

-- Payment chaser: every order that owes an advance or a balance, with the last reminder sent, so the salesperson
-- (or Accounts) can send a ready WhatsApp reminder from their own phone in one tap. Each reminder sent is recorded.
-- Orders imported from Odoo are left out: their payments were kept in Odoo and Tally.

create table if not exists public.payment_reminders (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  kind text not null check (kind in ('advance', 'balance')),
  amount numeric not null,
  channel text not null default 'whatsapp' check (channel in ('whatsapp', 'call')),
  sent_by uuid default auth.uid(),
  sent_at timestamptz not null default now()
);
create index if not exists payment_reminders_order_idx on public.payment_reminders (order_id, sent_at desc);
alter table public.payment_reminders enable row level security;
revoke all on public.payment_reminders from anon, authenticated;

insert into public.os_settings (key, value)
values ('chase.every_days', '3'::jsonb)
on conflict (key) do nothing;

-- p_all = false: only my own orders; true: every order I may see (Sales Head, Accounts, GM).
create or replace function public.os_payment_chase_list(p_all boolean default false)
returns table (
  order_id uuid, number text, status text, kind text, amount numeric, since timestamptz,
  customer text, phone text, phone_visible boolean, lead_id uuid, brand_name text,
  salesperson_id uuid, salesperson_name text, invoice_number text, pending numeric,
  last_reminded_at timestamptz, reminders int, due_now boolean
) language plpgsql stable security definer set search_path = public as $$
declare v_every int := coalesce(public.os_setting_num('chase.every_days', 3), 3)::int;
begin
  if auth.uid() is null then raise exception 'Sign in again' using errcode = '42501'; end if;
  return query
  with base as (
    select o.*,
      greatest(o.advance_due - o.paid_verified - coalesce(o.paid_pending, 0), 0) as adv_left,
      o.status in ('ready', 'dispatched', 'delivered', 'closed') as made
    from public.orders o
    where o.status <> 'cancelled' and not coalesce(o.imported, false) and coalesce(o.order_kind, 'customer') = 'customer'
      and (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_has_permission('accounts', 'view'))
      and (p_all or o.salesperson_id = auth.uid())
  ), owed as (
    select b.*, d.due,
      case when b.made then 'balance' when b.adv_left > 1 then 'advance' end as k,
      case when b.made then greatest(coalesce((d.due->>'balance')::numeric, 0) - coalesce(b.paid_pending, 0), 0) else b.adv_left end as amt
    from base b
    cross join lateral (select case when b.made then public.os_order_due(b.id) end as due) d
  )
  select w.id, coalesce(w.number, w.legacy_number), w.status, w.k, round(w.amt, 0),
    case when w.k = 'balance' then coalesce(w.balance_requested_at, w.ready_at, w.created_at) else coalesce(w.order_date::timestamptz, w.created_at) end,
    coalesce(c.name, w.site_contact_name),
    case when public.os_phone_visible(w.salesperson_id) then coalesce(w.site_contact_phone, c.phone)
         else public.os_mask_phone(coalesce(w.site_contact_phone, c.phone)) end,
    public.os_phone_visible(w.salesperson_id),
    w.lead_id, br.name, w.salesperson_id, p.full_name, w.due->>'invoice_number', coalesce(w.paid_pending, 0),
    r.last_at, coalesce(r.n, 0)::int,
    (r.last_at is null or r.last_at < now() - make_interval(days => v_every))
  from owed w
  left join public.contacts c on c.id = w.contact_id
  left join public.brands br on br.id = w.brand_id
  left join public.profiles p on p.id = w.salesperson_id
  left join lateral (select max(x.sent_at) as last_at, count(*) as n from public.payment_reminders x where x.order_id = w.id and x.kind = w.k) r on true
  where w.k is not null and w.amt > 1
  order by (r.last_at is null or r.last_at < now() - make_interval(days => v_every)) desc, w.amt desc;
end;
$$;

-- Record a reminder that was just sent (or a call made) and note it on the order's timeline.
create or replace function public.os_payment_reminder_log(p_order uuid, p_kind text, p_amount numeric, p_channel text default 'whatsapp')
returns void language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where id = p_order;
  if o.id is null then raise exception 'Order not found'; end if;
  if not (public.os_order_sales_side(o.salesperson_id, o.brand_id) or public.os_has_permission('accounts', 'view')) then
    raise exception 'Only the salesperson or Accounts can chase this payment' using errcode = '42501';
  end if;
  if p_kind not in ('advance', 'balance') then raise exception 'Pick advance or balance'; end if;
  if p_channel not in ('whatsapp', 'call') then raise exception 'Pick WhatsApp or call'; end if;
  insert into public.payment_reminders (order_id, kind, amount, channel) values (p_order, p_kind, coalesce(p_amount, 0), p_channel);
  perform public.os_order_event(p_order, 'payment',
    case when p_channel = 'call' then 'Called the customer about the ' else 'Payment reminder sent on WhatsApp for the ' end
    || case when p_kind = 'advance' then 'advance' else 'balance' end || ' of ₹' || to_char(round(coalesce(p_amount, 0)), 'FM99,99,99,990'));
end;
$$;

revoke all on function public.os_payment_chase_list(boolean), public.os_payment_reminder_log(uuid, text, numeric, text) from public, anon;
grant execute on function public.os_payment_chase_list(boolean), public.os_payment_reminder_log(uuid, text, numeric, text) to authenticated;

insert into supabase_migrations.schema_migrations (version, name) values ('20270224100000', 'payment_chaser');
commit;

select 'Step 60 done' as result,
       (select count(*) from pg_proc where proname in ('os_payment_chase_list', 'os_payment_reminder_log')) as new_functions,
       (select count(*) from public.orders o where o.status <> 'cancelled' and not coalesce(o.imported, false)) as orders_checked;
