-- Minimal Stroke OS · Phase 1a (2): lists the Sales screens need. Additive only; safe to run twice.

-- People a manager may give leads and quotes to (their team, branch or everyone, per their approve scope)
create or replace function public.os_sales_people(p_module text default 'sales.leads')
returns table (id uuid, full_name text, job_title text)
language sql
stable
security definer
set search_path = public
as $$
  select p.id, p.full_name, p.job_title
  from public.profiles p
  join public.user_access ua on ua.user_id = p.id and ua.is_active
  where lower(coalesce(p.status, 'active')) = 'active'
    and public.os_has_permission(p_module, 'view', p.id)
    and public.os_can_act_owned(p_module, 'approve', p.id)
  order by p.full_name;
$$;
revoke all on function public.os_sales_people(text) from public, anon;
grant execute on function public.os_sales_people(text) to authenticated, service_role;

-- Activity log with the author's name (people may not be able to read each other's SalaryBox profile)
create or replace view public.lead_activity_list as
select a.id, a.lead_id, a.kind, a.body, a.meta, a.created_at, a.created_by, p.full_name as author_name
from public.lead_activities a
join public.leads l on l.id = a.lead_id
left join public.profiles p on p.id = a.created_by
where public.os_can_see_owned('sales.leads', l.owner_id, l.brand_id)
  and (l.deleted_at is null or public.os_permission_scope('sales.leads', 'edit') = 'all');
revoke all on public.lead_activity_list from anon, public;
grant select on public.lead_activity_list to authenticated;

-- Quote list: add what the printed quote needs (salesperson's work contact, customer GSTIN for B2B)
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
  q.price_includes_gst, q.site_city, q.legacy_salesperson_name
from public.quotes q
left join public.leads l on l.id = q.lead_id
left join public.contacts c on c.id = q.contact_id
left join public.profiles sp on sp.id = q.salesperson_id
left join public.brands b on b.id = q.brand_id
where public.os_can_see_owned('sales.quotes', q.salesperson_id, q.brand_id);
revoke all on public.sales_quote_list from anon, public;
grant select on public.sales_quote_list to authenticated;

-- Company details and default quote terms for printed quotes (the Super Admin edits them in Admin Studio).
-- Terms use live fields filled from each quote, so a printed quote cannot contradict itself:
-- {valid_until} {validity_days} {advance_pct} {gst_mode} {brand}
insert into public.os_settings (key, value, description) values
  ('company.profile',
   '{"legal_name": "Minimal Stroke Studio Pvt. Ltd.", "gstin": null, "address": null, "city": "Pune", "phone": null, "email": null}',
   'Company name, GSTIN and address printed on quotes and invoices'),
  ('sales.quote_terms',
   '["This quotation is valid until {valid_until}.",
     "Prices are in Indian Rupees and {gst_mode}.",
     "Booking advance: {advance_pct}% of the order value. The balance is due before dispatch.",
     "Lead time is 6 to 8 weeks from the advance, drawing approval and material approval.",
     "Every piece is made to order. A confirmed order cannot be cancelled.",
     "Report any transit damage within 24 hours of delivery with photos or an unboxing video.",
     "Warranty is as per the {brand} warranty table for each collection and material.",
     "Subject to Pune jurisdiction."]',
   'Default terms printed on quotes (live fields in braces)')
on conflict (key) do nothing;

-- Read-only view of the two settings above for anyone in Sales (the settings table itself stays admin-only)
create or replace function public.os_quote_print_settings()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select case when public.os_has_permission('sales.quotes', 'view') then jsonb_build_object(
    'company', (select value from public.os_settings where key = 'company.profile'),
    'terms', (select value from public.os_settings where key = 'sales.quote_terms')) end;
$$;
revoke all on function public.os_quote_print_settings() from public, anon;
grant execute on function public.os_quote_print_settings() to authenticated, service_role;
