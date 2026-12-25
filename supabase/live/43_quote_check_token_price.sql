-- Step 43: the quote check stops a product still priced at ₹1. Run once in the SQL Editor.
begin;
do $guard$ begin if exists (select 1 from supabase_migrations.schema_migrations where version = '20270206100000') then raise exception 'Step already run: 20270206100000_quote_check_token_price.sql is on live. Stop and tell Claude.'; end if; end $guard$;
-- Quote check: red-flag a catalogue product that is still on a token price (₹1 or less), so it can't be sent to a customer
-- at that price (GM, 25 Dec 2026). Services and charges (delivery, discounts) are left out. The limit is the setting
-- sales.token_price_max (default 1). Same check as before otherwise.

create or replace function public.os_quote_check(p_quote uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  q public.quotes; l record; v jsonb := '[]'; n int := 0; tol numeric := public.os_setting_num('sales.size_tolerance_pct', 10);
  k text; c numeric; x numeric; far boolean; changed boolean; r jsonb; fr_l numeric; fr_w numeric; fr_d numeric;
  t_l numeric; t_w numeric; t_d numeric; v_min numeric; v_max numeric; bad boolean; s public.payment_schedules; v_name text;
begin
  select * into q from public.quotes where id = p_quote;
  if q.id is null or not exists (select 1 from public.sales_quote_list where id = p_quote) then raise exception 'Quote not found'; end if;

  for l in select ql.*, pr.dims as cat_dims, pr.top_rule, pr.name as cat_name from public.quote_lines ql
           left join public.products pr on pr.id = ql.product_id
           where ql.quote_id = p_quote order by ql.sort loop
    if l.line_kind <> 'product' then
      if l.line_kind = 'note' and public.os_text_has_terms(l.description) then
        v := v || jsonb_build_object('level', 'stop', 'code', 'terms_in_note', 'item', null,
          'text', 'A note line has payment or other terms typed in. Terms come from the payment terms and the brand terms; remove them from the note.');
      end if;
      continue;
    end if;
    n := n + 1;
    v_name := coalesce(l.cat_name, nullif(l.description, ''), 'item');
    -- sizes typed into the description or the note
    if public.os_text_has_size(l.description) then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_in_text', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the description has a size typed in. Put sizes only in the size boxes, so the customer sees one size.');
    end if;
    if public.os_text_has_size(l.customisation_note) then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_in_note', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the customisation note has a size in it. Change the size boxes instead, so the customer sees one size.');
    end if;
    if public.os_text_has_terms(l.customisation_note) then
      v := v || jsonb_build_object('level', 'stop', 'code', 'terms_in_note', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the customisation note has payment, discount or other terms in it. Use the discount box and the payment terms instead.');
    end if;
    -- a custom item needs a price
    if l.product_id is null and coalesce(l.unit_mrp, 0) <= 0 then
      v := v || jsonb_build_object('level', 'stop', 'code', 'no_price', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): a custom item has no price. Ask Costing for one.');
    end if;
    -- a catalogue product still on a token price (many old products carry ₹1 until a real price is set)
    if l.product_id is not null and coalesce(l.unit_mrp, 0) <= public.os_setting_num('sales.token_price_max', 1)
       and not exists (select 1 from public.products pp join public.product_categories pc on pc.id = pp.category_id
                       where pp.id = l.product_id and pc.name = 'Services and charges') then
      v := v || jsonb_build_object('level', 'stop', 'code', 'token_price', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the price is only ₹' || trim(to_char(coalesce(l.unit_mrp, 0), 'FM999990.##')) ||
                '. This product has no real price yet. Ask Costing for the price, then type it in.');
    end if;
    -- size changed from the catalogue
    far := false; changed := false;
    if l.cat_dims is not null then
      foreach k in array array['l', 'w', 'h', 'sh', 'bh', 'dia'] loop
        c := public.os_num(l.cat_dims->>k); x := public.os_num(l.dims->>k);
        if c is not null and c > 0 and x is not null and x <> c then
          changed := true;
          if abs(x - c) / c * 100 > tol then far := true; end if;
        end if;
      end loop;
    end if;
    if far and l.cost_sheet_id is null then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_costing', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the size is more than ' || tol || '% away from the catalogue. Ask Costing for the price of this size first.');
    end if;
    if changed and nullif(btrim(l.dims->>'why'), '') is null then
      v := v || jsonb_build_object('level', 'stop', 'code', 'size_reason', 'item', n,
        'text', 'Item ' || n || ' (' || v_name || '): the size is changed from the catalogue. Say why (fits the space, customer asked…).');
    end if;
    -- glass / stone top against the frame
    r := l.top_rule;
    if r is not null and r ? 'fit' then
      v_min := coalesce((r->>'min_mm')::numeric, 0); v_max := coalesce((r->>'max_mm')::numeric, v_min);
      fr_d := coalesce(public.os_num(l.dims->>'dia'), public.os_num(l.cat_dims->>'dia'));
      fr_l := coalesce(public.os_num(l.dims->>'l'), public.os_num(l.cat_dims->>'l'));
      fr_w := coalesce(public.os_num(l.dims->>'w'), public.os_num(l.cat_dims->>'w'));
      t_d := public.os_num(l.dims->>'top_dia'); t_l := public.os_num(l.dims->>'top_l'); t_w := public.os_num(l.dims->>'top_w');
      if (fr_d is not null and t_d is null) or (fr_d is null and (t_l is null or (fr_w is not null and t_w is null))) then
        v := v || jsonb_build_object('level', 'stop', 'code', 'top_missing', 'item', n,
          'text', 'Item ' || n || ' (' || v_name || '): enter the ' || coalesce(r->>'material', 'glass') || ' top size.');
      else
        bad := false;
        if fr_d is not null then
          bad := public.os_top_side_bad(r->>'fit', (t_d - fr_d) / 2, v_min, v_max);
        else
          bad := (fr_l is not null and public.os_top_side_bad(r->>'fit', (t_l - fr_l) / 2, v_min, v_max))
              or (fr_w is not null and t_w is not null and public.os_top_side_bad(r->>'fit', (t_w - fr_w) / 2, v_min, v_max));
        end if;
        if bad then
          v := v || jsonb_build_object('level', 'stop', 'code', 'top_fit', 'item', n,
            'text', 'Item ' || n || ' (' || v_name || '): the ' || coalesce(r->>'material', 'glass') || ' top does not fit the frame. For this product the top is ' ||
              case r->>'fit' when 'overhang' then v_min || '–' || v_max || ' mm bigger than the frame on each side'
                             when 'inset' then v_min || '–' || v_max || ' mm smaller than the frame on each side'
                             else 'the same size as the frame' end || '.');
        end if;
      end if;
    end if;
  end loop;

  if public.os_text_has_terms(q.notes) then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_in_note', 'item', null,
      'text', 'The note to the customer has payment or other terms typed in. Terms come from the payment terms and the brand terms; remove them from the note.');
  end if;
  if public.os_text_has_size(q.notes) then
    v := v || jsonb_build_object('level', 'stop', 'code', 'size_in_note', 'item', null,
      'text', 'The note to the customer has a size in it. Put sizes only in the size boxes of the item.');
  end if;

  -- payment terms
  select * into s from public.payment_schedules where code = q.payment_schedule;
  if s.code is null then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_missing', 'item', null, 'text', 'Pick the payment terms.');
  elsif coalesce(q.advance_pct, -1) <> public.os_schedule_advance(s.code) then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_mismatch', 'item', null,
      'text', 'The booking advance does not match the payment terms. Pick the payment terms again.');
  elsif q.terms_status = 'needed' then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_approval', 'item', null,
      'text', '"' || s.name || '" is not usual for this segment. Ask the Sales Head to approve it, or pick the usual terms.');
  elsif q.terms_status = 'pending' then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_pending', 'item', null, 'text', 'Waiting for the Sales Head to approve the payment terms.');
  elsif q.terms_status = 'rejected' then
    v := v || jsonb_build_object('level', 'stop', 'code', 'terms_rejected', 'item', null,
      'text', 'The payment terms were declined' || coalesce(': ' || q.terms_decision_note, '') || '. Pick other terms.');
  end if;
  return v;
end;
$$;
revoke all on function public.os_quote_check(uuid), public.os_quote_guard(uuid), public.os_quote_terms_set(uuid, text),
  public.os_quote_terms_ask(uuid, text), public.os_quote_terms_withdraw(uuid), public.os_quote_terms_decide(uuid, boolean, text),
  public.os_my_terms_approvals(), public.os_quote_checks_ack(uuid, jsonb), public.os_quote_spec_record(uuid, jsonb),
  public.os_quote_terms_can_decide(uuid), public.os_quote_spec_hash(uuid), public.os_quote_spec_needed(uuid), public.os_quote_spec_ok(uuid)
  from public, anon;
grant execute on function public.os_quote_check(uuid), public.os_quote_guard(uuid), public.os_quote_terms_set(uuid, text),
  public.os_quote_terms_ask(uuid, text), public.os_quote_terms_withdraw(uuid), public.os_quote_terms_decide(uuid, boolean, text),
  public.os_my_terms_approvals(), public.os_quote_checks_ack(uuid, jsonb), public.os_quote_spec_record(uuid, jsonb)
  to authenticated;
revoke all on function public.os_share_view(text), public.os_approval_answer(text, jsonb) from public, anon, authenticated;

-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
-- 8. Changes stay on the quote. Sizes, notes, pictures and prices from Costing belong to the quote line only;
--    nothing here ever changes the product. Revisions and copies of a quote carry them over in full,
--    including the link to the Costing price (catalogue items with a changed size too).
-- ═══════════════════════════════════════════════════════════════════════════════════════════════════════
create or replace function public.os_quote_lines_keep_cost()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- A revision (os_quote_derive) copies lines without the Costing link: take it from the line it copied
  if new.cost_sheet_id is null and new.line_kind = 'product' and new.unit_mrp is not null then
    select l.cost_sheet_id, l.costing_request_id into new.cost_sheet_id, new.costing_request_id
    from public.quote_lines l
    join public.quotes q on q.id = new.quote_id and l.quote_id = q.parent_quote_id
    where l.cost_sheet_id is not null and l.product_id is not distinct from new.product_id
      and l.description is not distinct from new.description and l.unit_mrp = new.unit_mrp and l.dims = new.dims
    order by l.sort limit 1;
  end if;
  return new;
end;
$$;


insert into supabase_migrations.schema_migrations (version, name) values ('20270206100000', 'quote_check_token_price');
commit;
select count(*) as products_still_at_token_price from public.products p left join public.product_categories c on c.id = p.category_id
 where p.status = 'active' and coalesce(p.mrp, 0) <= 1 and coalesce(c.name, '') <> 'Services and charges';
