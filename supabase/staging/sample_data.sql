-- Sample data for the STAGING copy only: about 15 customer orders stopped at different points, so every role's
-- My day has real work to look at. Everything is done as the test people (found by role), through the app's own
-- functions, so the data behaves exactly like real use. Runs once: a second run stops at the guard below.
-- Never run on live. Run with: psql "$STAGING_DB_URL" -v ON_ERROR_STOP=1 -f supabase/staging/sample_data.sql
\set ON_ERROR_STOP 1
set client_min_messages = warning;

-- ─── guard: only once ───────────────────────────────────────────────────────────────────────────────────────────
select exists (select 1 from public.contacts where notes = 'Sample customer (staging)') as already_done \gset
\if :already_done
  \echo 'Sample data is already loaded. Nothing to do.'
  \quit
\endif

begin;

-- ─── who is who (first active person with each role) ────────────────────────────────────────────────────────────
create temp table sp_people as
select rt.code, (array_agg(ua.user_id order by u.email nulls last, ua.created_at))[1] as uid,
       (array_agg(ua.user_id order by u.email nulls last, ua.created_at))[2] as uid2
from public.user_access ua
join public.role_templates rt on rt.id = ua.role_template_id
left join auth.users u on u.id = ua.user_id
where ua.user_type = 'staff'
group by rt.code;
grant select on sp_people to authenticated;
select
  (select uid from sp_people where code = 'field_sales') as fs1,
  coalesce((select uid2 from sp_people where code = 'field_sales'), (select uid from sp_people where code = 'field_sales')) as fs2,
  coalesce((select uid from sp_people where code = 'bdm'), (select uid from sp_people where code = 'sales_head')) as bdm,
  coalesce((select uid from sp_people where code = 'store_manager'), (select uid from sp_people where code = 'field_sales')) as sm,
  (select uid from sp_people where code = 'sales_head') as sh,
  (select uid from sp_people where code = 'accountant') as acc,
  coalesce((select uid from sp_people where code = 'admin_exec'), (select uid from sp_people where code = 'accountant')) as adm,
  (select uid from sp_people where code = 'om') as om,
  (select uid from sp_people where code = 'gm') as gm,
  (select uid from sp_people where code = 'production_engineer') as pe,
  (select uid from sp_people where code = 'purchase_manager') as pm,
  (select uid from sp_people where code = 'stores_keeper') as sk,
  (select uid from sp_people where code = 'qc_supervisor') as qc,
  (select uid from sp_people where code = 'logistics_manager') as lm,
  (select uid from sp_people where code = 'install_lead') as il,
  (select uid from sp_people where code = 'installer') as inst,
  (select uid from sp_people where code = 'factory_worker') as fw,
  (select uid from sp_people where code = 'product_designer') as pd,
  coalesce((select uid from sp_people where code = 'line_supervisor'), (select uid from sp_people where code = 'factory_manager')) as ls
\gset
select (select user_id from public.user_access where user_type = 'partner_owner' order by created_at limit 1) as partner_owner \gset
select id as ms from public.brands where code = 'MS' \gset
select id as uj from public.brands where code = 'UJ' \gset
select id as rm from public.stock_locations where code = 'A-RM' \gset

\set kiy2 '''c56989a7-c700-559a-94a1-f1f2f238df68'''
\set kiy1 '''e03dc525-b888-5c39-b266-a164a3edf28b'''
\set kiyt '''2ac75344-d137-5a56-8943-fcfc3f753c5d'''
\set madrid '''2b390155-46c1-5ad2-840c-8703df4d7816'''
\set concord '''c86cf76a-8af2-5bee-86dc-9ee681480b20'''
\set roy '''4ac6b18a-682e-5bdb-a862-4ee584d14e74'''
\set sand '''fd3952df-4e91-5b94-8ed5-96b6f220b0c6'''
\set sea '''4a5ecce2-9853-5cf8-9735-287364f8d9ce'''
\set java '''f8a75c02-01ee-5b90-855b-fb9c5d9385e2'''
select id as al from public.cost_materials where code = 'XL-AL-375' \gset
select id as wkr from public.cost_materials where code = 'XL-WKR-560' \gset
select id as fab from public.cost_materials where code = 'XL-FAB-1350' \gset
select id as fab380 from public.cost_materials where code = 'XL-FAB-380' \gset

-- A file record (a placeholder: no real file behind it) for proofs, POs and drawings.
create function pg_temp.sp_file(p_type text, p_id uuid, p_by uuid, p_name text) returns uuid language sql security definer as $$
  insert into public.attachments (entity_type, entity_id, path, filename, status, uploaded_by)
  values (p_type, p_id, p_type || '/' || p_id || '/' || gen_random_uuid() || '-' || p_name, p_name, 'ready', p_by)
  returning id $$;
-- Hand every order line one approved material set (fabric + wicker).
create function pg_temp.sp_materials(p_order uuid) returns jsonb language sql security definer as $$
  select coalesce(jsonb_agg(jsonb_build_object('quote_line_id', ol.quote_line_id, 'sets', jsonb_build_array(jsonb_build_object(
    'qty', ol.qty, 'choices', jsonb_build_object('base_fabric_1', 'fd3952df-4e91-5b94-8ed5-96b6f220b0c6',
                                                  'wicker_rope_1', 'f8a75c02-01ee-5b90-855b-fb9c5d9385e2'))))), '[]')
  from public.order_lines ol where ol.order_id = p_order and ol.line_kind = 'product' and ol.quote_line_id is not null $$;

update public.os_feature_flags set enabled = true where key like 'module_%';

-- ═════ 1. Vendors, opening stock, an installation team (Purchase Manager, GM, Logistics) ════════════════════════
set role authenticated;
select set_config('request.jwt.claim.sub', :'pm', false) \g /dev/null
select public.os_vendor_save('{"name": "Balaji Rope House", "contact_person": "Ramesh Shinde", "phone": "9000011101", "city": "Pune", "state": "Maharashtra", "gstin": "27ABCPB1234K1Z2", "payment_days": 30, "lead_days": 6, "is_msme": true, "udyam_no": "UDYAM-MH-26-0012345"}') as v_rope \gset
select public.os_vendor_save('{"name": "Shree Aluminium Extrusions", "contact_person": "Sanjay Mehta", "phone": "9000011102", "city": "Bhosari", "state": "Maharashtra", "gstin": "27AAKCS5678L1Z9", "payment_days": 45, "lead_days": 3}') as v_alu \gset
select public.os_vendor_save('{"name": "Agora Fabrics India", "contact_person": "Priya Nair", "phone": "9000011103", "email": "orders@example.test", "city": "Mumbai", "state": "Maharashtra", "gstin": "27AAGCA4321M1Z1", "payment_days": 30, "lead_days": 10}') as v_fab \gset
select public.os_vendor_save('{"name": "Pune Hardware Mart", "phone": "9000011104", "city": "Pune", "state": "Maharashtra", "lead_days": 2}') as v_hw \gset
select public.os_vendor_item_save(jsonb_build_object('vendor_id', :'v_rope', 'item_id', :'wkr', 'rate', 560, 'min_qty', 10, 'lead_days', 6, 'preferred', true, 'vendor_code', 'BR-WKR')) \g /dev/null
select public.os_vendor_item_save(jsonb_build_object('vendor_id', :'v_alu', 'item_id', :'al', 'rate', 375, 'lead_days', 3, 'preferred', true)) \g /dev/null
select public.os_vendor_item_save(jsonb_build_object('vendor_id', :'v_fab', 'item_id', :'fab', 'rate', 1350, 'min_qty', 25, 'lead_days', 10, 'preferred', true)) \g /dev/null
select public.os_vendor_item_save(jsonb_build_object('vendor_id', :'v_fab', 'item_id', :'fab380', 'rate', 380, 'lead_days', 10, 'preferred', true)) \g /dev/null

select set_config('request.jwt.claim.sub', :'gm', false) \g /dev/null
select public.os_stock_adjust(:'al', null, null, :'rm', 60, 368, 'Opening stock, count on 20 Dec') \g /dev/null
select public.os_stock_adjust(:'wkr', :java, null, :'rm', 18, 548, 'Opening stock, count on 20 Dec') \g /dev/null
select public.os_stock_adjust(:'fab380', :sea, null, :'rm', 12, 380, 'Opening stock, count on 20 Dec') \g /dev/null

select set_config('request.jwt.claim.sub', :'lm', false) \g /dev/null
select public.os_install_team_save(null, jsonb_build_object('name', 'Team Ravi', 'kind', 'own', 'lead_id', :'il',
  'member_ids', jsonb_build_array(:'inst'), 'phone', '9000012201', 'area', 'Pune and around')) as team \gset

-- ═════ 2. Enquiries (salespeople) ═════════════════════════════════════════════════════════════════════════════════
create temp table sp_orders (n int primary key, name text, seller uuid, lead uuid, quote uuid, ord uuid);
grant all on sp_orders to authenticated;
insert into sp_orders (n, name, seller) values
  (1, 'Ananya Sharma', :'fs1'), (2, 'Vikas and Priya Kulkarni', :'fs2'), (3, 'The Courtyard Café', :'bdm'),
  (4, 'Mehta residence', :'sm'), (5, 'Hotel Sunbird Goa', :'bdm'), (6, 'Joshi farmhouse', :'fs1'),
  (7, 'Deshpande bungalow', :'fs2'), (8, 'Iyer residence', :'fs1'), (9, 'Patil villa', :'fs2'),
  (10, 'Rao penthouse', :'sm'), (11, 'Green Leaf Resort', :'bdm'), (12, 'Banerjee residence', :'fs1'),
  (13, 'Kapoor family', :'fs2'), (15, 'Sneha Malhotra', :'fs1');

create function pg_temp.sp_lead(p_n int, p_city text, p_phone text, p_seg text, p_src text, p_interest text, p_value numeric)
returns uuid language plpgsql as $$
declare v uuid;
begin
  perform set_config('request.jwt.claim.sub', (select seller from sp_orders where n = p_n)::text, false);
  v := public.os_lead_save(null, jsonb_build_object('segment_code', p_seg, 'source_code', p_src, 'product_interest', p_interest,
    'expected_value', p_value, 'brand_id', (select id from public.brands where code = 'MS'),
    'contact', jsonb_build_object('name', (select name from sp_orders where n = p_n), 'phone', p_phone, 'city', p_city,
      'state', case when p_city = 'Goa' then 'Goa' else 'Maharashtra' end, 'is_company', p_seg <> 'showroom',
      'notes', 'Sample customer (staging)')));
  update sp_orders set lead = v where n = p_n;
  return v;
end $$;
select pg_temp.sp_lead(1, 'Pune', '9000020001', 'showroom', 'walk_in', 'Kiyoshi sofa set for the living room', 320000),
       pg_temp.sp_lead(2, 'Pune', '9000020002', 'showroom', 'instagram_dm', 'Concord two seaters for the terrace', 180000),
       pg_temp.sp_lead(3, 'Pune', '9000020003', 'hospitality', 'architect', 'Cafe seating with a custom bench', 650000),
       pg_temp.sp_lead(4, 'Pune', '9000020004', 'showroom', 'walk_in', 'Madrid sofa', 220000),
       pg_temp.sp_lead(5, 'Goa', '9000020005', 'hospitality', 'website', 'Pool loungers', 740000),
       pg_temp.sp_lead(6, 'Lonavala', '9000020006', 'showroom', 'referral', 'Kiyoshi single seaters', 160000),
       pg_temp.sp_lead(7, 'Nashik', '9000020007', 'showroom', 'meta_ads', 'Concord sofa', 180000),
       pg_temp.sp_lead(8, 'Pune', '9000020008', 'showroom', 'whatsapp', 'Madrid and a Concord two seater', 300000),
       pg_temp.sp_lead(9, 'Satara', '9000020009', 'showroom', 'walk_in', 'Kiyoshi set', 280000),
       pg_temp.sp_lead(10, 'Pune', '9000020010', 'showroom', 'phone', 'Kiyoshi two seater', 150000),
       pg_temp.sp_lead(11, 'Mahabaleshwar', '9000020011', 'hospitality', 'exhibition', 'Loungers and sofas for the lawn', 900000),
       pg_temp.sp_lead(12, 'Pune', '9000020012', 'showroom', 'referral', 'Concord sofa', 180000),
       pg_temp.sp_lead(13, 'Pune', '9000020013', 'showroom', 'website', 'Kiyoshi single seaters', 160000),
       pg_temp.sp_lead(15, 'Pune', '9000020015', 'showroom', 'walk_in', 'Kiyoshi set, asking for a bigger discount', 300000) \g /dev/null

-- ═════ 3. Quotes and orders ═══════════════════════════════════════════════════════════════════════════════════════
create function pg_temp.sp_quote(p_n int, p_lines jsonb, p_book boolean default true) returns uuid language plpgsql as $$
declare q uuid; o uuid;
begin
  perform set_config('request.jwt.claim.sub', (select seller from sp_orders where n = p_n)::text, false);
  q := public.os_quote_create((select lead from sp_orders where n = p_n), 'primary', (select id from public.brands where code = 'MS'));
  perform public.os_quote_save(q, jsonb_build_object('lines', p_lines));
  update sp_orders set quote = q where n = p_n;
  if not p_book then return q; end if;
  perform public.os_quote_mark_sent(q);
  o := public.os_order_create_from_quote(q);
  update sp_orders set ord = o where n = p_n;
  return o;
end $$;
\set L_kiy '[{"product_id": "c56989a7-c700-559a-94a1-f1f2f238df68", "qty": 1, "discount_pct": 10}, {"product_id": "e03dc525-b888-5c39-b266-a164a3edf28b", "qty": 2, "discount_pct": 10}, {"product_id": "2ac75344-d137-5a56-8943-fcfc3f753c5d", "qty": 1, "discount_pct": 10}]'
\set L_con '[{"product_id": "c86cf76a-8af2-5bee-86dc-9ee681480b20", "qty": 2, "discount_pct": 8}]'
\set L_mad '[{"product_id": "2b390155-46c1-5ad2-840c-8703df4d7816", "qty": 1, "discount_pct": 5}]'
\set L_one '[{"product_id": "e03dc525-b888-5c39-b266-a164a3edf28b", "qty": 2, "discount_pct": 5}]'
select pg_temp.sp_quote(1, :'L_kiy'::jsonb), pg_temp.sp_quote(2, :'L_con'::jsonb),
  pg_temp.sp_quote(3, '[{"line_kind": "section", "description": "Main dining area"}, {"product_id": "c86cf76a-8af2-5bee-86dc-9ee681480b20", "qty": 4, "discount_pct": 20}, {"description": "Custom wall bench, 4.2 m, rope back, to the architect''s drawing", "unit_mrp": 185000, "qty": 1, "discount_pct": 20}]'::jsonb),
  pg_temp.sp_quote(4, :'L_mad'::jsonb),
  pg_temp.sp_quote(5, '[{"product_id": "4ac6b18a-682e-5bdb-a862-4ee584d14e74", "qty": 6, "discount_pct": 22}]'::jsonb),
  pg_temp.sp_quote(6, :'L_one'::jsonb), pg_temp.sp_quote(7, :'L_con'::jsonb),
  pg_temp.sp_quote(8, '[{"product_id": "2b390155-46c1-5ad2-840c-8703df4d7816", "qty": 1, "discount_pct": 8}, {"product_id": "c86cf76a-8af2-5bee-86dc-9ee681480b20", "qty": 1, "discount_pct": 8}]'::jsonb),
  pg_temp.sp_quote(9, :'L_kiy'::jsonb), pg_temp.sp_quote(10, '[{"product_id": "c56989a7-c700-559a-94a1-f1f2f238df68", "qty": 1, "discount_pct": 5}]'::jsonb),
  pg_temp.sp_quote(11, '[{"product_id": "4ac6b18a-682e-5bdb-a862-4ee584d14e74", "qty": 8, "discount_pct": 25}, {"product_id": "c56989a7-c700-559a-94a1-f1f2f238df68", "qty": 2, "discount_pct": 25}]'::jsonb),
  pg_temp.sp_quote(12, :'L_con'::jsonb), pg_temp.sp_quote(13, :'L_one'::jsonb) \g /dev/null
-- 15: a quote above the salesperson's limit, waiting for the Sales Head
select pg_temp.sp_quote(15, '[{"product_id": "c56989a7-c700-559a-94a1-f1f2f238df68", "qty": 1, "discount_pct": 22}, {"product_id": "e03dc525-b888-5c39-b266-a164a3edf28b", "qty": 2, "discount_pct": 22}]'::jsonb, false) as q15 \gset
select set_config('request.jwt.claim.sub', :'fs1', false) \g /dev/null
select public.os_quote_request_approval(:'q15', 'Customer is comparing with another brand; ready to book today at 22%') \g /dev/null

-- ═════ 4. The four kickoff checks ════════════════════════════════════════════════════════════════════════════════
-- Seller: site details, materials with the customer's approval, signed quote.  Accounts: advance.  Admin: checks the PO.
create function pg_temp.sp_checks(p_n int, p_site jsonb) returns void language plpgsql as $$
declare o uuid := (select ord from sp_orders where n = p_n); s uuid := (select seller from sp_orders where n = p_n);
begin
  perform set_config('request.jwt.claim.sub', s::text, false);
  perform public.os_order_set_site(o, p_site);
  perform public.os_order_materials_save(o, pg_temp.sp_materials(o));
  perform public.os_order_materials_approve(o, 'whatsapp', pg_temp.sp_file('order', o, s, 'material-approval-whatsapp.png'));
  perform public.os_order_submit_po(o, 'signed_quote', pg_temp.sp_file('order', o, s, 'signed-quote.pdf'));
end $$;
create function pg_temp.sp_pay(p_n int, p_share numeric, p_mode text default 'bank') returns void language plpgsql as $$
declare o uuid := (select ord from sp_orders where n = p_n);
begin
  perform set_config('request.jwt.claim.sub', (select uid from sp_people where code = 'accountant')::text, false);
  perform public.os_order_payment_add(o, p_mode, round((select case when p_share = 1 then amount_total else advance_due end
    from public.sales_order_list where id = o)), current_date - case when p_share = 1 then 1 else 20 - p_n end, upper(p_mode) || '-' || (482100 + p_n + case when p_share = 1 then 500 else 0 end)::text,
    null, case when p_share = 1 then 'balance' else 'advance' end);
end $$;
create function pg_temp.sp_verify_po(p_n int) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce((select uid from sp_people where code = 'admin_exec'),
    (select uid from sp_people where code = 'accountant'))::text, false);
  perform public.os_order_verify_po((select ord from sp_orders where n = p_n), true);
end $$;
create function pg_temp.sp_site(p_addr text, p_city text, p_pin text, p_contact text, p_phone text, p_install boolean) returns jsonb language sql as $$
  select jsonb_build_object('site_address', p_addr, 'site_city', p_city, 'site_pincode', p_pin, 'site_contact_name', p_contact,
    'site_contact_phone', p_phone, 'site_ready_date', (current_date + 20)::text, 'site_access', 'Ground floor, easy access',
    'installation_needed', p_install::text) $$;

-- 1: cash advance taken at the showroom, waiting for Accounts; nothing else yet
select set_config('request.jwt.claim.sub', :'fs1', false) \g /dev/null
select ord as o1 from sp_orders where n = 1 \gset
select public.os_order_payment_add(:'o1', 'cash', 100000, current_date, null,
  pg_temp.sp_file('order', :'o1', :'fs1', 'cash-receipt-0412.jpg'), 'advance', 'Paid at the Baner showroom') \g /dev/null

-- 2 to 13: every check done
select pg_temp.sp_checks(2, pg_temp.sp_site('Flat 1102, Sylvan Heights, Baner', 'Pune', '411045', 'Vikas Kulkarni', '9000020002', true)),
       pg_temp.sp_checks(3, pg_temp.sp_site('Lane 6, Kalyani Nagar', 'Pune', '411006', 'Café manager', '9000020003', true)),
       pg_temp.sp_checks(4, pg_temp.sp_site('Bungalow 14, ITI Road, Aundh', 'Pune', '411007', 'Mr Mehta', '9000020004', false)),
       pg_temp.sp_checks(5, pg_temp.sp_site('Candolim Beach Road', 'Goa', '403515', 'Hotel engineer', '9000020005', true)),
       pg_temp.sp_checks(6, pg_temp.sp_site('Plot 22, Tungarli Lake Road', 'Lonavala', '410401', 'Mrs Joshi', '9000020006', false)),
       pg_temp.sp_checks(7, pg_temp.sp_site('College Road', 'Nashik', '422005', 'Mr Deshpande', '9000020007', true)),
       pg_temp.sp_checks(8, pg_temp.sp_site('Flat 604, Kul Nation, Wakad', 'Pune', '411057', 'Mrs Iyer', '9000020008', false)),
       pg_temp.sp_checks(9, pg_temp.sp_site('Shahupuri', 'Satara', '415002', 'Mr Patil', '9000020009', false)),
       pg_temp.sp_checks(10, pg_temp.sp_site('Penthouse 2, EON Waterfront, Kharadi', 'Pune', '411014', 'Mr Rao', '9000020010', false)),
       pg_temp.sp_checks(11, pg_temp.sp_site('Old Mahabaleshwar Road', 'Mahabaleshwar', '412806', 'Resort manager', '9000020011', true)),
       pg_temp.sp_checks(12, pg_temp.sp_site('Lane 4, Viman Nagar', 'Pune', '411014', 'Mrs Banerjee', '9000020012', true)),
       pg_temp.sp_checks(13, pg_temp.sp_site('Blue Ridge, Hinjewadi', 'Pune', '411057', 'Mr Kapoor', '9000020013', false)) \g /dev/null
select pg_temp.sp_pay(n, 0.5) from generate_series(2, 13) n \g /dev/null
select pg_temp.sp_verify_po(n) from generate_series(2, 13) n \g /dev/null

-- 3 to 13 released by Operations (2 stays waiting for release)
select set_config('request.jwt.claim.sub', :'om', false) \g /dev/null
select public.os_order_release(ord) from sp_orders where n between 3 and 13 order by n \g /dev/null

-- ═════ 5. Design: the café's custom bench, drawing sent to the customer ══════════════════════════════════════════
reset role;
select j.id as dj, l.order_line_id as djl from public.design_jobs j join public.design_job_lines l on l.job_id = j.id
where j.order_id = (select ord from sp_orders where n = 3) and l.needs_customer_drawing limit 1 \gset
select coalesce(designer_id, :'pd') as designer from public.design_jobs where id = :'dj' \gset
select pg_temp.sp_file('design_job', :'dj', :'designer', 'courtyard-bench-v1.pdf') as dfile \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'designer', false) \g /dev/null
select public.os_design_output_add(:'dj', :'djl', 'customer_drawing', :'dfile', 'Bench with rope back, two options for the arm') \g /dev/null

-- ═════ 6. Materials lists: checked and locked for 5 to 8; 4 waits for the Production Engineer ═══════════════════
reset role;
select array_agg(b.id) as boms from public.order_boms b where b.is_current and b.order_id in (select ord from sp_orders where n between 5 and 13)
  and exists (select 1 from public.order_bom_lines bl where bl.bom_id = b.id) \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'pe', false) \g /dev/null
select public.os_bom_check(x) from unnest(:'boms'::uuid[]) x \g /dev/null
select public.os_bom_lock_order(ord) from sp_orders where n between 5 and 8 order by n \g /dev/null

-- ═════ 7. Buying: Sunbird's PO waiting for approval; Joshi's wicker delivered and in the quality check ══════
select set_config('request.jwt.claim.sub', :'pm', false) \g /dev/null
select public.os_po_from_requests(array(select id from public.purchase_request_list where status = 'open' and vendor_id is not null
  and order_id = (select ord from sp_orders where n = 5))) as p5 \gset
select public.os_po_submit(x) from unnest(:'p5'::uuid[]) x \g /dev/null
select public.os_po_from_requests(array(select id from public.purchase_request_list where status = 'open' and item_id = :'wkr')) as pw \gset
select public.os_po_save(x, jsonb_build_object('lines', (select jsonb_agg(jsonb_build_object('id', id, 'qty', qty, 'rate', 560))
  from public.purchase_order_line_list where po_id = x))) from unnest(:'pw'::uuid[]) x \g /dev/null
select public.os_po_submit(x) from unnest(:'pw'::uuid[]) x \g /dev/null
select public.os_po_decide(x, true, null) from unnest(:'pw'::uuid[]) x \g /dev/null
select public.os_po_mark_sent(x, 'whatsapp') from unnest(:'pw'::uuid[]) x \g /dev/null
select set_config('request.jwt.claim.sub', :'sk', false) \g /dev/null
select public.os_grn_create(x, jsonb_build_object('challan_ref', 'BRH/1187', 'lines',
  (select jsonb_agg(jsonb_build_object('po_line_id', id, 'qty', qty)) from public.purchase_order_line_list where po_id = x)))
from unnest(:'pw'::uuid[]) x \g /dev/null

-- ═════ 8. Factory floor: Deshpande cutting under way; Iyer's frame failed its check ═══════════════════════════════
reset role;
select c.id as c7 from public.job_cards c where c.order_id = (select ord from sp_orders where n = 7) and c.status = 'ready' order by c.seq limit 1 \gset
select c.id as c8, c.qty as c8q from public.job_cards c where c.order_id = (select ord from sp_orders where n = 8) and c.status = 'ready' order by c.seq limit 1 \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'ls', false) \g /dev/null
select public.os_job_card_record(:'c7', jsonb_build_object('worker_id', :'fw', 'action', 'add', 'minutes', 140, 'pieces', 1, 'note', 'Morning shift')) \g /dev/null
select public.os_job_card_record(:'c8', jsonb_build_object('worker_id', :'fw', 'action', 'add', 'minutes', 95, 'pieces', :'c8q')) \g /dev/null
select set_config('request.jwt.claim.sub', :'qc', false) \g /dev/null
select public.os_qc_inspect(:'c8', jsonb_build_object('qty_checked', 1, 'qty_failed', 1, 'cause', 'Back leg is 5 mm out of line',
  'note', 'Frame rocks on a flat floor')) \g /dev/null

-- ═════ 9. Made before the system: 9 to 13 marked ready by Operations ═════════════════════════════════════════════
select set_config('request.jwt.claim.sub', :'om', false) \g /dev/null
select public.os_order_mark_ready(ord, 'Sample order: made before the system started') from sp_orders where n between 9 and 13 order by n \g /dev/null
-- balances paid for 10 to 13; 9 still owes its balance
select pg_temp.sp_pay(n, 1) from generate_series(10, 13) n \g /dev/null
-- 9: invoice drafted, waiting for Accounts to issue
select set_config('request.jwt.claim.sub', :'acc', false) \g /dev/null
select public.os_invoice_draft(ord) from sp_orders where n = 9 \g /dev/null
-- 10 to 13: packed, invoiced
select set_config('request.jwt.claim.sub', :'lm', false) \g /dev/null
select public.os_order_pack(ord) from sp_orders where n between 10 and 13 order by n \g /dev/null
select set_config('request.jwt.claim.sub', :'acc', false) \g /dev/null
select public.os_invoice_issue(public.os_invoice_draft(ord)) from sp_orders where n between 10 and 13 order by n \g /dev/null
-- 11 to 13: shipped and delivered (10 waits on the dispatch list)
select set_config('request.jwt.claim.sub', :'lm', false) \g /dev/null
select public.os_shipment_book(ord, 'transporter', 'VRL Logistics', 'LR 5582' || n, 'MH12 RT 44' || n, 'Santosh Jadhav', '9000077001', 4500 + n * 100, true)
from sp_orders where n between 11 and 13 order by n \g /dev/null
select public.os_box_scan(s.id, b.code) from public.shipment_list s join public.order_box_list b on b.shipment_id = s.id
where s.order_id in (select ord from sp_orders where n between 11 and 13) \g /dev/null
select public.os_shipment_loaded(s.id) from public.shipment_list s where s.order_id in (select ord from sp_orders where n between 11 and 13) \g /dev/null
select public.os_shipment_delivered(s.id, o.name, 'All boxes received in good shape')
from public.shipment_list s join sp_orders o on o.ord = s.order_id where o.n between 11 and 13 \g /dev/null

-- ═════ 10. Installation: Green Leaf planned for Team Ravi; Banerjee at the site with a problem ═══════════════════
reset role;
select id as i11 from public.installations where order_id = (select ord from sp_orders where n = 11) and status <> 'cancelled' \gset
select id as i12 from public.installations where order_id = (select ord from sp_orders where n = 12) and status <> 'cancelled' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'lm', false) \g /dev/null
select public.os_install_plan(:'i11', :'team', current_date + 2, 'morning', 'Resort wants it done before the weekend') \g /dev/null
select public.os_install_plan(:'i12', :'team', current_date, 'afternoon', null) \g /dev/null
select set_config('request.jwt.claim.sub', :'il', false) \g /dev/null
select public.os_install_act(:'i12', 'arrive', '{}') \g /dev/null
select public.os_install_act(:'i12', 'issue', '{"note": "One sofa arm has a scratch on the coating, seen when unpacking."}') \g /dev/null

-- ═════ 11. After-sales: Kapoor family reports a wobbly chair ══════════════════════════════════════════════════════
select set_config('request.jwt.claim.sub', :'fs2', false) \g /dev/null
select public.os_service_create(jsonb_build_object('order_id', (select ord from sp_orders where n = 13), 'kind', 'defect',
  'title', 'One single seater wobbles', 'description', 'Customer called: the chair near the window rocks slightly.')) \g /dev/null

-- ═════ 12. Dealer order from Casa Decor, waiting for review ══════════════════════════════════════════════════════
\if :{?partner_owner}
select set_config('request.jwt.claim.sub', :'partner_owner', false) \g /dev/null
select public.os_partner_order_save(jsonb_build_object('lines', jsonb_build_array(
  jsonb_build_object('description', 'Kiyoshi two seater for the store display, Agora Sand, Java brown wicker', 'qty', 2),
  jsonb_build_object('description', 'Daybed in Kiyoshi style, 2 m, for a client', 'qty', 1)))) as po_partner \gset
select public.os_partner_order_submit(:'po_partner') \g /dev/null
\endif

reset role;
commit;

select n, name, number, status from sp_orders join public.orders o on o.id = sp_orders.ord order by n;
