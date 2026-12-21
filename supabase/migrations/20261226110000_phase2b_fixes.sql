-- Phase 2b follow-up (staging only): fixes found while building the costing screens.
-- 1. "Use in quotation" without an explicit quote adds the item to the request's own quote.
-- 2. The approvals list says whether a request is about the discount or the pricing (margin floor), and only the
--    GM or MD can decide a pricing request.
-- 3. The quote list shows the pricing check, so the quote builder can say "needs approval (pricing)".
-- Additive only; no SalaryBox table is touched.

create or replace function public.os_costing_request_use(p_request uuid, p_quote uuid default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  r public.costing_requests;
  q public.quotes;
  v_line uuid;
begin
  select * into r from public.costing_requests where id = p_request;
  if not found or not public.os_costing_request_visible(p_request) then raise exception 'Request not found'; end if;
  if r.status not in ('costed', 'approved') then raise exception 'This request has no approved price yet'; end if;
  select * into q from public.quotes where id = coalesce(p_quote, r.quote_id) for update;
  if not found then raise exception 'Pick the quote to add it to'; end if;
  if not public.os_can_act_owned('sales.quotes', 'edit', q.salesperson_id, q.brand_id) then
    raise exception 'You do not have permission to change this quote' using errcode = '42501';
  end if;
  if q.state <> 'draft' then raise exception 'Only a draft quote can take new items. Make a revision first.'; end if;
  if q.approval_status = 'pending' then raise exception 'Waiting for approval. Withdraw the request to edit.'; end if;
  insert into public.quote_lines (quote_id, sort, line_kind, product_id, brand_id, description, qty, unit_mrp, discount_pct,
                                  amount, dims, customisation_required, customisation_note, gst_rate, cost_sheet_id, costing_request_id)
  values (q.id, coalesce((select max(sort) from public.quote_lines where quote_id = q.id), 0) + 10, 'product', null,
          r.brand_id, r.title, r.qty, r.offered_unit_mrp, 0, round(r.qty * r.offered_unit_mrp, 0), r.dims, true,
          coalesce(nullif(concat_ws('. ', r.similar_to, nullif(r.notes, '')), ''), 'Custom item ' || r.number),
          18, r.sheet_id, r.id)
  returning id into v_line;
  update public.costing_requests set used_quote_id = q.id, used_at = now(), quote_id = coalesce(quote_id, q.id) where id = p_request;
  perform public.os_costing_event(p_request, 'used', coalesce(q.number, 'quote'));
  perform public.os_quote_recalc(q.id);
  return v_line;
end;
$$;

drop function if exists public.os_my_quote_approvals();
create function public.os_my_quote_approvals()
returns table (approval_id uuid, quote_id uuid, quote_number text, quote_type text, brand_code text,
               salesperson_name text, contact_name text, amount_total numeric, total_mrp numeric,
               requested_pct numeric, request_note text, requested_at timestamptz, can_decide boolean,
               reason text, is_top_exec boolean)
language sql
stable
security definer
set search_path = public
as $$
  select a.id, q.id, q.number, q.quote_type, b.code, sp.full_name, c.name, q.amount_total, q.total_mrp,
         a.requested_pct, a.request_note, a.created_at,
         a.requested_by is distinct from auth.uid()
           and (a.reason not in ('pricing', 'both') or public.os_is_top_exec(auth.uid()))
           and (a.reason = 'pricing' or public.os_discount_limit(auth.uid()) >= a.requested_pct),
         a.reason, public.os_is_top_exec(auth.uid())
  from public.quote_approvals a
  join public.quotes q on q.id = a.quote_id
  left join public.brands b on b.id = q.brand_id
  left join public.profiles sp on sp.id = q.salesperson_id
  left join public.contacts c on c.id = q.contact_id
  where a.status = 'pending'
    and public.os_can_act_owned('sales.quotes', 'approve', q.salesperson_id, q.brand_id)
  order by a.created_at;
$$;
revoke all on function public.os_my_quote_approvals() from public, anon;
grant execute on function public.os_my_quote_approvals() to authenticated, service_role;

create or replace view public.sales_quote_list as
select
  q.id, q.number, q.legacy_number, q.quote_type, q.state, q.revision, q.parent_quote_id,
  q.lead_id, l.title as lead_title, q.contact_id, c.name as contact_name, coalesce(q.site_city, c.city) as city,
  q.salesperson_id, coalesce(sp.full_name, q.legacy_salesperson_name) as salesperson_name,
  q.brand_id, b.code as brand_code, b.name as brand_name, q.segment_code,
  q.quote_date, q.valid_until, q.total_mrp, q.discount_pct, q.amount_untaxed, q.amount_total,
  q.max_line_discount, q.approval_status, q.approved_discount_pct, q.sent_at, q.archived, q.scope,
  q.created_at, q.updated_at,
  sp.phone_number as salesperson_phone, sp.job_title as salesperson_title,
  case when c.is_company then c.gstin end as contact_gstin, c.is_company as contact_is_company,
  q.show_gst, q.show_total, q.show_unit_discounted, q.show_discount_total, q.cover_page, q.advance_pct, q.notes,
  q.price_includes_gst, q.site_city, q.legacy_salesperson_name,
  o.id as order_id, coalesce(o.number, o.legacy_number) as order_ref, o.status as order_status,
  o.materials_status as order_materials_status,
  q.approval_reason, q.pricing_check
from public.quotes q
left join public.leads l on l.id = q.lead_id
left join public.contacts c on c.id = q.contact_id
left join public.profiles sp on sp.id = q.salesperson_id
left join public.brands b on b.id = q.brand_id
left join public.orders o on o.quote_id = q.id
where public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id);
revoke all on public.sales_quote_list from anon, public;
grant select on public.sales_quote_list to authenticated;
