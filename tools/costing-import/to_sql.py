#!/usr/bin/env python3
"""Turn a costing bundle (made by extract.py) into one guarded SQL step that the GM runs on live.

  python3 -I tools/costing-import/to_sql.py --bundle <scratch>/bundle --tag GS1 --out supabase/live/57b_….sql

Materials become the cost accountant's six groups with named grades: every rate used on at least --min-uses lines is a
grade ("Fabric · ₹1,350/m", renamed later to e.g. "Agora"); rarer rates become one-off "own rate" grades. A weight with
no rate in the sheet becomes an own rate of ₹0 so the costing shows the gap, exactly like the sheet. The sheets load as
approved (Pepperfry rows as drafts) under legacy refs '<tag>!…'; costings loaded from an earlier copy of the workbook
are marked superseded (kept, still readable), and the old per-rate materials are hidden from pickers.
The bundle holds costs: keep it and the output out of git unless the GM asks for the step file.
"""
import argparse
import collections
import json
import os

GROUP = {'AL': 'al', 'MS': 'ms', 'SS': 'ss', 'WKR': 'wicker', 'ROPE': 'rope', 'FAB': 'fabric'}
LABEL = {'al': ('Aluminium', 'metal', 'kg', 10), 'ms': ('Mild steel', 'metal', 'kg', 10), 'ss': ('Stainless steel', 'metal', 'kg', 10),
         'wicker': ('Wicker', 'weave', 'kg', 10), 'rope': ('Rope', 'weave', 'kg', 10), 'fabric': ('Fabric', 'fabric', 'm', 0)}


def numeric(v, notes, label):
    """A number from a reference cell; text there (a note such as "IN 1.5MM PIPE") is kept as a note instead."""
    if v is None or isinstance(v, (int, float)):
        return v
    try:
        return float(str(v).replace(',', ''))
    except ValueError:
        notes.append(f'{label} in the sheet: {v}')
        return None


def money(r):
    return f'{r:,.2f}'.rstrip('0').rstrip('.')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--bundle', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--tag', default='GS1')
    ap.add_argument('--step', default='57b')
    ap.add_argument('--min-uses', type=int, default=5)
    a = ap.parse_args()
    b = json.load(open(os.path.join(a.bundle, 'bundle.json')))
    rate_of = {r['material_code']: r['rate'] for r in b['rates']}
    mat = {m['code']: m for m in b['materials']}
    uses = collections.Counter(l['material_code'] for s in b['sheets'] for l in s['lines'] if l['line_type'] == 'material')

    # old per-rate material code -> new grade code
    new_mats, remap = {}, {}
    for code, m in mat.items():
        g = GROUP[code.split('-')[1]]
        label, kind, unit, wst = LABEL[g]
        rate = rate_of.get(code)
        if rate is None:
            nc, name, one_off, rate = f'OWN-{g.upper()}-NORATE', f'{label} · rate missing in the sheet', True, 0
        elif uses[code] >= a.min_uses:
            nc, name, one_off = f'GR-{g.upper()}-{money(rate).replace(",", "").replace(".", "_")}', f'{label} · ₹{money(rate)}/{unit}', False
        else:
            nc, name, one_off = f'OWN-{g.upper()}-{money(rate).replace(",", "").replace(".", "_")}', f'{label} · own rate ₹{money(rate)}/{unit}', True
        remap[code] = nc
        new_mats[nc] = {'code': nc, 'name': name, 'kind': kind, 'unit': unit, 'wastage_pct': wst, 'cost_group': g,
                        'is_one_off': one_off, 'rate': rate}

    sheets = []
    for s in b['sheets']:
        lines = []
        for l in s['lines']:
            if l['line_type'] == 'material':
                lines.append({'sort': l['sort'], 't': 'material', 'm': remap[l['material_code']], 'qty': l['qty'], 'w': l['wastage_pct']})
            else:
                lines.append({'sort': l['sort'], 't': 'fixed', 'h': l['head_code'], 'amount': l['amount']})
        if any(remap[l['material_code']].endswith('NORATE') for l in s['lines'] if l['line_type'] == 'material'):
            s['issues'].append('A weight in the sheet has no rate: the line is costed at ₹0 until a grade is picked')
        iss = list(s['issues'])
        nums = {k: numeric(s[k], iss, lab) for k, lab in (('excel_total', 'Total'), ('excel_grand_total', 'Grand total'),
                ('excel_price', 'Price'), ('zoho_cost', 'Zoho cost column'), ('suggested_price_ref', 'Suggested price column'))}
        sheets.append({'ref': f'{a.tag}!{s["legacy_ref"]}', 'name': s['name'], 'type': s['type_label'], 'size': s['size_label'],
                       'pg': s['price_group'], 'status': s.get('status') or 'approved', 'notes': '; '.join(iss) or None,
                       'xt': nums['excel_total'], 'xg': nums['excel_grand_total'], 'xp': nums['excel_price'], 'zoho': nums['zoho_cost'],
                       'sug': nums['suggested_price_ref'], 'lines': lines})

    J = lambda x: json.dumps(x, ensure_ascii=False).replace("'", "''")
    grades = sum(1 for m in new_mats.values() if not m['is_one_off'])
    with open(a.out, 'w') as f:
        f.write(f"-- Step {a.step}: load Nikhil's current costing sheet (Google Sheet) into Costing: {len(sheets)} costings, "
                f"{grades} material grades in six groups (aluminium, MS, SS, wicker, rope, fabric) and "
                f"{len(new_mats) - grades} one-off rates. Costings from the older copy are kept but marked superseded. Run once.\n")
        # One statement: the live SQL editor does not keep temporary tables between statements, so all data sits in
        # variables of a single block, which runs whole or not at all.
        f.write('begin;\n')
        f.write("do $load$\ndeclare\n")
        f.write(f"  vm jsonb := '{J(list(new_mats.values()))}'::jsonb;\n")
        f.write(f"  vs jsonb := '{J(sheets)}'::jsonb;\n")
        f.write(f"  vg jsonb := '{J(b.get('multipliers', []))}'::jsonb;\n")
        f.write("begin\n")
        f.write(f"if exists (select 1 from public.cost_sheets where legacy_ref like '{a.tag}!%') then "
                f"raise exception 'Step already run: this costing sheet is already loaded. Stop and tell Claude.'; end if;\n"
                f"if not exists (select 1 from information_schema.columns where table_name = 'cost_materials' and column_name = 'cost_group') then "
                f"raise exception 'Run step 57 first.'; end if;\n\n")
        f.write(f"""-- price groups for rows the sheet prices at another multiplier
insert into public.cost_multipliers (price_group, multiplier, note)
select g->>'price_group', (g->>'multiplier')::numeric, 'Rows of the cost sheet priced at x' || (g->>'multiplier')
from jsonb_array_elements(vg) g
where not exists (select 1 from public.cost_multipliers m where m.price_group = g->>'price_group');

-- grades and one-off rates
insert into public.cost_materials (code, name, kind, unit, wastage_pct, cost_group, is_one_off, notes)
select code, name, kind, unit, wastage_pct, cost_group, is_one_off,
       case when is_one_off then 'A one-off rate from the cost sheet.' else 'Costing grade from the cost sheet: rename it (e.g. Agora, Rehau).' end
from jsonb_to_recordset(vm) as x(code text, name text, kind text, unit text, wastage_pct numeric, cost_group text, is_one_off boolean, rate numeric) on conflict (code) do update set cost_group = excluded.cost_group, is_one_off = excluded.is_one_off, is_active = true;
insert into public.cost_rates (material_id, rate, effective_from, status, note, decided_at, decision_note, applied_at, legacy_ref)
select m.id, x.rate, current_date, 'approved', 'Rate used in the cost sheet', now(), 'Imported baseline', now(), '{a.tag}:' || x.code
from jsonb_to_recordset(vm) as x(code text, name text, kind text, unit text, wastage_pct numeric, cost_group text, is_one_off boolean, rate numeric) join public.cost_materials m on m.code = x.code
where not exists (select 1 from public.cost_rates r where r.material_id = m.id and r.status = 'approved');
-- the old one-material-per-rate list is hidden from pickers (kept on the costings that use it)
update public.cost_materials set is_active = false where code like 'XL-%' and is_active;

-- costings from an earlier copy of the workbook stay readable but are no longer the reference
update public.cost_sheets set status = 'superseded'
where source = 'excel' and status in ('approved', 'draft') and coalesce(legacy_ref, '') not like '{a.tag}!%';

insert into public.cost_sheets (legacy_ref, kind, source, status, version, name, type_label, size_label, brand_id, price_group,
                                notes, excel_total, excel_grand_total, excel_price, zoho_cost, suggested_price_ref, approved_at)
select ref, 'standard', 'excel', status, 1, name, type, size, (select id from public.brands where code = 'MS'), pg,
       notes, xt, xg, xp, zoho, sug, case when status = 'approved' then now() end
from jsonb_to_recordset(vs) as x(ref text, name text, type text, size text, pg text, status text, notes text, xt numeric, xg numeric, xp numeric, zoho numeric, sug numeric, lines jsonb);
insert into public.cost_sheet_lines (sheet_id, sort, line_type, material_id, qty, wastage_pct, head_code, amount)
select cs.id, (l->>'sort')::int, l->>'t', m.id,
       case when l->>'t' = 'material' then (l->>'qty')::numeric end, nullif(l->>'w', '')::numeric,
       case when l->>'t' = 'fixed' then l->>'h' end, case when l->>'t' = 'fixed' then (l->>'amount')::numeric end
from jsonb_to_recordset(vs) as x(ref text, name text, type text, size text, pg text, status text, notes text, xt numeric, xg numeric, xp numeric, zoho numeric, sug numeric, lines jsonb) join public.cost_sheets cs on cs.legacy_ref = x.ref
cross join jsonb_array_elements(x.lines) l
left join public.cost_materials m on m.code = l->>'m';

perform public.os_costing_import_finish();
end $load$;
commit;
select (select count(*) from public.cost_sheets where legacy_ref like '{a.tag}!%') as costings_loaded,
       (select count(*) from public.cost_sheets where legacy_ref like '{a.tag}!%' and status = 'approved') as approved,
       (select count(*) from public.cost_materials where cost_group is not null and not is_one_off and is_active) as grades,
       (select count(*) from public.cost_sheet_lines l join public.cost_sheets s on s.id = l.sheet_id where s.legacy_ref like '{a.tag}!%') as lines;
""")
    print(f'sheets {len(sheets)}  grades {grades}  one-off rates {len(new_mats) - grades}  -> {a.out}')


if __name__ == '__main__':
    main()
