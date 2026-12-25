import json, re, sys, collections
D = sys.argv[1]; OUT = sys.argv[2]
CLASSIC = """Rayure Marron 3789|Liso Toffee 3706|Liso Duna 20202|Liso Terracota 3710|Liso Marron 3712|Liso Umbra 20203|Liso Garnet 3945|Abaco Sand 3953|Liso Alabastro 3703|Lines Alabastro 20595
Flame Beige 1201|Flame Integral 1207|Liso Blanco 3701|Liso Marmol 1227|Lines Integral 1215|Liso Integral 3705|Flame Marfil 1209|Liso Marfil 3704|Liso Avena 3707|Flame Blanco 1200|Rayure Beige 3787
Liso Sand 1228|Liso Natural 3702|Flame Sand 1211|Liso Pergamino 20098|Liso Tennere 3827|Abaco River 3957|Liso Coco 3820|Liso Ocean 1367|Liso Malva 3944|Liso Glacier 1368|Liso Acqua 3940|Liso Laguna 20204
Liso Indigo 3733|Liso Bombay 3941|Liso Turkis 3721|Rayure Azul 3786|Liso Brisa 3736|Flame Marino 1208|Liso Azul 3722|Liso Marino 3723|Lines Marino 1216
Abaco Sea 3956|Liso Perla 3735|Liso Grafito 3823|Liso Quartz 1369|Flame Grafito 1204|Liso Piedra 3825|Lines Grafito 1220|Lines Black 20269
Liso Silver 3728|Liso Basalto 3730|Liso Gris 1231|Liso Mineral 3729|Rayure Gris 3788|Liso Gris Porcelana 20099|Liso Optik 3934|Flame Piedra 1210|Lines Piedra 1223|Abaco Carbono 3958|Liso Black 3732|Liso Hollin 20205|Liso Aral 3943|Liso Antracita 3731
Rayure Amarillo 3785|Lines Amarillo 20266|Liso Oro 3824|Liso Amarillo 3714|Liso Mostaza 3708|Liso Azafran 3709|Liso Naranja 20547|Lines Naranja 20639
Abaco Botanic 3954|Liso Verde Claro 3726|Liso Oliva 3724|Liso Apio 20201|Lines Botella 1217|Flame Botella 1202|Liso Botella 3725|Liso Musgo 1232|Liso Brote 3939|Liso Tirol 3734|Liso Trebol 3938|Lines Garnet 20268
Liso Scarlet 3947|Liso Nectar 20200|Liso Logo Red 1226|Liso Fuoco 3822|Flame Granate 1205|Lines Logo Red 20267|Liso Granate 3711|Liso Brasserie 3718|Abaco Ego 3955"""
cat = []
for s in CLASSIC.replace('\n', '|').split('|'):
    n, c = s.rsplit(' ', 1); cat.append(('Classic', n, c))
txt = open(D + '/premium.txt').read().split('\n')
seen = set()
for i, l in enumerate(txt):
    for m in re.finditer(r'\b(\d{4})\b', l):
        nl = txt[i - 1]; ns = [(k.start(), k.group().strip()) for k in re.finditer(r'\S+(?: \S+)*', nl)]
        if not ns: continue
        name = min(ns, key=lambda k: abs(k[0] - m.start()))[1]
        if not re.match(r'^[A-Z][a-z]+ [A-Z][a-z]+( [A-Z][a-z]+)?$', name) or name in seen: continue
        seen.add(name); cat.append(('Premium', name, m.group(1)))
print('catalogue', collections.Counter(r for r, _, _ in cat))
live = [x for x in json.load(open(D + '/live_fab.json')) if (x['maker'] or '').lower() == 'agora' or 'AGORA' in x['name'].upper()]
use = collections.Counter(re.findall(r'"finish_option_id":"([0-9a-f-]+)"', open(D + '/qmc.txt').read()))
def rng(n):
    u = n.upper(); return 'Premium' if ('PREMIUM' in u or 'PRIMIUM' in u) else 'Classic'
def code(n):
    m = re.findall(r'\d{4,5}', n); return m[-1] if m else None
def shade(n):
    s = re.sub(r'^AGORA\s+(CLASSIC|PREMIUM|PRIMIUM)\s*-\s*', '', n.upper()); return re.sub(r'[^A-Z]', '', re.sub(r'\d.*$', '', s))
NOTE = {'Classic': 'Agora Classic, 100% solution dyed acrylic, 160 cm wide, 5-year warranty. Catalogue of 14 Aug 2025.',
        'Premium': 'Agora Premium, 160 cm wide. Catalogue of 14 Aug 2025.'}
upd = {}; ins = []; matched = set()
for r, n, c in cat:
    if r == 'Classic': cand = [x for x in live if rng(x['name']) == r and code(x['name']) == c]
    else: cand = [x for x in live if rng(x['name']) == r and shade(x['name']).replace('IO', 'IO') == re.sub(r'[^A-Z]', '', n.upper())]
    clean = 'Agora %s - %s %s' % (r, n, c)
    if not cand: ins.append((clean, c, NOTE[r])); continue
    cand.sort(key=lambda x: (-use[x['id']], x['image_path'] is None, 'PRIMIUM' in x['name'].upper(), x['name']))
    keep = cand[0]
    upd[keep['id']] = (clean, c, NOTE[r], True, False)
    for d in cand[1:]: upd[d['id']] = (d['name'], c, 'Duplicate of ' + clean, False, False)
    matched |= {x['id'] for x in cand}
disc = [x for x in live if x['id'] not in matched]
for x in disc:
    nm = re.sub(r'\s*-?\s*discon\w* (by company|fabric)', '', x['name'], flags=re.I).strip()
    upd[x['id']] = (nm, code(x['name']), 'Not in the Agora catalogues of 14 Aug 2025: no longer offered.', False, True)
print('kept', sum(1 for v in upd.values() if v[3]), 'duplicates hidden', sum(1 for v in upd.values() if not v[3] and not v[4]), 'discontinued', len(disc), 'new', len(ins))
print('DISC', sorted(x['name'] for x in disc)); print('NEW', [i[0] for i in ins])
q = lambda s: 'null' if s is None else "'" + str(s).replace("'", "''") + "'"
L = ["-- File 42: Agora fabrics brought in line with the Agora Classic and Agora Premium catalogues of 14 Aug 2025 (GM, 25 Dec 2026).",
     "-- Tidies each fabric's name and Agora code, hides duplicate copies of the same fabric, marks fabrics that are no longer in the",
     "-- catalogues as discontinued (old quotes keep them), and adds the new fabrics. Nothing is deleted. Safe to run again.", "",
     "-- 1. Fabrics already in the list",
     "with v(id, name, vendor_code, notes, active, discontinued) as (values",
     ",\n".join("  (%s::uuid, %s, %s, %s, %s, %s)" % (q(k), q(a), q(b), q(c), 'true' if d else 'false', 'true' if e else 'false') for k, (a, b, c, d, e) in upd.items()),
     "), u as (",
     "  update public.finish_options f set name = v.name, maker = 'Agora', vendor_code = v.vendor_code, notes = v.notes,",
     "    is_active = v.active, is_discontinued = v.discontinued, updated_at = now()",
     "  from v where f.id = v.id and f.family_code = 'fabric'",
     "    and (f.name, f.vendor_code, f.notes, f.is_active, f.is_discontinued) is distinct from (v.name, v.vendor_code, v.notes, v.active, v.discontinued)",
     "  returning f.id", ")", "select count(*) as fabrics_updated from u;", "",
     "-- 2. New fabrics in the catalogues (pictures to be added)",
     "with v(name, vendor_code, notes) as (values",
     ",\n".join("  (%s, %s, %s)" % (q(a), q(b), q(c)) for a, b, c in ins),
     "), i as (",
     "  insert into public.finish_options (family_code, name, maker, vendor_code, notes, sort)",
     "  select 'fabric', v.name, 'Agora', v.vendor_code, v.notes, 10 from v",
     "  where not exists (select 1 from public.finish_options f where f.family_code = 'fabric' and f.name = v.name)",
     "  returning id", ")", "select count(*) as fabrics_added from i;", "",
     "-- 3. Result",
     "select case when name ilike 'Agora Premium%' then 'Premium' else 'Classic' end as agora_range,",
     "       count(*) filter (where is_active and not is_discontinued) as offered,",
     "       count(*) filter (where is_discontinued) as discontinued,",
     "       count(*) filter (where is_active and not is_discontinued and image_path is null) as offered_without_picture",
     "from public.finish_options where family_code = 'fabric' and maker = 'Agora' group by 1 order by 1;"]
open(OUT, 'w').write("\n".join(L) + "\n")
