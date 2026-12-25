import json, re, sys, collections
D = sys.argv[1]
P = json.load(open(D + '/active.json')); C = json.load(open(D + '/cats.json')); B = json.load(open(D + '/brands.json'))
oldcat = {c['id']: (c['full_name'] or c['name']) for c in C}
bcode = {b['id']: b['code'] for b in B}

# Clean categories: name -> (code part, HSN, GST)  HSN left blank where Accounts should confirm
CATS = {
 'Sofa': ('', '9401', 18), 'Centre table': ('CT', '9403', 18), 'Side table': ('ST', '9403', 18),
 'Ottoman and stool': ('OTT', '9401', 18), 'Lounge chair': ('CH', '9401', 18), 'Dining chair': ('DCH', '9401', 18),
 'Dining table': ('DT', '9403', 18), 'Dining set': ('DSET', '9403', 18), 'Bar chair': ('BCH', '9401', 18),
 'Bar table': ('BT', '9403', 18), 'Daybed': ('DB', '9401', 18), 'Lounger': ('LNG', '9401', 18),
 'Relax and rocking chair': ('RLX', '9401', 18), 'Bench': ('BN', '9401', 18), 'Bed': ('BED', '9403', 18),
 'Console and storage': ('CON', '9403', 18), 'Trolley': ('TRL', '9403', 18), 'Swing': ('SW', '9401', 18),
 'Swing stand': ('STD', '9403', 18), 'Lamp and light': ('LMP', '9405', 18), 'Planter': ('PL', None, 18),
 'Decor and art': ('ART', None, None), 'Pergola and structure': ('PRG', None, 18),
 'Covers, cushions and spares': ('ACC', None, 18), 'Fabric and material': ('MAT', None, None),
 'Services and charges': ('SRV', None, 18),
}
# Catalogue (Master catalogue with pricing): family -> collection by kind of piece
CAT_SEAT = {  # sofa sets
 'zen': 'FORMA', 'stellar': 'FORMA',
 'kiyoshi': 'LOOMA', 'seiza': 'LOOMA', 'okinawa': 'LOOMA', 'zion': 'LOOMA', 'breeza': 'LOOMA', 'viva': 'LOOMA',
 'enzo': 'LOOMA', 'reva': 'LOOMA', 'tao': 'LOOMA', 'cavin': 'LOOMA', 'kusen': 'LOOMA', 'concord': 'LOOMA',
 'yogi': 'LOOMA', 'rena': 'LOOMA', 'charpi': 'LOOMA',
}
CAT_FAMILY_ANY = {  # family belongs to one catalogue collection whatever the piece
 'congo': 'TIMBERA', 'kino': 'TIMBERA', 'jumanji': 'TIMBERA', 'gypsy': 'TIMBERA', 'woodlog': 'TIMBERA', 'xander': 'TIMBERA',
 'naomi': 'ALFRESCO', 'felix': 'ALFRESCO', 'verde': 'ALFRESCO', 'geneva': 'ALFRESCO', 'aspen': 'ALFRESCO',
 'orvane': 'ALFRESCO', 'avora': 'ALFRESCO',
 'bliss': 'HAVEN', 'clove': 'HAVEN', 'becon': 'HAVEN', 'deniz': 'HAVEN', 'roy': 'HAVEN',
 'lagori': 'AUREN', 'daiden': 'AUREN', 'clement': 'AUREN',
 'voyager': 'ARDENZA', 'santorino': 'ARDENZA', 'serwingo': 'ARDENZA', 'remon': 'ARDENZA',
}
COLLS = {  # (brand, code): name, tagline
 ('MS', 'TIMBERA'): ('Timbera', 'The Woodlog collection'), ('MS', 'FORMA'): ('Forma', 'The Bareform collection: seating'),
 ('MS', 'LOOMA'): ('Looma', 'The Wicker collection: seating'), ('MS', 'ALFRESCO'): ('Alfresco', 'The Dining collection'),
 ('MS', 'AFTERHR'): ('After Hour', 'The Bar collection'), ('MS', 'HAVEN'): ('Haven Lounge', 'Loungers, daybeds and relax chairs'),
 ('MS', 'AUREN'): ('Auren', 'The Coffee nook collection'), ('MS', 'ARDENZA'): ('Ardenza', 'Accents: lamps, consoles, trolleys'),
 ('MS', 'INDOOR'): ('Indoor Living', 'Indoor sofas, beds and consoles'), ('MS', 'GEOMORA'): ('Geomora', 'Pergolas and landscape'),
 ('MS', 'PLANTERS'): ('Planters', 'Planters and pots'), ('MS', 'DECOR'): ('Decor and Art', 'Artefacts and decor'),
 ('MS', 'CUSTOM'): ('Custom and Project Pieces', 'Made for one project'), ('MS', 'EXTRAS'): ('Services and Extras', 'Delivery, covers, cushions, fabric'),
 ('UJ', 'INDOOR'): ('Indoor Swings', 'Swings for living rooms and homes'), ('UJ', 'OUTDOOR'): ('Outdoor Swings', 'Outdoor and semi-outdoor swings and hanging loungers'),
 ('UJ', 'DAYBEDS'): ('Daybeds', 'Daybeds and daybed swings'), ('UJ', 'STANDS'): ('Stands and Accessories', 'Swing stands, covers, cushions, chains'),
 ('LU', 'LUOUT'): ('Liso Urbano', 'Liso Urbano furniture'),
}
CAT_PRICE = {  # (family, kind) -> catalogue MRP
 ('zen', '2S'): 121500, ('zen', '1S'): 75000, ('zen', 'CT'): 38500, ('stellar', '2S'): 128000, ('stellar', '1S'): 79000, ('stellar', 'CT'): 34000,
 ('kiyoshi', '2S'): 149500, ('kiyoshi', '1S'): 80000, ('kiyoshi', 'CT'): 33000, ('seiza', '2S'): 141000, ('seiza', '1S'): 76000, ('seiza', 'CT'): 55000, ('seiza', 'ST'): 40000,
 ('zion', '2S'): 124000, ('zion', '1S'): 78000, ('zion', 'CT'): 34500, ('breeza', '2S'): 107000, ('breeza', '1S'): 56000, ('breeza', 'CT'): 29500,
 ('viva', '2S'): 132000, ('viva', '1S'): 75000, ('viva', 'CT'): 38000, ('enzo', '2S'): 113000, ('enzo', '1S'): 61500, ('enzo', 'CT'): 36000,
 ('reva', '2S'): 67000, ('reva', '1S'): 34500, ('reva', 'CT'): 19000, ('tao', '2S'): 134000, ('tao', '1S'): 72000, ('tao', 'CT'): 21000,
 ('cavin', '2S'): 92000, ('cavin', '1S'): 49000, ('cavin', 'CT'): 38000, ('kusen', '2S'): 74000, ('kusen', '1S'): 42500,
 ('concord', '2S'): 89000, ('concord', '1S'): 49500, ('concord', 'CT'): 24000, ('yogi', '2S'): 99500, ('yogi', 'CT'): 22000,
 ('rena', '2S'): 69000, ('rena', '1S'): 38000, ('rena', 'CT'): 25000,
 ('naomi', 'DCH'): 28000, ('naomi', 'DT'): 41000, ('felix', 'DCH'): 22500, ('felix', 'DT'): 32000, ('tao', 'DCH'): 32500, ('tao', 'DT'): 48000,
 ('lunar', 'DCH'): 32000, ('lunar', 'DT'): 49500, ('verde', 'DCH'): 28000, ('verde', 'DT'): 54000, ('geneva', 'DCH'): 25000, ('geneva', 'DT'): 34000,
 ('aspen', 'DCH'): 34000, ('aspen', 'DT'): 68000, ('orvane', 'DT'): 38500, ('avora', 'DT'): 58000,
 ('lunar', 'BCH'): 33500, ('lunar', 'BT'): 60000, ('tao', 'BCH'): 35000, ('tao', 'BT'): 28000, ('cavin', 'BCH'): 38000, ('cavin', 'BT'): 24000,
 ('bliss', 'RLX'): 51000, ('bliss', 'OTT'): 13000, ('clove', 'LNG'): 88000, ('becon', 'LNG'): 74000, ('deniz', 'LNG'): 87000, ('roy', 'LNG'): 123000,
 ('lagori', 'CH'): 25000, ('daiden', 'CH'): 34000, ('daiden', 'CT'): 21000, ('clement', 'DCH'): 34000, ('clement', 'CH'): 34000,
 ('congo', 'BN'): 185000, ('kino', 'BN'): 254500, ('voyager', 'LMP'): 33000, ('trapeze', 'LMP'): 32000, ('remon', 'ST'): 20000,
 ('santorino', 'CON'): 174000, ('serwingo', 'TRL'): 42000, ('charpi', 'DB'): 98000, ('xander', 'SW'): 75000,
}

UJ_ENV = {f: 'INDOOR' for f in 'seiza sphinx senna akira milano angelo kaiteki nirvana varuna bachpan naad sora yugen katha cuvee sankhi avira levita mino xele belle pero kiyodi nisara dario deeru odyssey trilo ukiyo bele flo'.split()}
UJ_ENV.update({f: 'OUTDOOR' for f in 'kiyoshi sobi zen jasper osho joko xander yuki sero wren apollo daizen rena reva amore lana cavin alza indiana polo umi reno zeno loop liso totem kumo swing dojo'.split()})
def has(t, *pats): return any(re.search(p, t) for p in pats)

def kind(name, oc):
    t = name.lower(); o = (oc or '').lower()
    if has(t, r'deliver', r'installation', r'fixing charges', r'customi[sz]ation cost', r'special discount', r'sample kit'): return 'Services and charges', 'high'
    if has(t, r'dust cover', r'^back pillow', r'^base cushion', r'^cushion with', r'loose cushion$', r'\bhooks?\b', r'chain'): return 'Covers, cushions and spares', 'high'
    if has(t, r'fabric', r'flooring', r'neostein'): return 'Fabric and material', 'high'
    if has(t, r'pergola', r'pavill?ion', r'featured roof', r'^jumanji - structure'): return 'Pergola and structure', 'high'
    if has(t, r'stand') and not has(t, r'with stand', r'swing stand$') and not has(t, r'day ?bed - with'): return 'Swing stand', 'high'
    if has(t, r'swing stand'): return 'Swing stand', 'high'
    if has(t, r'swing', r'\bj[h]?ula\b', r'hammock') or has(o, r'swing') and not has(t, r'day ?bed'): return 'Swing', 'high'
    if has(t, r'day ?bed', r'birdnest', r'nido', r'igloo'): return 'Daybed', 'high'
    if has(t, r'lounger'): return 'Lounger', 'high'
    if has(t, r'relax', r'rocking'): return 'Relax and rocking chair', 'high'
    if has(t, r'lamp', r'light'): return 'Lamp and light', 'high'
    if has(t, r'planter', r'^belios', r'^borot', r'^corsa', r'^ruros', r'^leppo', r'^nivoli', r'^olezio', r'^nueso', r'^tagaro', r'^fubo', r'^rezelo', r'^pot \d') or has(o, r'planter'): return 'Planter', 'high'
    if has(o, r'artifact') or has(t, r'wall art', r'\bbird\b', r'horse', r'totem \d', r'pebble', r'candle', r'faces', r'boat', r'flamingo', r'human figure', r'glass bowl'): return 'Decor and art', 'high'
    if has(t, r'trolley'): return 'Trolley', 'high'
    if has(t, r'\bbed\b', r'cum bed'): return 'Bed', 'high'
    if has(t, r'bar (chair|stool|rotating)', r'rotating bar', r'bar stool'): return 'Bar chair', 'high'
    if has(t, r'bar table', r'outdoor bar', r'\bbt\b', r'counter', r'jw-bt'): return 'Bar table', 'high'
    if has(t, r'din+ing set', r'coffee set', r'concept dining'): return 'Dining set', 'high'
    if has(t, r'din+ing chair'): return 'Dining chair', 'high'
    if has(t, r'din+ing table', r'jw-dt', r'pole table', r'single-pole'): return 'Dining table', 'high'
    if has(t, r'- dt\b'): return 'Side table', 'medium'
    if has(t, r'cent(er|re) ?table', r'coffee table', r'\bct\b', r'lobby table', r'card table', r'logune table'): return 'Centre table', 'high'
    if has(t, r'side table', r'\bst\b', r'tripod', r'service table', r'bedside', r'pop-up table', r'table - st'): return 'Side table', 'high'
    if has(t, r'console', r'credenza', r'storage', r'tv unit', r'display', r'service station'): return 'Console and storage', 'high'
    if has(t, r'bench'): return 'Bench', 'high'
    if has(t, r'pouf', r'ottoman', r'puffy', r'stool'): return 'Ottoman and stool', 'high'
    if has(t, r'coffee chair', r'cafe chair'): return 'Lounge chair', 'high'
    if has(t, r'seater', r'sofa', r'sectional', r'l ?- ?shape', r'l shape', r'seating', r'high back', r'low back', r'^oliver$'): return 'Sofa', 'high'
    if has(t, r'woodlog', r'wood log') and not has(t, 'table'): return 'Bench', 'high'
    if has(t, r'woodlog', r'wood log', r'^gypsy'): return 'Centre table', 'medium'
    if has(t, r'^avatar square table', r'^nero table'): return 'Centre table', 'medium'
    if has(t, r'^moda od'): return 'Ottoman and stool', 'medium'
    if has(t, r'chair'): return 'Lounge chair', 'medium'
    if has(t, r'table'): return None, 'low'
    return None, 'low'

def family(name):
    t = name.lower()
    t = re.sub(r'^(liso urbano|minimal stroke)\s*-\s*', '', t); t = re.sub(r'^lu\s*-\s*', '', t)
    t = t.replace('cloud 9', 'cloud9').replace('charπ', 'charpi')
    if t.startswith('jw'): return 'jw'
    if t.startswith('sh-'): t = re.sub(r'^sh-(ms-)?', '', t)
    if t.startswith('dg '): return 'dg'
    if t.startswith('wood log') or t.startswith('woodlog'): return 'woodlog'
    m = re.match(r"[a-zé']+[0-9]*", t)
    w = (m.group(0) if m else 'item').replace('é', 'e').replace("'", '')
    return w

def brand_for(p, cat):
    t = p['name'].lower(); o = (oldcat.get(p['category_id']) or '').lower(); lg = (p['legacy_code'] or '').lower()
    cur = bcode.get(p['brand_id'])
    if cat in ('Swing', 'Swing stand') or (cat == 'Covers, cushions and spares' and has(t, 'swing')): return 'UJ', 'high'
    if cat == 'Daybed' and not has(t, 'orion'): return 'UJ', 'high'
    if cur: return cur, 'high'
    if has(t, r'^lu\s*-', r'\bliso\b', r'liso urbano') or has(o, r'liso urbano') or has(lg, r'liso', r'lu\s*-'): return 'LU', 'high'
    if has(t, r'\(ms\)'): return 'LU', 'medium'
    return 'MS', 'high'

def name_is_sh(t): return t.startswith('sh-') or t.startswith('sh ')
def collection_for(p, cat, fam, brand):
    t = p['name'].lower(); o = (oldcat.get(p['category_id']) or '').lower(); lg = (p['legacy_code'] or '').lower()
    if brand == 'UJ':
        if cat in ('Swing stand', 'Covers, cushions and spares'): return 'STANDS', 'high', 'Urban Jula stand or accessory'
        if cat == 'Daybed': return 'DAYBEDS', 'high', 'Urban Jula catalogue: daybeds'
        if has(t, r'\bnxt\b', r'\(od', r'\bod\b', r'outdoor') or has(o, r'outdoor'): return 'OUTDOOR', 'high', 'marked outdoor'
        if has(t, r'\(id', r'\bid\b', r'indoor') or has(o, r'indoor'): return 'INDOOR', 'high', 'marked indoor'
        if fam in UJ_ENV: return UJ_ENV[fam], 'high', 'Urban Jula catalogue'
        return 'OUTDOOR', 'medium', 'Urban Jula swing, indoor or outdoor not known'
    if brand == 'LU': return 'LUOUT', 'high', 'Liso Urbano'
    if cat in ('Services and charges', 'Fabric and material', 'Covers, cushions and spares'): return 'EXTRAS', 'high', 'service or spare'
    if cat == 'Planter': return 'PLANTERS', 'high', 'planter'
    if cat == 'Decor and art': return 'DECOR', 'high', 'decor'
    if cat == 'Pergola and structure': return ('TIMBERA' if fam == 'jumanji' else 'GEOMORA'), 'high', 'pergola'
    if fam == 'aster': return 'GEOMORA', 'medium', 'goes with the Aster pergola'
    if fam in ('jw', 'dg', 'kumo') or name_is_sh(t) or (fam not in PRICED and fam not in CAT_SEAT and fam not in CAT_FAMILY_ANY and cat not in ('Lounger',)):
        return 'CUSTOM', 'medium', 'one-off project piece (no price on any piece of this family)'
    if fam in CAT_FAMILY_ANY:
        c = CAT_FAMILY_ANY[fam]
        if fam == 'remon' and cat == 'Bar table': return 'AFTERHR', 'high', 'catalogue: After Hour'
        if fam == 'remon' and cat == 'Side table': return 'AUREN', 'high', 'catalogue: Auren (Lagori set)'
        return c, 'high', 'catalogue page'
    if cat in ('Bar chair', 'Bar table'): return 'AFTERHR', ('high' if fam in ('lunar', 'tao', 'cavin') else 'medium'), 'catalogue: bar sets'
    if cat in ('Dining chair', 'Dining table', 'Dining set'):
        if fam in ('jw', 'dg', 'kumo', 'koe', 'poli', 'single', 'square', 'rectangle', 'kasoi'): return 'CUSTOM', 'medium', 'project dining piece'
        return 'ALFRESCO', ('high' if fam in ('tao', 'lunar', 'trapeze') else 'medium'), 'dining'
    if fam == 'trapeze': return 'ARDENZA', 'high', 'catalogue page'
    if cat in ('Lounger', 'Relax and rocking chair', 'Daybed'):
        if fam == 'charpi': return 'LOOMA', 'high', 'catalogue page'
        return 'HAVEN', 'medium', 'lounge piece'
    if cat in ('Lamp and light', 'Trolley'): return 'ARDENZA', 'medium', 'accent piece'
    if fam in CAT_SEAT and cat in ('Sofa', 'Centre table', 'Side table', 'Ottoman and stool', 'Bench', 'Lounge chair'):
        if fam == 'tao' and cat == 'Lounge chair': return 'AUREN', 'medium', 'catalogue'
        return CAT_SEAT[fam], 'high', 'catalogue page'
    if cat == 'Bed': return 'INDOOR', 'medium', 'bed'
    if cat == 'Console and storage': return ('INDOOR' if has(t, r'tv|wall|credenza|display|dining console') else 'ARDENZA'), 'medium', 'console'
    if cat == 'Bench' and has(t, r'woodlog|wood log'): return 'TIMBERA', 'high', 'woodlog'
    if cat == 'Lounge chair' and has(t, r'coffee chair|cafe chair'): return 'AUREN', 'medium', 'coffee chair'
    if has(o, r'indoor|^indoor') or has(t, r'\(id\)|\bid\b') or has(lg, r'indoor|\(\s*id\s*\)'): return 'INDOOR', 'medium', 'marked indoor'
    return None, 'low', 'not in the catalogue: pick Looma, Forma or another collection'

def code_kind(name, cat):
    t = name.lower()
    if cat == 'Sofa':
        if has(t, r'l ?- ?shape', r'l shape', r'l-? sofa', r'\bc\b.*sofa'): return 'L'
        m = re.search(r'(\d|single|one|two|three|four|five)[ -]?seat', t)
        if m: return {'single': '1', 'one': '1', 'two': '2', 'three': '3', 'four': '4', 'five': '5'}.get(m.group(1), m.group(1)) + 'S'
        if has(t, r'high back'): return '1S-HB'
        if has(t, r'low back'): return '1S-LB'
        return 'SOFA'
    if cat == 'Swing':
        m = re.search(r'(single|one|two|three|\d)[ -]?seat', t)
        if m: return 'SW' + {'single': '1', 'one': '1', 'two': '2', 'three': '3'}.get(m.group(1), m.group(1))
        return 'SW'
    if cat == 'Planter':
        m = re.search(r'(\d{2,4})', t)
        return 'PL' + (m.group(1) if m else '')
    return CATS[cat][0]

def tags(name):
    t = name.lower(); out = []
    for pat, tg in [(r'\brb\b', 'RB'), (r'\bfb\b', 'FB'), (r'\(?od\b|outdoor', 'OD'), (r'\(id\)|\bid\b|indoor', 'ID'), (r'rect', 'RECT'),
                    (r'round', 'RND'), (r'square', 'SQ'), (r'oval', 'OVAL'), (r'\bbig\b', 'BIG'), (r'small|\(s\)', 'SM'),
                    (r'\blu\b', 'LU'), (r'\bal\b|alumin', 'AL'), (r'stone', 'STONE'), (r'wooden|wood finish', 'WD'), (r'melamine', 'MEL'), (r'\bpu\b', 'PU'), (r'wicker', 'WKR')]:
        if re.search(pat, t) and tg not in out: out.append(tg)
    return out

PRICED = set(family(p['name']) for p in P if (p['mrp'] or 0) > 1)
used = set(['UJ-AKIRA-SWING'])
rows = []
for p in P:
    oc = oldcat.get(p['category_id'])
    cat, cconf = kind(p['name'], oc)
    fam = family(p['name'])
    brand, bconf = brand_for(p, cat) if cat else (bcode.get(p['brand_id']) or 'MS', 'medium')
    coll, lconf, why = collection_for(p, cat, fam, brand) if cat else (None, 'low', 'kind of product unclear')
    code = p['code']
    if not code and cat:
        famc = re.sub(r'[^A-Z0-9]', '', fam.upper())[:10] or 'ITEM'
        if cat in ('Services and charges', 'Fabric and material', 'Covers, cushions and spares', 'Decor and art'):
            slug = re.sub(r'\b(for|with|and|the|of|a)\b', ' ', p['name'], flags=re.I).upper()
            slug = re.sub(r'[^A-Z0-9]+', '-', slug).strip('-')[:22].strip('-')
            base = brand + '-' + CATS[cat][0] + '-' + slug
        elif fam in ('jw', 'dg'):
            base = brand + '-' + re.sub(r'[^A-Z0-9]+', '-', p['name'].upper()).strip('-')[:24]
        else:
            parts = [brand, famc, code_kind(p['name'], cat)] + [x for x in tags(p['name']) if not (x == 'LU' and brand == 'LU')]
            base = '-'.join([x for x in parts if x])
        code = base; n = 2
        while code in used: code = base + '-' + str(n); n += 1
        used.add(code)
    ck = code_kind(p['name'], cat) if cat else None
    cp = CAT_PRICE.get((fam, ck)) or CAT_PRICE.get((fam, (ck or '')[:2]))
    pnote = ''
    if cp and p['mrp'] and abs(cp - p['mrp']) > 1 and coll not in (None,) and brand == 'MS': pnote = 'catalogue says %d' % cp
    rows.append(dict(id=p['id'], name=p['name'], old_cat=oc or '', old_brand=bcode.get(p['brand_id']) or '', mrp=p['mrp'],
                     cat=cat, cat_conf=cconf, brand=brand, brand_conf=bconf, coll=coll, coll_name=COLLS.get((brand, coll), ('',))[0] if coll else '',
                     coll_conf=lconf, why=why, code=code, had_code=bool(p['code']), price_note=pnote, legacy=p['legacy_code'] or ''))
json.dump(dict(rows=rows, cats=CATS, colls={'%s|%s' % k: v for k, v in COLLS.items()}), open(D + '/plan.json', 'w'), indent=1)
c = collections.Counter
print('rows', len(rows))
print('cat', c(r['cat_conf'] for r in rows), 'none', sum(not r['cat'] for r in rows))
print('coll', c(r['coll_conf'] for r in rows))
print('brand', c(r['brand'] for r in rows))
print(c(r['cat'] for r in rows).most_common())
print(c((r['brand'], r['coll']) for r in rows).most_common())
print('price notes', sum(bool(r['price_note']) for r in rows))
