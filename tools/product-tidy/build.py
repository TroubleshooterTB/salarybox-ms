import json, sys
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment
D, OUT_SQL, OUT_X = sys.argv[1], sys.argv[2], sys.argv[3]
J = json.load(open(D + '/plan.json')); R = J['rows']; CATS = J['cats']; COLLS = J['colls']
q = lambda s: "null" if s is None else "'" + str(s).replace("'", "''") + "'"
ok = lambda c: c in ('high', 'medium')
apply_rows = [r for r in R if r['cat'] and ok(r['cat_conf'])]
L = []
L.append("-- File 41: tidy the 614 products that need tidying (GM, 25 Dec 2026). Worked out from the Minimal Stroke master catalogue and the")
L.append("-- Urban Jula catalogue. Sets brand, a clean category (with HSN and GST where known), the catalogue collection and a short product code.")
L.append("-- Fills only what is empty, except the category, which moves from the old Odoo list to the clean list. Prices are not changed.")
L.append("-- Products it could not place with confidence are left as they are (see the review sheet). Safe to run again.")
L.append("")
L.append("-- 1. Clean category list")
L.append("insert into public.product_categories (name, full_name, hsn_code, gst_rate, sort)")
L.append("select v.name, v.name, v.hsn, v.gst, v.sort from (values")
L.append(",\n".join("  (%s, %s, %s::numeric, %d)" % (q(n), q(h), 'null' if g is None else g, (i + 1) * 10) for i, (n, (c, h, g)) in enumerate(CATS.items())))
L.append(") v(name, hsn, gst, sort)")
L.append("where not exists (select 1 from public.product_categories c where lower(c.name) = lower(v.name) and c.parent_id is null);")
L.append("")
L.append("-- 2. Collections (catalogue series)")
L.append("insert into public.collections (brand_id, code, name, tagline, sort)")
L.append("select b.id, v.code, v.name, v.tagline, v.sort from (values")
L.append(",\n".join("  (%s, %s, %s, %s, %d)" % (q(k.split('|')[0]), q(k.split('|')[1]), q(n), q(t), (i + 1) * 10) for i, (k, (n, t)) in enumerate(COLLS.items())))
L.append(") v(brand, code, name, tagline, sort) join public.brands b on b.code = v.brand")
L.append("on conflict (brand_id, code) do nothing;")
L.append("")
L.append("-- 3. Products")
L.append("with v(id, name, brand, cat, coll, code) as (values")
L.append(",\n".join("  (%s::uuid, %s, %s, %s, %s, %s)" % (q(r['id']), q(r['name']), q(r['brand']), q(r['cat']), q(r['coll'] if ok(r['coll_conf']) else None), q(None if r['had_code'] else r['code'])) for r in apply_rows))
L.append("), x as (")
L.append("  select v.*, b.id as brand_id, (select c.id from public.product_categories c where lower(c.name) = lower(v.cat) and c.parent_id is null order by c.created_at limit 1) as cat_id")
L.append("  from v join public.brands b on b.code = v.brand")
L.append(")")
L.append("update public.products p set")
L.append("  brand_id = case when p.brand_id is null or x.brand = 'UJ' then x.brand_id else p.brand_id end,")
L.append("  category_id = x.cat_id,")
L.append("  collection_id = coalesce(p.collection_id, (select co.id from public.collections co where co.code = x.coll and co.brand_id = case when p.brand_id is null or x.brand = 'UJ' then x.brand_id else p.brand_id end)),")
L.append("  code = coalesce(p.code, case when x.code is not null and not exists (select 1 from public.products o where o.code = x.code and o.id <> p.id) then x.code end),")
L.append("  hsn_code = coalesce(p.hsn_code, (select c.hsn_code from public.product_categories c where c.id = x.cat_id)),")
L.append("  gst_rate = coalesce(p.gst_rate, (select c.gst_rate from public.product_categories c where c.id = x.cat_id)),")
L.append("  updated_at = now()")
L.append("from x where p.id = x.id and p.name = x.name and x.cat_id is not null;")
L.append("")
L.append("-- 4. Hide old categories that no product uses any more (they stay in the database)")
L.append("update public.product_categories c set is_active = false, updated_at = now()")
L.append("where c.is_active and lower(c.name) not in (%s)" % ", ".join(q(n.lower()) for n in CATS))
L.append("  and not exists (select 1 from public.products p where p.category_id = c.id)")
L.append("  and not exists (select 1 from public.product_categories k where k.parent_id = c.id);")
L.append("")
L.append("-- 5. Result")
L.append("select count(*) filter (where status = 'active') as active_products,")
L.append("       count(*) filter (where status = 'active' and (category_id is null or collection_id is null or code is null or image_path is null)) as still_need_tidying,")
L.append("       count(*) filter (where status = 'active' and collection_id is null) as no_collection,")
L.append("       count(*) filter (where status = 'active' and category_id is null) as no_category,")
L.append("       count(*) filter (where status = 'active' and code is null) as no_code,")
L.append("       count(*) filter (where status = 'active' and image_path is null) as no_photo")
L.append("from public.products;")
open(OUT_SQL, 'w').write("\n".join(L) + "\n")

wb = Workbook(); ws = wb.active; ws.title = 'Products'
H = ['Product', 'MRP', 'Brand (new)', 'Category (new)', 'Collection (new)', 'Code (new)', 'How sure', 'Why', 'Catalogue price check', 'Old category', 'Will the file change it?']
ws.append(H)
for c in ws[1]: c.font = Font(bold=True, color='FFFFFF'); c.fill = PatternFill('solid', fgColor='121316')
fills = {'high': 'E8F5E9', 'medium': 'FFF8E1', 'low': 'FDECEA'}
names = {'%s|%s' % (k.split('|')[0], k.split('|')[1]): v[0] for k, v in COLLS.items()}
for r in sorted(R, key=lambda r: ({'low': 0, 'medium': 1, 'high': 2}[min(r['cat_conf'], r['coll_conf'], key=lambda c: {'low': 0, 'medium': 1, 'high': 2}[c])], r['name'])):
    sure = min(r['cat_conf'], r['coll_conf'], key=lambda c: {'low': 0, 'medium': 1, 'high': 2}[c])
    coll = names.get('%s|%s' % (r['brand'], r['coll']), '') if r['coll'] else ''
    if not r['cat']: change = 'No: pick the category'
    elif not ok(r['coll_conf']): change = 'Partly: brand, category and code; pick the collection'
    else: change = 'Yes'
    ws.append([r['name'], r['mrp'], {'MS': 'Minimal Stroke', 'UJ': 'Urban Jula', 'LU': 'Liso Urbano'}[r['brand']], r['cat'] or '', coll or ('(pick one)' if r['cat'] else ''),
               r['code'] or '', {'high': 'Sure', 'medium': 'Likely', 'low': 'Needs you'}[sure], r['why'], r['price_note'], r['old_cat'], change])
    for c in ws[ws.max_row]: c.fill = PatternFill('solid', fgColor=fills[sure])
for col, w in zip('ABCDEFGHIJK', [42, 10, 15, 26, 26, 32, 11, 44, 22, 32, 40]): ws.column_dimensions[col].width = w
ws.freeze_panes = 'A2'; ws.auto_filter.ref = ws.dimensions
s2 = wb.create_sheet('Collections'); s2.append(['Brand', 'Collection', 'What is in it', 'Products'])
from collections import Counter
cnt = Counter((r['brand'], r['coll']) for r in R if ok(r['coll_conf']))
for k, (n, t) in COLLS.items():
    b, c = k.split('|'); s2.append([b, n, t, cnt.get((b, c), 0)])
for c in s2[1]: c.font = Font(bold=True)
s2.column_dimensions['B'].width = 28; s2.column_dimensions['C'].width = 50
s3 = wb.create_sheet('Categories'); s3.append(['Category', 'HSN', 'GST %', 'Products'])
cc = Counter(r['cat'] for r in R)
for n, (c, h, g) in CATS.items(): s3.append([n, h or 'Accounts to confirm', g if g is not None else 'Accounts to confirm', cc.get(n, 0)])
for c in s3[1]: c.font = Font(bold=True)
s3.column_dimensions['A'].width = 30; s3.column_dimensions['B'].width = 20
wb.save(OUT_X)
print('apply rows', len(apply_rows), 'coll set', sum(1 for r in apply_rows if ok(r['coll_conf'])), 'review', sum(1 for r in R if not r['cat'] or not ok(r['coll_conf'])))
