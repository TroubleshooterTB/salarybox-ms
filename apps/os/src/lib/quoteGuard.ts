// Quote guard: the built-in checks that stop silly mistakes on quotations.
// The server (os_quote_check) enforces the "stop" items when a quote is sent; this file shows the same
// rules while the salesperson types, plus gentler "check" items (units, spelling, materials, validity)
// that they tick off before sending. Sizes are kept in millimetres, like the catalogue.

export type Dims = Record<string, string | number | null | undefined>;
export interface TopRule { material: 'glass' | 'stone' | 'wood' | 'other'; fit: 'overhang' | 'flush' | 'inset'; min_mm: number; max_mm: number }
export type Level = 'stop' | 'check';
export interface Issue { level: Level; code: string; item: number | null; text: string; key?: string }

export const FRAME_KEYS = ['l', 'w', 'h', 'sh', 'bh', 'dia'] as const;
export const SIZE_LABEL: Record<string, string> = {
  l: 'Length', w: 'Depth', h: 'Height', sh: 'Seat height', bh: 'Back height', dia: 'Diameter',
  top_l: 'Top length', top_w: 'Top depth', top_dia: 'Top diameter',
};
export const TOP_MATERIAL: Record<string, string> = { glass: 'Glass', stone: 'Stone', wood: 'Wood', other: 'Top' };

export const num = (v: unknown): number | null => {
  if (v === null || v === undefined || v === '') return null;
  const n = Number(String(v).trim());
  return Number.isFinite(n) ? n : null;
};

// Text checks; the same patterns as os_text_has_size / os_text_has_terms on the server
const SIZE_RE = [
  /(^|[^a-z])(l|w|h|d|sh|bh|dia|length|width|depth|height|size|diameter|dimensions?)\s*(?:[-=.]|:)?\s*[0-9]{2,4}/i,
  /[0-9]{3,4}\s*(mm|cm)/i,
  /[0-9]{3,4}\s*[x×*]\s*[0-9]{3,4}/i,
];
const WEAK_SIZE_RE = [/[0-9]+\s*(inch|inches|"|ft|feet|cm|mm)/i, /[0-9]{2}\s*[x×*]\s*[0-9]{2}/i];
const TERMS_RE = /(advance|payment|balance|instal+ments?|cheque|credit|warranty|guarantee|validity|valid (till|until|for|upto)|cancel|refund|lead ?time|[0-9]+\s*%|[0-9]+\s*(days|weeks|months))/i;
export const hasSize = (t?: string | null) => !!t && SIZE_RE.some((r) => r.test(t));
export const hasWeakSize = (t?: string | null) => !!t && !hasSize(t) && WEAK_SIZE_RE.some((r) => r.test(t));
export const hasTerms = (t?: string | null) => !!t && TERMS_RE.test(t);

/** Catalogue text without its size lines: the size printed is always the one in the size boxes. */
export function stripSizes(t?: string | null): string {
  if (!t) return '';
  return t.split(/\r?\n/).filter((ln) => !hasSize(ln)).join('\n').replace(/\n{3,}/g, '\n\n').trim();
}

/** Sizes typed in old text ("L- 910 W - 600 H -400mm", "Dia 457 * H 457mm") turned into size boxes. */
export function parseSize(t?: string | null): Dims | null {
  if (!t) return null;
  const out: Dims = {};
  const grab = (re: RegExp) => { const m = t.match(re); return m ? Number(m[m.length - 1]) : null; };
  const pairs: [string, RegExp][] = [
    ['sh', /(?:^|[^a-z])(?:sh|seat\s*height)\s*(?:[-=.]|:)?\s*([0-9]{2,4})/i],
    ['bh', /(?:^|[^a-z])(?:bh|back\s*height)\s*(?:[-=.]|:)?\s*([0-9]{2,4})/i],
    ['dia', /(?:^|[^a-z])(?:dia|diameter|ø)\s*(?:[-=.]|:)?\s*([0-9]{2,4})/i],
    ['l', /(?:^|[^a-z])(?:l|length)\s*(?:[-=.]|:)?\s*([0-9]{2,4})/i],
    ['w', /(?:^|[^a-z])(?:w|d|width|depth)\s*(?:[-=.]|:)?\s*([0-9]{2,4})/i],
    ['h', /(?:^|[^a-z])(?:h|height)\s*(?:[-=.]|:)?\s*([0-9]{2,4})/i],
  ];
  for (const [k, re] of pairs) { const v = grab(re); if (v) out[k] = v; }
  if (!Object.keys(out).length) {
    const m = t.match(/([0-9]{3,4})\s*[x×*]\s*([0-9]{3,4})(?:\s*[x×*]\s*([0-9]{3,4}))?/);
    if (m) { out.l = Number(m[1]); out.w = Number(m[2]); if (m[3]) out.h = Number(m[3]); }
  }
  if (!Object.keys(out).length) return null;
  const factor = /inch|"/i.test(t) ? 25.4 : /cm/i.test(t) && !/mm/i.test(t) ? 10 : 1;
  if (factor !== 1) for (const k of Object.keys(out)) out[k] = Math.round(Number(out[k]) * factor);
  return out;
}

/** "L 950 × D 750 × H 300 mm, seat height 425 mm" — the one size the customer sees. */
export function sizeText(d?: Dims | null): string {
  if (!d) return '';
  const g = (k: string) => num(d[k]);
  const main = g('dia') ? [`Ø ${g('dia')}`, g('h') ? `H ${g('h')}` : null] : [g('l') ? `L ${g('l')}` : null, g('w') ? `D ${g('w')}` : null, g('h') ? `H ${g('h')}` : null];
  const parts = main.filter(Boolean) as string[];
  const extra = [g('sh') ? `seat height ${g('sh')} mm` : null, g('bh') ? `back height ${g('bh')} mm` : null].filter(Boolean);
  if (!parts.length && !extra.length) return '';
  return [parts.length ? `${parts.join(' × ')} mm` : null, ...extra].filter(Boolean).join(', ');
}

export function topText(d?: Dims | null, material?: string | null): string {
  if (!d) return '';
  const name = `${TOP_MATERIAL[material || 'glass'] || 'Top'} top`;
  if (num(d.top_dia)) return `${name}: Ø ${num(d.top_dia)} mm`;
  if (num(d.top_l)) return `${name}: ${num(d.top_l)}${num(d.top_w) ? ` × ${num(d.top_w)}` : ''} mm`;
  return '';
}

/** Which size boxes a line shows: the catalogue's own, or length/depth/height for a custom item */
export function sizeKeys(cat?: Dims | null, line?: Dims | null): string[] {
  const has = (d: Dims | null | undefined, k: string) => !!d && num(d[k]) !== null;
  const keys = FRAME_KEYS.filter((k) => has(cat, k) || has(line, k));
  if (keys.length) return keys;
  return ['l', 'w', 'h'];
}

export const usesDia = (cat?: Dims | null, line?: Dims | null) => num(line?.dia) !== null || (num(cat?.dia) !== null && num(line?.l) === null);

export function ruleText(r: TopRule): string {
  const m = (TOP_MATERIAL[r.material] || 'Top').toLowerCase();
  if (r.fit === 'overhang') return `The ${m} top is ${r.min_mm}–${r.max_mm} mm bigger than the frame on each side`;
  if (r.fit === 'inset') return `The ${m} top is ${r.min_mm}–${r.max_mm} mm smaller than the frame on each side (set in)`;
  return `The ${m} top is the same size as the frame`;
}

/** The top size that fits a frame (middle of the allowed range) */
export function topSuggest(r: TopRule, frame: Dims): Dims | null {
  const side = r.fit === 'flush' ? 0 : ((r.min_mm + r.max_mm) / 2) * (r.fit === 'inset' ? -1 : 1);
  const round = (v: number) => Math.round(v / 5) * 5;
  if (num(frame.dia)) return { top_dia: round(num(frame.dia)! + 2 * side) };
  if (num(frame.l)) return { top_l: round(num(frame.l)! + 2 * side), ...(num(frame.w) ? { top_w: round(num(frame.w)! + 2 * side) } : {}) };
  return null;
}

const sideBad = (r: TopRule, side: number) => {
  if (r.fit === 'overhang') return side < r.min_mm - 0.5 || side > r.max_mm + 0.5;
  if (r.fit === 'inset') return -side < r.min_mm - 0.5 || -side > r.max_mm + 0.5;
  return Math.abs(side) > Math.max(r.max_mm, 0) + 0.5;
};

/** A typed number that looks like the wrong unit compared with the catalogue */
export function unitHint(v: number | null, cat: number | null): { text: string; fix: number } | null {
  if (!v || !cat) return null;
  const near = (a: number) => Math.abs(a - cat) / cat <= 0.12;
  if (v === cat) return null;
  if (near(v * 10)) return { text: `looks like centimetres. Did you mean ${Math.round(v * 10)} mm?`, fix: Math.round(v * 10) };
  if (near(v * 25.4)) return { text: `looks like inches. ${v}" is ${Math.round(v * 25.4)} mm.`, fix: Math.round(v * 25.4) };
  if (near(v / 10)) return { text: `has one zero too many? Did you mean ${Math.round(v / 10)} mm?`, fix: Math.round(v / 10) };
  return null;
}

export interface GuardLine {
  item: number; name: string; isCatalogue: boolean; description: string; catName?: string | null;
  cat?: Dims | null; dims: Dims; rule?: TopRule | null; note: string; unitMrp: number; hasCost: boolean; isService?: boolean;
  qty: number; setQty: number; sets: number; slotsShown: number; slotsChosen: number;
}

export interface SizeState { key: string; cat: number | null; value: number | null; pct: number | null; far: boolean; hint: ReturnType<typeof unitHint> }

export function sizeState(l: Pick<GuardLine, 'cat' | 'dims'>, tol: number): SizeState[] {
  return sizeKeys(l.cat, l.dims).map((k) => {
    const c = num(l.cat?.[k]); const v = num(l.dims[k]);
    const pct = c && v !== null && v !== c ? ((v - c) / c) * 100 : null;
    return { key: k, cat: c, value: v, pct, far: pct !== null && Math.abs(pct) > tol, hint: unitHint(v, c) };
  });
}

/** Every issue for one line, live as the salesperson types */
export function lineIssues(l: GuardLine, tol: number): Issue[] {
  const out: Issue[] = [];
  const who = `Item ${l.item} (${l.name})`;
  const add = (level: Level, code: string, text: string, key?: string) => out.push({ level, code, item: l.item, text: `${who}: ${text}`, key });
  if (hasSize(l.description)) add('stop', 'size_in_text', 'the description has a size typed in. Put sizes only in the size boxes, so the customer sees one size.');
  if (hasSize(l.note)) add('stop', 'size_in_note', 'the customisation note has a size in it. Change the size boxes instead, so the customer sees one size.');
  else if (hasWeakSize(l.note)) add('check', 'size_maybe', 'the customisation note has a measurement. Make sure it is not the product size (that goes in the size boxes).');
  if (hasTerms(l.note)) add('stop', 'terms_in_note', 'the customisation note has payment, discount or other terms in it. Use the discount box and the payment terms instead.');
  if (!l.isCatalogue && l.unitMrp <= 0) add('stop', 'no_price', 'a custom item has no price. Ask Costing for one.');
  if (l.isCatalogue && !l.isService && l.unitMrp <= 1) add('stop', 'token_price', `the price is only ₹${l.unitMrp}. This product has no real price yet. Ask Costing for the price, then type it in.`);
  if (l.isCatalogue && l.catName && l.description.trim() && l.description.trim() !== l.catName.trim() && !hasSize(l.description)) {
    add('check', 'desc_changed', 'the description is not the catalogue text. Use the catalogue text unless the customer asked for a change.');
  }

  const states = sizeState(l, tol);
  let changed = false, far = false;
  for (const s of states) {
    if (s.hint) add('check', 'unit', `${SIZE_LABEL[s.key].toLowerCase()} ${s.value} ${s.hint.text}`, s.key);
    if (s.pct !== null) { changed = true; if (s.far) far = true; }
  }
  const h = num(l.dims.h) ?? num(l.cat?.h), sh = num(l.dims.sh) ?? num(l.cat?.sh), bh = num(l.dims.bh) ?? num(l.cat?.bh);
  if (sh && bh && sh >= bh) add('check', 'sense', `the seat height (${sh}) is not lower than the back height (${bh}).`);
  if (sh && h && sh >= h) add('check', 'sense', `the seat height (${sh}) is not lower than the height (${h}).`);
  if (far && !l.hasCost) add('stop', 'size_costing', `the size is more than ${tol}% away from the catalogue. Ask Costing for the price of this size first.`);
  if (changed && !String(l.dims.why || '').trim()) add('stop', 'size_reason', 'the size is changed from the catalogue. Say why (fits the space, customer asked…).');

  if (l.rule) {
    const r = l.rule;
    const fr = (k: string) => num(l.dims[k]) ?? num(l.cat?.[k]);
    const dia = fr('dia'), L = fr('l'), W = fr('w');
    const tD = num(l.dims.top_dia), tL = num(l.dims.top_l), tW = num(l.dims.top_w);
    const m = (TOP_MATERIAL[r.material] || 'Top').toLowerCase();
    if ((dia !== null && tD === null) || (dia === null && (tL === null || (W !== null && tW === null)))) {
      add('stop', 'top_missing', `enter the ${m} top size.`);
    } else {
      const bad = dia !== null ? sideBad(r, (tD! - dia) / 2)
        : (L !== null && sideBad(r, (tL! - L) / 2)) || (W !== null && tW !== null && sideBad(r, (tW - W) / 2));
      if (bad) {
        const sug = topSuggest(r, { l: L, w: W, dia });
        add('stop', 'top_fit', `the ${m} top does not fit the frame. ${ruleText(r)}${sug ? `: about ${topText(sug, r.material).replace(/^.*: /, '')}` : ''}.`);
      }
    }
  }

  if (l.isCatalogue && l.slotsShown > 0 && l.slotsChosen === 0) add('check', 'materials', 'no materials chosen yet. Fine for a first quote; the customer picks them before the order.');
  if (l.sets > 0 && l.setQty !== l.qty) add('check', 'sets_qty', `finish choices cover ${l.setQty} of ${l.qty} pieces.`);
  return out;
}

// ── Spelling: words close to (but not) the words we use every day, with the right spelling
const VOCAB = `aluminium aluminum powder coating coated texture matt matte glossy gloss finish wicker rope rehau agora fabric fabrics
cushion cushions pillow pillows piping foam density seat seater seaters single double three four sofa sofas sectional
lounger loungers daybed daybeds swing swings stand stands chair chairs armchair dining table tables centre center coffee side bar stool
stools bench benches ottoman pouf planter planters lamp lamps pergola gazebo umbrella cabinet console shelf bed
glass toughened tempered frosted clear tinted stone marble granite quartz ceramic tile tiles wood wooden teak acacia oak walnut ash
sheesham mango plywood veneer laminate polish polished melamine lacquer stain natural honey walnut weave woven weaving pattern
outdoor indoor balcony terrace garden poolside lobby living room bedroom lounge hotel resort villa
customisation customization customised customized extra additional optional upgrade colour color shade shades swatch
round square rectangle rectangular oval curved corner left right with without including installation delivery hanging chain
ceiling hook mechanism canopy rain cover covers waterproof weatherproof stainless steel mild brass hardware handle legs leg base back
armrest arms frame frames top tops thickness grey gray black white beige brown cream ivory charcoal olive green blue navy maroon
orange yellow mustard sand taupe minimal stroke urban jula liso urbano premium project series collection suave metro
quotation selection primary option options please kindly note same similar sample approved approval customer client`;
const COMMON = `the and for with that this from have will your our you are not but all can was one two three four five six seven eight nine ten
also into only more some than then them they there these those what when where which while who why how out over under about after
before between both each few many most other such very just like make made need needs want wants used use same good well best
new old big small large long short high low half full open close per set sets pair pairs piece pieces item items unit units
size sizes length width depth height wide deep tall inch inches feet foot meter metre meters metres more less fits fit space
room area shown show shows look looks like keep kept give given take taken send sent call called told tell said says asked ask
ready later soon today week month year time date order orders quote quoted price prices cost costs rate rates total
thank thanks visit visiting visited showroom family home house office project site team sharing shared share number name
mister madam sir dear regards hello team welcome during again every there their here hers his him her its yours ours`;
const WORDS = new Set(VOCAB.split(/\s+/).filter(Boolean));
const DICT = new Set([...WORDS, ...COMMON.split(/\s+/).filter(Boolean)]);
const KNOWN_TYPOS: Record<string, string> = {
  dinning: 'dining', cusion: 'cushion', cushon: 'cushion', cusions: 'cushions', alluminium: 'aluminium', alumunium: 'aluminium',
  aluminuim: 'aluminium', wiker: 'wicker', wickar: 'wicker', toughned: 'toughened', tuffened: 'toughened', teek: 'teak',
  polsh: 'polish', pollish: 'polish', fabirc: 'fabric', fabrik: 'fabric', powdercoating: 'powder coating', pillo: 'pillow',
  sofaa: 'sofa', chiar: 'chair', tabel: 'table', tabels: 'tables', centre_table: 'centre table', marbel: 'marble', granit: 'granite',
  matress: 'mattress', colur: 'colour', coluor: 'colour', instalation: 'installation',
  installtion: 'installation', delievery: 'delivery', delivary: 'delivery', ceilling: 'ceiling', hangging: 'hanging', stainles: 'stainless',
};
function dist(a: string, b: string, max: number) {
  if (Math.abs(a.length - b.length) > max) return max + 1;
  const prev = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i++) {
    let diag = prev[0]; prev[0] = i; let best = prev[0];
    for (let j = 1; j <= b.length; j++) {
      const tmp = prev[j];
      prev[j] = Math.min(prev[j] + 1, prev[j - 1] + 1, diag + (a[i - 1] === b[j - 1] ? 0 : 1));
      diag = tmp; best = Math.min(best, prev[j]);
    }
    if (best > max) return max + 1;
  }
  return prev[b.length];
}
/** Likely spelling mistakes in a text, with the suggested spelling. `extra` are names from the catalogue and finishes. */
export function spellIssues(t: string | null | undefined, extra: Iterable<string> = []): { word: string; fix: string }[] {
  if (!t) return [];
  const ok = new Set(DICT); const near = new Set([...WORDS, ...[...DICT].filter((x) => x.length >= 5)]);
  for (const w of extra) for (const x of w.toLowerCase().split(/[^a-z]+/)) if (x.length > 2) { ok.add(x); near.add(x); }
  const seen = new Set<string>(); const out: { word: string; fix: string }[] = [];
  for (const raw of t.match(/[A-Za-z]{4,}/g) || []) {
    const w = raw.toLowerCase();
    if (seen.has(w) || ok.has(w) || ok.has(w.replace(/s$/, ''))) continue;
    seen.add(w);
    if (KNOWN_TYPOS[w]) { out.push({ word: raw, fix: KNOWN_TYPOS[w] }); continue; }
    // names (capital letter) and short words are left to the browser's own spell check
    if (w.length < 5 || /^[A-Z]/.test(raw)) continue;
    const max = w.length >= 8 ? 2 : 1;
    let fix = ''; let best = max + 1;
    for (const d of near) { if (d.length < 4) continue; const x = dist(w, d, max); if (x < best) { best = x; fix = d; if (x === 1) break; } }
    if (fix && best <= max) out.push({ word: raw, fix });
  }
  return out;
}

export function scheduleText(stages: { pct: number; label: string }[]): string {
  const parts = stages.filter((s) => Number(s.pct) > 0).map((s) => `${Number(s.pct)}% ${s.label}`);
  return parts.length ? `Payment: ${parts.join(', ')}.` : '';
}

/** The brand terms with this quote's own values filled in; the advance line is replaced by the payment terms */
export function fillTerms(terms: string[], v: { validUntil: string; advancePct: number; gstIncl: boolean; brand: string; validityDays: string; payment: string }): string[] {
  return terms.map((t) => {
    if (v.payment && /\{advance_pct\}/.test(t)) return v.payment;
    return t.replaceAll('{valid_until}', v.validUntil).replaceAll('{advance_pct}', String(v.advancePct))
      .replaceAll('{gst_mode}', v.gstIncl ? 'include GST' : 'exclude GST (added at the applicable rate)')
      .replaceAll('{brand}', v.brand).replaceAll('{validity_days}', v.validityDays);
  });
}
