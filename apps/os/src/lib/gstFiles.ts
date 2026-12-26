// Read GSTR-2B (portal JSON or Excel) and a Tally purchase register (Excel) into plain rows, in the browser.
import * as XLSX from 'xlsx';

export interface GstRow {
  gstin: string | null; party: string | null; doc_type: 'inv' | 'cn' | 'dn'; doc_no: string | null; doc_date: string | null;
  taxable: number; igst: number; cgst: number; sgst: number; cess: number; total: number | null; itc_available?: boolean | null; reason?: string | null;
}

const num = (v: unknown) => {
  if (v === null || v === undefined || v === '') return 0;
  if (typeof v === 'number') return v;
  const n = Number(String(v).replace(/[₹,\s]/g, '').replace(/^\((.*)\)$/, '-$1'));
  return Number.isFinite(n) ? n : 0;
};
const MON: Record<string, number> = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
export function isoDate(v: unknown): string | null {
  if (!v) return null;
  if (v instanceof Date && !isNaN(v.getTime())) return `${v.getFullYear()}-${String(v.getMonth() + 1).padStart(2, '0')}-${String(v.getDate()).padStart(2, '0')}`;
  if (typeof v === 'number') { const d = XLSX.SSF.parse_date_code(v); return d ? `${d.y}-${String(d.m).padStart(2, '0')}-${String(d.d).padStart(2, '0')}` : null; }
  const s = String(v).trim();
  let m = s.match(/^(\d{4})-(\d{2})-(\d{2})/); if (m) return `${m[1]}-${m[2]}-${m[3]}`;
  m = s.match(/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})$/);
  if (m) { const y = m[3].length === 2 ? 2000 + Number(m[3]) : Number(m[3]); return `${y}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`; }
  m = s.match(/^(\d{1,2})[-\s]([A-Za-z]{3})[A-Za-z]*[-\s](\d{2,4})$/);
  if (m && MON[m[2].toLowerCase()]) { const y = m[3].length === 2 ? 2000 + Number(m[3]) : Number(m[3]); return `${y}-${String(MON[m[2].toLowerCase()]).padStart(2, '0')}-${m[1].padStart(2, '0')}`; }
  return null;
}
const yes = (v: unknown) => (v === undefined || v === null || v === '' ? null : /^(y|yes|true)$/i.test(String(v).trim()));

/** Several lines of one bill (one per tax rate) become one row. */
function merge(rows: GstRow[]): GstRow[] {
  const by = new Map<string, GstRow>();
  for (const r of rows) {
    const k = `${r.gstin || r.party}|${r.doc_type}|${(r.doc_no || '').toUpperCase()}`;
    const o = by.get(k);
    if (!o) { by.set(k, { ...r }); continue; }
    o.taxable += r.taxable; o.igst += r.igst; o.cgst += r.cgst; o.sgst += r.sgst; o.cess += r.cess;
    if (r.total && (!o.total || r.total > o.total)) o.total = r.total;
    if (r.itc_available === false) o.itc_available = false;
  }
  return [...by.values()].map((r) => ({ ...r, taxable: Math.round(r.taxable * 100) / 100 }));
}

// ── GSTR-2B ─────────────────────────────────────────────────────────────────────────────────────────────
type J = Record<string, unknown>;
function from2bJson(j: J): GstRow[] {
  const doc = ((j.data as J)?.docdata || j.docdata || (j.data as J)) as J;
  if (!doc) throw new Error('This is not a GSTR-2B file from the GST portal');
  const out: GstRow[] = [];
  type Tax = { taxable: number; igst: number; cgst: number; sgst: number; cess: number };
  const sum = (o: J, items?: J[]): Tax => {
    const src = items && items.length ? items : [o];
    return src.reduce<Tax>((a, x) => ({ taxable: a.taxable + num(x.txval), igst: a.igst + num(x.igst), cgst: a.cgst + num(x.cgst), sgst: a.sgst + num(x.sgst), cess: a.cess + num(x.cess) }),
      { taxable: 0, igst: 0, cgst: 0, sgst: 0, cess: 0 });
  };
  for (const s of ((doc.b2b as J[]) || [])) {
    for (const inv of ((s.inv as J[]) || [])) {
      out.push({ gstin: String(s.ctin || ''), party: (s.trdnm as string) || null, doc_type: 'inv', doc_no: String(inv.inum || ''), doc_date: isoDate(inv.dt),
        ...sum(inv, inv.items as J[]), total: num(inv.val) || null, itc_available: yes(inv.itcavl), reason: (inv.rsn as string) || null });
    }
  }
  for (const s of ((doc.cdnr as J[]) || [])) {
    for (const nt of ((s.nt as J[]) || [])) {
      out.push({ gstin: String(s.ctin || ''), party: (s.trdnm as string) || null, doc_type: String(nt.typ).toUpperCase() === 'D' ? 'dn' : 'cn',
        doc_no: String(nt.ntnum || ''), doc_date: isoDate(nt.dt), ...sum(nt, nt.items as J[]), total: num(nt.val) || null, itc_available: yes(nt.itcavl), reason: (nt.rsn as string) || null });
    }
  }
  return out;
}

function sheetRows(ws: XLSX.WorkSheet): unknown[][] {
  return XLSX.utils.sheet_to_json(ws, { header: 1, raw: true, defval: '' }) as unknown[][];
}
/** Find the header row (with the row above or below when headings span two rows) and give each column a lower-case name. */
function headers(rows: unknown[][], must: RegExp[]): { at: number; names: string[] } | null {
  for (let i = 0; i < Math.min(rows.length, 30); i++) {
    const r = rows[i].map((c) => String(c ?? '').toLowerCase().replace(/\s+/g, ' ').trim());
    const joined = r.join(' | ');
    if (!must.every((m) => m.test(joined))) continue;
    const next = (rows[i + 1] || []).map((c) => String(c ?? '').toLowerCase().trim());
    const prev = (rows[i - 1] || []).map((c) => String(c ?? '').toLowerCase().trim());
    const twoRow = next.filter((c) => /tax|value|number|date|cess/.test(c)).length >= 3 && next.some((c) => c && !/^\d/.test(c));
    const names = r.map((c, k) => `${prev[k] || ''} ${c} ${twoRow ? next[k] || '' : ''}`.trim());
    return { at: twoRow ? i + 1 : i, names };
  }
  return null;
}
const col = (names: string[], ...pats: RegExp[]) => {
  for (const p of pats) { const k = names.findIndex((n) => p.test(n)); if (k >= 0) return k; }
  return -1;
};

function from2bExcel(wb: XLSX.WorkBook): GstRow[] {
  const out: GstRow[] = [];
  for (const name of wb.SheetNames) {
    const lower = name.toLowerCase();
    const isNote = /cdnr/.test(lower);
    if (!/^b2b/.test(lower) || /b2ba|amend|cdnra/.test(lower)) continue;
    const rows = sheetRows(wb.Sheets[name]);
    const h = headers(rows, [/gstin/, isNote ? /note/ : /invoice/]);
    if (!h) continue;
    const n = h.names;
    const c = {
      gstin: col(n, /gstin/), party: col(n, /trade|legal name|name/), no: col(n, isNote ? /note number|note no/ : /invoice number|invoice no/),
      type: col(n, /note type/), date: col(n, isNote ? /note date/ : /invoice date/), val: col(n, isNote ? /note value/ : /invoice value/),
      taxable: col(n, /taxable value/), igst: col(n, /integrated tax/, /igst/), cgst: col(n, /central tax/, /cgst/), sgst: col(n, /state\/ut tax/, /state tax/, /sgst/),
      cess: col(n, /cess/), itc: col(n, /itc availability|itc available/), reason: col(n, /reason/),
    };
    if (c.gstin < 0 || c.no < 0) continue;
    for (const r of rows.slice(h.at + 1)) {
      const g = String(r[c.gstin] ?? '').trim();
      if (!/^\d{2}[A-Z0-9]{13}$/i.test(g)) continue;
      out.push({ gstin: g.toUpperCase(), party: c.party >= 0 ? String(r[c.party] || '') || null : null,
        doc_type: isNote ? (/debit/i.test(String(r[c.type] ?? '')) ? 'dn' : 'cn') : 'inv', doc_no: String(r[c.no] ?? '').trim(), doc_date: isoDate(r[c.date]),
        taxable: num(r[c.taxable]), igst: c.igst >= 0 ? num(r[c.igst]) : 0, cgst: c.cgst >= 0 ? num(r[c.cgst]) : 0, sgst: c.sgst >= 0 ? num(r[c.sgst]) : 0,
        cess: c.cess >= 0 ? num(r[c.cess]) : 0, total: c.val >= 0 ? num(r[c.val]) || null : null,
        itc_available: c.itc >= 0 ? yes(r[c.itc]) : null, reason: c.reason >= 0 ? String(r[c.reason] || '') || null : null });
    }
  }
  return out;
}

export async function read2B(file: File): Promise<GstRow[]> {
  const name = file.name.toLowerCase();
  let rows: GstRow[];
  if (name.endsWith('.json') || file.type === 'application/json') {
    rows = from2bJson(JSON.parse(await file.text()) as J);
  } else {
    rows = from2bExcel(XLSX.read(await file.arrayBuffer(), { type: 'array', cellDates: true }));
  }
  rows = merge(rows.filter((r) => r.doc_no));
  if (!rows.length) throw new Error('No bills found. Use the GSTR-2B JSON or Excel downloaded from the GST portal.');
  return rows;
}

// ── Tally purchase register ─────────────────────────────────────────────────────────────────────────────
export async function readRegister(file: File): Promise<GstRow[]> {
  const wb = XLSX.read(await file.arrayBuffer(), { type: 'array', cellDates: true });
  const out: GstRow[] = [];
  for (const name of wb.SheetNames) {
    const rows = sheetRows(wb.Sheets[name]);
    const h = headers(rows, [/date/, /particulars|party|supplier|name/]);
    if (!h) continue;
    const n = h.names;
    const c = {
      date: col(n, /supplier invoice date|bill date|invoice date/, /^date$|\bdate\b/), party: col(n, /particulars|party name|supplier name|party|supplier/),
      no: col(n, /supplier invoice no|supplier inv|bill no|invoice no|reference no|ref no/, /voucher no/), gstin: col(n, /gstin/),
      taxable: col(n, /taxable|assessable/, /^value$|\bvalue\b/), total: col(n, /gross total|invoice value|total amount|^total$|\btotal\b/),
      vtype: col(n, /voucher type/),
    };
    const sumCols = (r: unknown[], p: RegExp) => n.reduce((a, nm, k) => (p.test(nm) ? a + num(r[k]) : a), 0);
    if (c.date < 0 || c.party < 0) continue;
    for (const r of rows.slice(h.at + 1)) {
      const party = String(r[c.party] ?? '').trim();
      const d = isoDate(r[c.date]);
      if (!party || !d || /^(grand )?total$/i.test(party)) continue;
      const igst = sumCols(r, /igst|integrated/), cgst = sumCols(r, /cgst|central/), sgst = sumCols(r, /sgst|state tax|state\/ut|utgst/), cess = sumCols(r, /cess/);
      const total = c.total >= 0 ? Math.abs(num(r[c.total])) : 0;
      const taxable = c.taxable >= 0 ? Math.abs(num(r[c.taxable])) : Math.max(0, total - igst - cgst - sgst - cess);
      if (!igst && !cgst && !sgst) continue;
      const vt = c.vtype >= 0 ? String(r[c.vtype] ?? '') : '';
      out.push({ gstin: c.gstin >= 0 ? (String(r[c.gstin] ?? '').trim().toUpperCase() || null) : null, party, doc_type: /debit/i.test(vt) ? 'cn' : 'inv',
        doc_no: c.no >= 0 ? String(r[c.no] ?? '').trim() || null : null, doc_date: d, taxable, igst: Math.abs(igst), cgst: Math.abs(cgst), sgst: Math.abs(sgst),
        cess: Math.abs(cess), total: total || null });
    }
    if (out.length) break;
  }
  if (!out.length) throw new Error('No purchase bills with GST found. Export the Purchase Register from Tally to Excel (with GSTIN and supplier invoice number columns).');
  return merge(out);
}
