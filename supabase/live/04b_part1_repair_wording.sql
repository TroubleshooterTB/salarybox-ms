-- Plain words in messages people read (user request, 21 Dec 2026).
-- Text-only change: swaps exact phrases in error messages, notification
-- titles, timeline entries, task templates and setting descriptions.
-- No logic, table or column changes. Code names stay as they are.

drop table if exists public.os_tmp_plain_phrases;
create table public.os_tmp_plain_phrases (ord int, old text, new text);

-- Phrases as they appear inside SQL string literals (quotes doubled).
insert into os_tmp_plain_phrases values
 (1,  'This order is not waiting for kickoff', 'This order is not waiting for its start-up checks'),
 (2,  'This order has a design job: its BOMs lock when the Design Lead freezes the design', 'This order has a design job: its materials lists lock when the Design Lead signs off the final design'),
 (3,  'This order has no BOMs', 'This order has no materials lists'),
 (4,  'This is an old version of the BOM', 'This is an old version of the materials list'),
 (5,  'This design is already frozen', 'This design is already signed off'),
 (6,  'This BOM is locked. Changes go through', 'This materials list is locked. Changes go through'),
 (7,  'The design is frozen', 'The final design is signed off'),
 (8,  'Say why the BOM is reopened', 'Say why the materials list is reopened'),
 (9,  'Ready for kickoff · ', 'Ready to start · '),
 (10, 'can lock BOMs', 'can lock materials lists'),
 (11, 'can change BOMs', 'can change materials lists'),
 (12, 'can reopen a locked BOM', 'can reopen a locked materials list'),
 (13, 'Only the Design Lead can freeze a design', 'Only the Design Lead can sign off the final design'),
 (14, 'can edit route templates', 'can edit making-step templates'),
 (15, 'Not ready to freeze: %', 'Not ready for the final design sign-off: %'),
 (16, 'Materials and routes are final', 'Materials lists and making steps are final'),
 (17, 'Material sets updated', 'Finish choices updated'),
 (18, 'Material sets for "%" add up to', 'Finish choices for "%" add up to'),
 (19, 'prototype''''s BOM and route', 'prototype''''s materials list and making steps'),
 (20, 'Everything this order needs is reserved in the store', 'Everything this order needs is kept aside in the store'),
 (21, 'Each material set needs a quantity', 'Each finish choice needs a quantity'),
 (22, 'Design job not found or frozen', 'Design job not found or already signed off'),
 (23, 'Design frozen; drawings locked for production', 'Final design signed off; drawings locked for production'),
 (24, 'Design frozen · ', 'Final design signed off · '),
 (25, 'Check every BOM first', 'Check every materials list first'),
 (26, 'Check BOM and route', 'Check materials list and making steps'),
 (27, 'BOMs locked · ', 'Materials lists locked · '),
 (28, 'BOM reopened · ', 'Materials list reopened · '),
 (29, 'BOM reopened: ', 'Materials list reopened: '),
 (30, 'BOM checked: ', 'Materials list checked: '),
 (31, 'BOM not found', 'Materials list not found'),
 (32, 'All materials reserved in the store', 'All materials kept aside in the store'),
 (33, 'All four kickoff checks are green', 'All four start-up checks are done'),
 (34, 'All BOMs checked', 'All materials lists checked'),
 (35, 'Add the route steps before checking', 'Add the making steps before checking'),
 (36, ': BOM not checked by the Production Engineer', ': materials list not checked by the Production Engineer'),
 (37, 'line(s) still need material sets for every piece', 'item(s) still need a finish choice for every piece'),
 (38, 'kickoff check(s) are still open. Only the GM or MD can release with checks open.', 'start-up check(s) are still open. Only the GM or MD can start the order before all checks are done.'),
 (39, ''' kickoff task''', ''' start-up task'''),
 (40, ''' after design freeze''', ''' after the final design sign-off'''),
 (41, ''' BOM(s) reopened for an approved change''', ''' materials list(s) reopened for an approved change'''),
 (42, ''' BOM'' || case', ''' materials list'' || case'),
 (43, 'Check materials and raise purchase requests', 'Check materials and list what to buy'),
 (44, '''Set '' || x.sort || '' of '' || (select count(*) from pg_temp.bom_sets)',
      '''Finish choice '' || x.sort || '' — '' || trim_scale(x.qty) || case when x.qty = 1 then '' piece'' else '' pieces'' end'),
 (45, 'Material sets cover ', 'Finish choices cover ');

do $$
declare
  f record; v record; ph record; d text; d0 text; opts text;
begin
  -- Functions: re-create only those whose text changed.
  for f in
    select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname like 'os\_%' and p.prokind = 'f'
  loop
    d0 := pg_get_functiondef(f.oid); d := d0;
    for ph in select * from os_tmp_plain_phrases order by ord loop d := replace(d, ph.old, ph.new); end loop;
    if d <> d0 then execute d; end if;
  end loop;

  -- Views that match task titles by text: same columns, same options.
  for v in
    select c.oid, c.relname, c.reloptions from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'v'
  loop
    d0 := pg_get_viewdef(v.oid); d := d0;
    for ph in select * from os_tmp_plain_phrases where ord in (26, 43) loop d := replace(d, ph.old, ph.new); end loop;
    if d <> d0 then
      opts := case when v.reloptions is null then '' else ' with (' || array_to_string(v.reloptions, ', ') || ')' end;
      execute format('create or replace view public.%I%s as %s', v.relname, opts, d);
    end if;
  end loop;
end $$;

-- Finish-choice labels already saved on materials lists ("Set 1 of 2" -> "Finish choice 1 — 3 pieces").
update public.order_bom_lines
set set_label = 'Finish choice ' || (regexp_match(set_label, '^Set (\d+) of \d+$'))[1] || ' — '
  || trim_scale(set_qty) || case when set_qty = 1 then ' piece' else ' pieces' end
where set_label ~ '^Set \d+ of \d+$' and set_qty is not null;

-- Task names on existing orders and in the templates.
update public.order_tasks set title = 'Check materials list and making steps' where title = 'Check BOM and route';
update public.order_tasks set title = 'Check materials and list what to buy' where title = 'Check materials and raise purchase requests';
update public.order_tasks set title = 'Plan production from the signed-off design' where title = 'Plan production from the frozen design';
update public.order_tasks set title = 'Start-up meeting with design, purchase, production and logistics' where title = 'Kickoff meeting with design, purchase, production and logistics';

update public.kickoff_task_templates set title = 'Check materials list and making steps',
  description = 'Check each item''s materials list (quantities and shades) and its making steps; fix what the draft could not fill.'
  where title = 'Check BOM and route';
update public.kickoff_task_templates set title = 'Check materials and list what to buy',
  description = 'Fabric, wicker/rope, aluminium, mild steel, foam and bought-in items for this order. One shade batch per colour, by our shade code.'
  where title = 'Check materials and raise purchase requests';
update public.kickoff_task_templates set title = 'Plan production from the signed-off design',
  description = 'The final design is signed off: plan the factory work and outside work from the approved technical drawings.'
  where title = 'Plan production from the frozen design';
update public.kickoff_task_templates set title = 'Start-up meeting with design, purchase, production and logistics',
  description = 'Project orders only. Agree the plan, delivery batches and dates; note action items on the order.'
  where title = 'Kickoff meeting with design, purchase, production and logistics';

-- Notification names people see in Studio and in their alerts.
update public.notification_events set name = v.name, description = v.description
from (values
  ('orders.po_to_verify', 'Customer''s purchase order to verify', 'The customer''s purchase order (PO) or signed quote was uploaded'),
  ('orders.po_decided', 'Customer''s purchase order checked', 'Admin or Accounts verified or declined the customer''s purchase order'),
  ('orders.ready_for_kickoff', 'Ready to start', 'All four start-up checks are done'),
  ('orders.task_assigned', 'Order start-up task for you', 'An order that has started needs something from your department'),
  ('orders.task_overdue', 'Start-up task overdue', 'A start-up task passed its due date'),
  ('design.frozen', 'Final design signed off', 'The order''s final design is signed off and moves to production planning'),
  ('costing.price_change', 'Price change scheduled', 'A product''s printed price (MRP) changes on its effective date'),
  ('bom.no_sheet', 'Item without a cost sheet', 'A materials list could not be drafted: the item has no cost sheet'),
  ('bom.locked', 'Materials lists locked', 'An order''s materials lists are locked; purchase and production can plan'),
  ('bom.reopened', 'Materials list reopened', 'An approved change reopened a locked materials list'),
  ('purchase.po_to_approve', 'Purchase order to approve', 'A purchase order (PO) waits for approval'),
  ('purchase.po_decided', 'Purchase order approved or sent back', 'Your purchase order was approved or sent back'),
  ('purchase.po_late', 'Purchase order late', 'A purchase order is past its due date'),
  ('stock.received', 'Delivery received', 'A delivery came in against a purchase order and waits for the quality check'),
  ('stock.qc_failed', 'Goods failed the quality check', 'Part of a delivery failed the quality check'),
  ('stock.materials_ready', 'Materials ready for an order', 'Everything an order needs is kept aside in the store')
) as v(key, name, description)
where notification_events.key = v.key;

update public.os_settings set description = 'Create start-up tasks for each department when an order starts' where key = 'kickoff.auto_tasks';
update public.os_settings set description = 'Role templates that edit, check and lock materials lists, making steps, work centres and making-step templates' where key = 'production.bom_roles';
update public.os_settings set description = 'Days after the materials list is locked that a material is needed when the making steps say nothing' where key = 'purchase.need_by_default_days';

-- Work centre shown on every materials list.
update public.work_centres set name = 'Quality check' where code = 'qc' and name = 'QC';

drop table if exists public.os_tmp_plain_phrases;

