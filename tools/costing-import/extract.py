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
from openpyxl.utils import column_index_from_string

try:
    from PIL import Image
except ImportError:  # photos are optional
    Image = None

SHEETS = [
    # sheet name, header row, price group (None = brand/category multiplier), short tag for legacy refs
    ('MASTER COST SHEET', 2, None, 'MASTER'),
    ('Sheet1', 1, 'alu_framing', 'SHEET1'),
]
# weight/qty column, wastage column, rate column, Excel cost column, material key
MATERIALS = [
    ('F', 'G', 'I', 'J', 'AL'),
    ('K', 'L', 'N', 'O', 'MS'),
    ('P', 'Q', 'S', 'T', 'SS'),
    ('U', 'V', 'X', 'Y', 'WKR'),
    ('Z', 'AA', 'AC', 'AD', 'ROPE'),
    ('AE', None, 'AF', 'AG', 'FAB'),
]
MAT_INFO = {
    'AL': ('Aluminium', 'metal', 'kg', 10),
    'MS': ('Mild steel', 'metal', 'kg', 10),
    'SS': ('Stainless steel', 'metal', 'kg', 10),
    'WKR': ('Wicker', 'weave', 'kg', 10),
    'ROPE': ('Rope', 'weave', 'kg', 10),
    'FAB': ('Fabric', 'fabric', 'm', 0),
}
FIXED = [
    ('AH', 'cushion'), ('AI', 'interlock'), ('AJ', 'powder_coating'), ('AK', 'paint'), ('AL', 'polish'),
    ('AM', 'wood_work'), ('AN', 'hardware'), ('AO', 'glass'), ('AP', 'stone'), ('AQ', 'labour_fabrication'),
    ('AR', 'labour_weaving'), ('AS', 'labour_special'), ('AT', 'accessory_loading'), ('AU', 'special_accessories'),
    ('AV', 'special_hardware'), ('AW', 'plant_maintenance'), ('AX', 'depreciation'),
]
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


def extract(xlsx, out):
    wb = openpyxl.load_workbook(xlsx, data_only=True)
    os.makedirs(os.path.join(out, 'images'), exist_ok=True)
    materials, rates, sheets = {}, {}, []
    notes = Counter()

    for sheet_name, hdr, group, tag in SHEETS:
        ws = wb[sheet_name]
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
            def cell(c, r=r):
                ci = column_index_from_string(c)
                v = ws.cell(r, ci).value
                return merged.get((r, ci)) if v is None else v
            excel_total = num(cell('AY'))
            if not excel_total or excel_total <= 0:
                notes['skipped (no cost)'] += 1
                continue
            name = clean_text(cell('B'))
            name_issue = None
            if not name:  # a cost row under a product block: take the nearest name above it
                near = next((rr for rr in range(r - 1, max(hdr, r - 10), -1) if clean_text(ws.cell(rr, 2).value)), None)
                name = clean_text(ws.cell(near, 2).value) if near else f'Unnamed row {r}'
                name_issue = f'no product name: taken from row {near}' if near else 'no product name in the row'
                notes['product name filled in'] += 1
            type_label, type_raw = clean_type(clean_text(cell('D')))
            size = clean_text(cell('E'))
            lines, sort, recomputed, issues = [], 10, 0.0, ([name_issue] if name_issue else [])
            for wcol, wst, rcol, ccol, key in MATERIALS:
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
                        'notes': 'Imported from Cost_sheet_MS.xlsx: one material per rate used in the sheet.',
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
            for col, head in FIXED:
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
            sheets.append({
                'legacy_ref': ref, 'sheet': sheet_name, 'row': r, 'name': name, 'type_label': type_label,
                'type_raw': type_raw, 'size_label': size, 'price_group': group, 'image_path': img_path,
                'excel_total': round(excel_total, 2), 'excel_grand_total': num(cell('BD')),
                'excel_price': num(cell('BE')),
                'zoho_cost': clean_text(cell('BF')), 'suggested_price_ref': clean_text(cell('BG')),
                'recomputed_total': round(recomputed, 2), 'issues': issues, 'lines': lines,
            })
            notes[f'{sheet_name} rows'] += 1

    bundle = {'materials': list(materials.values()), 'rates': list(rates.values()), 'sheets': sheets,
              'counts': dict(notes), 'formula': {'factory_pct': FACTORY_PCT, 'transport_pct': TRANSPORT_PCT,
                                                  'gst_pct': GST_PCT}}
    with open(os.path.join(out, 'bundle.json'), 'w') as f:
        json.dump(bundle, f, indent=1)
    diff = sum(1 for s in sheets if any(i.startswith('TOTAL') for i in s['issues']))
    print(f'sheets {len(sheets)}  materials {len(materials)}  rates {len(rates)}  '
          f'photos {len(os.listdir(os.path.join(out, "images")))}  Excel totals that differ {diff}')
    for k, v in sorted(notes.items()):
        print(f'  {k}: {v}')


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--xlsx', required=True)
    ap.add_argument('--out', required=True)
    a = ap.parse_args()
    if os.path.abspath(a.out).startswith(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))):
        sys.exit('Write the bundle outside the repository (it holds costs).')
    extract(a.xlsx, a.out)
