#!/usr/bin/env python3
"""Read Cost_sheet_MS.xlsx and write a costing import bundle (JSON + photos) for load.py.

* Reads only the input columns (weights, rates, metres, fixed amounts). Totals are recomputed on the server from
  these inputs; the Excel totals are kept beside them as reference so the review list can show where they differ.
* Rows without any cost (the empty formula template rows) are skipped.
* Each distinct (material column, rate) pair becomes one rate-master material with an approved rate, e.g.
  "Aluminium @ 375/kg". The Cost Accountant can rename or merge them later.
* The bundle holds costs. Keep it in the session scratch area: never commit it.

Usage:
  python3 -I tools/costing-import/extract.py --xlsx /path/Cost_sheet_MS.xlsx --out /scratch/costing-bundle
"""
import argparse
import hashlib
import io
import json
import os
import re
import sys
from collections import Counter

import openpyxl

try:
    from PIL import Image
except ImportError:  # photos are optional
    Image = None

SHEETS = [
    # sheet name, price group (None = brand/category multiplier), short tag for legacy refs.
    # Columns are found from the header row by name, so a sheet whose columns moved still reads right.
    ('MASTER COST SHEET', None, 'MASTER'),
    ('Sheet1', 'alu_framing', 'SHEET1'),
]
# weighed materials: header prefix of the weight column; wastage, total weight, rate and cost follow it in order
WEIGHED = [('AL', 'AL'), ('MS', 'MS'), ('SS', 'SS'), ('WKR', 'WKR'), ('ROPE', 'ROPE')]
MAT_INFO = {
    'AL': ('Aluminium', 'metal', 'kg', 10),
    'MS': ('Mild steel', 'metal', 'kg', 10),
    'SS': ('Stainless steel', 'metal', 'kg', 10),
    'WKR': ('Wicker', 'weave', 'kg', 10),
    'ROPE': ('Rope', 'weave', 'kg', 10),
    'FAB': ('Fabric', 'fabric', 'm', 0),
}
FIXED = [  # header pattern -> cost head (first match wins)
    (r'^cushion cost', 'cushion'), (r'^interlock', 'interlock'), (r'^powder coating', 'powder_coating'),
    (r'^paint$', 'paint'), (r'^polish$', 'polish'), (r'^wood work', 'wood_work'), (r'^hardware', 'hardware'),
    (r'^glass$', 'glass'), (r'^stone$', 'stone'), (r'^labou?r fabrication', 'labour_fabrication'),
    (r'^labou?r (wicker|rope)', 'labour_weaving'), (r'^special labou?r', 'labour_special'),
    (r'^accessory loading', 'accessory_loading'), (r'^special accessories ?/', 'special_hardware'),
    (r'^special accessories$', 'special_accessories'), (r'^plant ?& ?machinery mainten', 'plant_maintenance'),
    (r'^plant and machinery depre', 'depreciation'),
]


def find_layout(ws):
    """Find the header row (first row whose first cells say PRODUCT ... TYPE) and map every column we read."""
    for hr in range(1, 6):
        heads = {}
        for c in ws[hr]:
            if c.value is not None:
                heads.setdefault(re.sub(r'\s+', ' ', str(c.value)).strip().lower(), []).append(c.column)
        if 'product' in heads and 'type' in heads:
            break
    else:
        sys.exit(f'{ws.title}: no header row with PRODUCT and TYPE')

    def col(pattern, first=True):
        hits = sorted(ci for h, cs in heads.items() if re.search(pattern, h) for ci in cs)
        return (hits[0] if first else hits) if hits else None

    lay = {'header_row': hr, 'name': col(r'^product$'), 'type': col(r'^type$'), 'size': col(r'^size$'),
           'total': col(r'^total$'), 'grand_total': col(r'^grand total'), 'price': col(r'^price as per formula'),
           'zoho': col(r'^existing cost according'), 'suggested': col(r'^su[gj]+ested price'), 'materials': [],
           'fixed': []}
    for prefix, key in WEIGHED:
        ws_ = col(rf'^{prefix.lower()} (wgt|wt)$', first=False) or []
        if not ws_:   # weight column left without a heading: it sits just before the wastage column
            ws_ = [c - 1 for c in (col(rf'^{prefix.lower()} wstg$', first=False) or [])]
        for w in ws_:
            lay['materials'].append((w, w + 1, w + 3, w + 4, key))   # weight, wastage, rate, cost
    fq = col(r'^fabric qty')
    if fq:
        lay['materials'].append((fq, None, fq + 1, fq + 2, 'FAB'))
    used = set()
    for h, cs in heads.items():
        head = next((code for pat, code in FIXED if re.search(pat, h)), None)
        if head:
            for ci in cs:
                if ci < (lay['total'] or 10 ** 6) and ci not in used:
                    lay['fixed'].append((ci, head))
                    used.add(ci)
    lay['fixed'].sort()
    missing = [k for k in ('name', 'type', 'total', 'grand_total') if not lay[k]]
    if missing or len(lay['materials']) < 6 or len(lay['fixed']) < 15:
        sys.exit(f'{ws.title}: header not recognised (missing {missing}, {len(lay["materials"])} material groups, '
                 f'{len(lay["fixed"])} cost heads)')
    return lay


FACTORY_PCT, TRANSPORT_PCT, GST_PCT = 8, 1.5, 18

# Cleaned type names: first matching pattern wins. Size details stay in the size label.
TYPE_RULES = [
    (r'swing\s*stand|stand\s*(for)?\s*\(?2\s*seater\s*swing|stand\s*\n?\(2 seater', 'Swing stand'),
    (r'(1|one|single)\s*seater\s*swing|single seater swing', 'Single seater swing'),
    (r'(2|two)\s*seater\s*(reversible\s*)?swing|2\s*seater\s*ing|swing', 'Two seater swing'),
    (r'day\s*bed', 'Day bed'),
    (r'lounger', 'Lounger'),
    (r'bar\s*chair', 'Bar chair'),
    (r'bar\s*table', 'Bar table'),
    (r'din+ing\s*chair', 'Dining chair'),
    (r'din+ing\s*table', 'Dining table'),
    (r'(centre|center)\s*table|coffee\s*table', 'Centre table'),
    (r'side\s*table', 'Side table'),
    (r'coffee\s*chair', 'Coffee chair'),
    (r'accent\s*chair', 'Accent chair'),
    (r'rocking', 'Rocking chair'),
    (r'relax', 'Relax chair'),
    (r'stackable', 'Stackable chair'),
    (r'ottoman', 'Ottoman'),
    (r'pouf+e|puffy', 'Pouffe'),
    (r'bench', 'Bench'),
    (r'\bbed\b', 'Bed'),
    (r'light', 'Light'),
    (r'gazebo', 'Gazebo'),
    (r'(1|one|0ne|single)\s*seater', 'Single seater'),
    (r'(2|two)\s*seater', 'Two seater'),
    (r'(3|three)\s*sea[et]+r', 'Three seater'),
    (r'4\s*seater', 'Four seater'),
    (r'\bl-?\s*7', 'L-7 sectional'),
]


def num(v):
    if v is None or isinstance(v, bool):
        return None
    if isinstance(v, (int, float)):
        return float(v)
    try:
        return float(str(v).replace(',', '').strip())
    except ValueError:
        return None


def clean_text(v):
    if v is None:
        return None
    s = re.sub(r'\s+', ' ', str(v)).strip()
    return s or None


def clean_type(raw):
    if not raw:
        return None, None
    low = raw.lower().replace('\n', ' ')
    for pat, label in TYPE_RULES:
        if re.search(pat, low):
            return label, raw
    return raw[:1].upper() + raw[1:], raw


def rate_label(v):
    return ('%g' % v) if v is not None else None


def material_code(key, rate):
    return f'XL-{key}-{rate_label(rate).replace(".", "_")}' if rate is not None else f'XL-{key}-NORATE'


def row_multipliers(xlsx, layouts):
    """The multiplier each row's price formula uses (=SUM(GRAND*3.8+TRANSPORT)), read from the formulas."""
    wbf = openpyxl.load_workbook(xlsx, read_only=True)
    out = {}
    for sheet_name, lay in layouts.items():
        if not lay['price']:
            continue
        ws = wbf[sheet_name]
        for row in ws.iter_rows(min_row=lay['header_row'] + 1, min_col=lay['price'], max_col=lay['price']):
            v = row[0].value
            m = re.search(r'\*\s*([0-9]+(?:\.[0-9]+)?)\s*\+', v) if isinstance(v, str) else None
            if m:
                out[(sheet_name, row[0].row)] = float(m.group(1))
    return out


def group_for(mult, sheet_group):
    """Price group for a row: the sheet's own group or the brand rule when the multiplier is the usual one,
    otherwise a group named after the multiplier (made by load.py with that multiplier)."""
    usual = 2.8 if sheet_group == 'alu_framing' else 3.8
    if mult is None or abs(mult - usual) < 1e-9:
        return sheet_group
    return 'excel_x' + ('%g' % mult).replace('.', '_')


def extract(xlsx, out):
    wb = openpyxl.load_workbook(xlsx, data_only=True)
    layouts = {name: find_layout(wb[name]) for name, _, _ in SHEETS}
    mults = row_multipliers(xlsx, layouts)
    groups = {}
    os.makedirs(os.path.join(out, 'images'), exist_ok=True)
    materials, rates, sheets = {}, {}, []
    notes = Counter()

    for sheet_name, group, tag in SHEETS:
        ws = wb[sheet_name]
        lay = layouts[sheet_name]
        hdr = lay['header_row']
        print(f'{sheet_name}: header row {hdr}, {len(lay["materials"])} material groups, '
              f'{len(lay["fixed"])} cost heads, TOTAL in column {lay["total"]}')
        merged = {}
        for rng in ws.merged_cells.ranges:  # a product name merged over its variant rows
            top = ws.cell(rng.min_row, rng.min_col).value
            for rr in range(rng.min_row, rng.max_row + 1):
                for cc in range(rng.min_col, rng.max_col + 1):
                    merged[(rr, cc)] = top
        row_images = {}
        for im in ws._images:
            r = im.anchor._from.row + 1
            row_images.setdefault(r, im)  # first image anchored on the row
        for r in range(hdr + 1, ws.max_row + 1):
            def cell(ci, r=r):
                if not ci:
                    return None
                v = ws.cell(r, ci).value
                return merged.get((r, ci)) if v is None else v
            excel_total = num(cell(lay['total']))
            if not excel_total or excel_total <= 0:
                notes['skipped (no cost)'] += 1
                continue
            name = clean_text(cell(lay['name']))
            name_issue = None
            if not name:  # a cost row under a product block: take the nearest name above it
                near = next((rr for rr in range(r - 1, max(hdr, r - 10), -1) if clean_text(ws.cell(rr, lay['name']).value)), None)
                name = clean_text(ws.cell(near, lay['name']).value) if near else f'Unnamed row {r}'
                name_issue = f'no product name: taken from row {near}' if near else 'no product name in the row'
                notes['product name filled in'] += 1
            type_label, type_raw = clean_type(clean_text(cell(lay['type'])))
            size = clean_text(cell(lay['size']))
            lines, sort, recomputed, issues = [], 10, 0.0, ([name_issue] if name_issue else [])
            for wcol, wst, rcol, ccol, key in lay['materials']:
                qty = num(cell(wcol))
                if not qty or qty <= 0:
                    continue
                rate = num(cell(rcol))
                xl_cost = num(cell(ccol)) or 0
                waste_kg = num(cell(wst)) if wst else 0
                default_w = MAT_INFO[key][3]
                w_pct = round((waste_kg or 0) / qty * 100, 2) if wst else 0
                if rate is None and xl_cost > 0:
                    rate = round(xl_cost / (qty * (1 + w_pct / 100)), 2)
                    issues.append(f'{key} rate missing; taken from its cost')
                if rate is None:
                    issues.append(f'{key} has a weight but no rate')
                code = material_code(key, rate)
                if code not in materials:
                    base, kind, unit, w = MAT_INFO[key]
                    materials[code] = {
                        'code': code, 'kind': kind, 'unit': unit, 'wastage_pct': w, 'legacy_ref': code,
                        'name': f'{base} @ {rate_label(rate)}/{unit}' if rate is not None else f'{base} (rate to set)',
                        'notes': 'Imported from the cost sheet workbook: one material per rate used in the sheet.',
                    }
                    if rate is not None:
                        rates[code] = {'material_code': code, 'rate': rate, 'legacy_ref': code}
                line_cost = qty * (1 + w_pct / 100) * (rate or 0)
                recomputed += line_cost
                if abs(line_cost - xl_cost) > 1:
                    issues.append(f'{key} cost in Excel {xl_cost:.0f} vs weight x rate {line_cost:.0f}')
                lines.append({'sort': sort, 'line_type': 'material', 'material_code': code, 'qty': round(qty, 3),
                              'wastage_pct': None if abs(w_pct - default_w) < 0.01 else min(max(w_pct, 0), 100)})
                sort += 10
            for col, head in lay['fixed']:
                amt = num(cell(col))
                if amt and amt > 0:
                    lines.append({'sort': sort, 'line_type': 'fixed', 'head_code': head, 'amount': round(amt, 2)})
                    recomputed += amt
                    sort += 10
                elif cell(col) not in (None, '', 0) and amt is None:
                    issues.append(f'{head}: text "{clean_text(cell(col))}" ignored')
            if abs(recomputed - excel_total) > 1:
                issues.append(f'TOTAL in Excel {excel_total:.0f} vs sum of lines {recomputed:.0f}')
            ref = f'{tag}!R{r}'
            img_path = None
            im = row_images.get(r)
            if im is not None and Image is not None:
                try:
                    data = im._data()
                    pic = Image.open(io.BytesIO(data)).convert('RGB')
                    pic.thumbnail((1024, 1024))
                    digest = hashlib.sha1(data).hexdigest()[:12]
                    img_path = f'costing/{digest}.webp'
                    local = os.path.join(out, 'images', f'{digest}.webp')
                    if not os.path.exists(local):
                        pic.save(local, 'WEBP', quality=80)
                except Exception as e:  # a broken embedded picture must not stop the import
                    issues.append(f'photo unreadable ({e.__class__.__name__})')
            mult = mults.get((sheet_name, r))
            row_group = group_for(mult, group)
            if row_group and row_group.startswith('excel_x'):
                groups[row_group] = mult
                notes[f'priced at x{mult:g}'] += 1
            sheets.append({
                'legacy_ref': ref, 'sheet': sheet_name, 'row': r, 'name': name, 'type_label': type_label,
                'type_raw': type_raw, 'size_label': size, 'price_group': row_group, 'excel_multiplier': mult, 'image_path': img_path,
                'excel_total': round(excel_total, 2), 'excel_grand_total': num(cell(lay['grand_total'])),
                'excel_price': num(cell(lay['price'])),
                'zoho_cost': clean_text(cell(lay['zoho'])), 'suggested_price_ref': clean_text(cell(lay['suggested'])),
                'recomputed_total': round(recomputed, 2), 'issues': issues, 'lines': lines,
            })
            notes[f'{sheet_name} rows'] += 1

    pepperfry_rows(wb, xlsx, sheets, materials, rates, notes)

    bundle = {'materials': list(materials.values()), 'rates': list(rates.values()), 'sheets': sheets,
              'multipliers': [{'price_group': g, 'multiplier': m} for g, m in sorted(groups.items())],
              'counts': dict(notes), 'formula': {'factory_pct': FACTORY_PCT, 'transport_pct': TRANSPORT_PCT,
                                                  'gst_pct': GST_PCT}}
    with open(os.path.join(out, 'bundle.json'), 'w') as f:
        json.dump(bundle, f, indent=1)
    diff = sum(1 for s in sheets if any(i.startswith('TOTAL') for i in s['issues']))
    print(f'sheets {len(sheets)}  materials {len(materials)}  rates {len(rates)}  '
          f'photos {len(os.listdir(os.path.join(out, "images")))}  Excel totals that differ {diff}')
    for k, v in sorted(notes.items()):
        print(f'  {k}: {v}')


PEPPERFRY_TAB = ('paperfry pricing', 'pepperfry pricing')


def pepperfry_rows(wb, xlsx, sheets, materials, rates, notes):
    """The Pepperfry tab: one row per range and piece, costed as frame kg, wicker kg, powder coating, cushion,
    fabric m, glass or stone and labour, then internal transport, packing and factory loading. Rows with a Total
    become DRAFT sheets in price group 'pepperfry' (the tab has no selling price, so the Cost Accountant sets the
    Pepperfry multiplier and approves them). Rows without a Total (variants listed by code and finish) are counted."""
    name = next((n for n in wb.sheetnames if n.strip().lower() in PEPPERFRY_TAB), None)
    if not name:
        return
    ws = wb[name]
    wsf = openpyxl.load_workbook(xlsx)[name]   # formulas: the rates sit inside them

    def rate_in(r, col, pattern, default):
        v = wsf[f'{col}{r}'].value
        m = re.search(pattern, v) if isinstance(v, str) else None
        return (float(m.group(1)), float(m.group(2)) if m.lastindex and m.lastindex > 1 else None) if m else default

    def add_mat(key, rate):
        code = material_code(key, rate)
        if code not in materials:
            base, kind, unit, w = MAT_INFO[key]
            materials[code] = {'code': code, 'kind': kind, 'unit': unit, 'wastage_pct': w, 'legacy_ref': code,
                               'name': f'{base} @ {rate_label(rate)}/{unit}',
                               'notes': 'Imported from the cost sheet workbook: one material per rate used in the sheet.'}
            rates[code] = {'material_code': code, 'rate': rate, 'legacy_ref': code}
        return code

    family = None
    for r in range(3, ws.max_row + 1):
        v = {c: ws[f'{c}{r}'].value for c in ('A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'N', 'O', 'P', 'Q', 'R',
                                               'S', 'T', 'U', 'V', 'W', 'Y', 'Z', 'AA', 'AE')}
        family = clean_text(v['A']) or family
        total = num(v['AE'])
        if not total or total <= 0:
            if any(v[c] not in (None, '') for c in ('A', 'B', 'C', 'D')):
                notes['Pepperfry rows without costs (variants)'] += 1
            continue
        lines, sort, issues = [], 10, []
        frame = num(v['O'])
        if frame:
            # =(O+(O*6%))*75 -> wastage 6 %, rate 75
            w, rate = rate_in(r, 'P', r'\*\s*([0-9.]+)%\)\)\s*\*\s*([0-9.]+)', (6.0, 75.0))
            key = 'AL' if rate >= 200 else 'MS'
            lines.append({'sort': sort, 'line_type': 'material', 'material_code': add_mat(key, rate),
                          'qty': round(frame, 3), 'wastage_pct': w}); sort += 10
        wk = num(v['Q'])
        if wk:
            w, rate = rate_in(r, 'R', r'\*\s*([0-9.]+)%\)\)\s*\*\s*([0-9.]+)', (10.0, 250.0))
            lines.append({'sort': sort, 'line_type': 'material', 'material_code': add_mat('WKR', rate),
                          'qty': round(wk, 3), 'wastage_pct': None if w == 10 else w}); sort += 10
        fab = num(v['U'])
        if fab:
            rate = rate_in(r, 'V', r'\*\s*([0-9.]+)\s*$', (400.0,))[0]
            lines.append({'sort': sort, 'line_type': 'material', 'material_code': add_mat('FAB', rate),
                          'qty': round(fab, 3), 'wastage_pct': None}); sort += 10
        top = clean_text(v['I']) or ''
        for col, head in (('S', 'powder_coating'), ('T', 'cushion'),
                          ('W', 'stone' if 'stone' in top.lower() or 'marble' in top.lower() else 'glass'),
                          ('Y', 'labour_fabrication'), ('Z', 'labour_weaving')):
            amt = num(v[col])
            if amt and amt > 0:
                lines.append({'sort': sort, 'line_type': 'fixed', 'head_code': head, 'amount': round(amt, 2)}); sort += 10
        sub = num(v['AA']) or 0
        if sub:  # packing is 1 % of the sub total in this tab
            lines.append({'sort': sort, 'line_type': 'fixed', 'head_code': 'other', 'amount': round(sub * 0.01, 2)})
            issues.append('packing (1% of sub total) entered as "Other"')
        piece = clean_text(v['B'])
        type_label, type_raw = clean_type('Centre table' if (piece or '').upper() == 'CT' else piece)
        finishes = [x for x in (clean_text(v['D']) and f'Powder coat {clean_text(v["D"])}',
                                clean_text(v['F']) and f'Wicker {clean_text(v["F"])}',
                                clean_text(v['G']) and f'Fabric {clean_text(v["G"])}', top and f'Top {top}') if x]
        issues.append('Pepperfry range: cost only, set the Pepperfry multiplier and approve'
                      + (f' ({"; ".join(finishes)})' if finishes else ''))
        sheets.append({
            'legacy_ref': f'PEPPERFRY!R{r}', 'sheet': name, 'row': r, 'name': f'{family} (Pepperfry)',
            'type_label': type_label, 'type_raw': type_raw, 'size_label': clean_text(v['N']),
            'price_group': 'pepperfry', 'excel_multiplier': None, 'image_path': None, 'status': 'draft',
            'product_code': clean_text(v['C']),
            'excel_total': round(sub * 1.01, 2), 'excel_grand_total': round(total, 2), 'excel_price': None,
            'zoho_cost': None, 'suggested_price_ref': None, 'recomputed_total': None, 'issues': issues,
            'lines': lines,
        })
        notes['Pepperfry rows (draft)'] += 1


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--xlsx', required=True)
    ap.add_argument('--out', required=True)
    a = ap.parse_args()
    if os.path.abspath(a.out).startswith(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))):
        sys.exit('Write the bundle outside the repository (it holds costs).')
    extract(a.xlsx, a.out)
