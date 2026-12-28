'use client';

// Quote builder: catalogue items, custom items, sections and notes, options (Selection quotes), quantity, MRP and
// discount, material sets with swatches, print options, discount approval, send, revise, Selection → Primary.
// The server works out every amount and decides whether approval is needed.
// Quote guard: each item keeps one final size in size boxes (checked against the catalogue and, for tables, the
// glass / stone top rule); the catalogue text is locked; notes are checked for sizes, terms and spelling;
// payment terms come from set schedules; the customer approves changed sizes before the order is booked.

import BriefCard, { briefIssues, useBrief } from '@/components/sales/BriefCard';
import QuoteOffersPanel from '@/components/sales/QuoteOffersPanel';
import { ComboBar, type Combo, type Memory, PastPrice, SizeMemory, useCombos, useQuoteMemory } from '@/components/sales/QuoteSpeed';
import { parseQuick, quickText } from '@/lib/quickAdd';
import { CustomerPick, FitBudget, LapseRescue, QuoteSend, useOfferStatus } from '@/components/sales/QuoteSend';
import { FromEnquiry, PhotoFind, SayItems, SmartButtons, WinDiscount, type TakeExtra } from '@/components/sales/QuoteSmart';
import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps, Toggle } from '@ms/ui/components';
import { ArrowRight } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { uploadAttachment, useSignedUrls } from '@/lib/files';
import AskHelp from '@/components/sales/AskHelp';
import { QuoteWhatsApp } from '@/components/sales/WhatsAppSend';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import Attachments from '@/components/os/Attachments';
import AdminDelete from '@/components/os/AdminDelete';
import FinishPicker, { type FinishLite } from '@/components/sales/FinishPicker';
import QuotePromise from '@/components/sales/QuotePromise';
import OdooNotes from '@/components/os/OdooNotes';
import { type QuoteRow, APPROVAL, QUOTE_STATE, QUOTE_TYPE, money, rpcError, useSalesSettings, when } from '@/lib/sales';
import { type Dims, type Issue, type TopRule, hasSize, hasTerms, hasWeakSize, lineIssues, num as gnum, parseSize, sizeText, spellIssues, stripSizes, topSuggest } from '@/lib/quoteGuard';
import { SizePrice } from '@/components/sales/SizePrice';
import { type Guard, CheckPanel, PrintsAs, SizeBoxes, SpecApproval, TermsCard, issueKey } from '@/components/sales/QuoteGuard';

interface Product {
  id: string; name: string; code: string | null; legacy_code: string | null; mrp: number | null; image_path: string | null; brand_id: string | null;
  dims?: Dims | null; top_rule?: TopRule | null; spec_text?: string | null; description?: string | null;
}
const PRODUCT_COLS = 'id, name, code, legacy_code, mrp, image_path, brand_id, dims, top_rule, spec_text, description, category:product_categories(name)';
interface Slot { key: string; family_code: string; name: string; sort: number }
interface MSet { qty: string; note: string; choices: Record<string, string> }
interface Line {
  key: string; line_kind: 'product' | 'section' | 'note'; product: Product | null; description: string; qty: string;
  unit_mrp: string; discount_pct: string; option_group: string; customisation_note: string; placement: string;
  sets: MSet[]; open: boolean; dbId?: string; cost_sheet_id?: string | null; costing_request_id?: string | null;
  image_path?: string | null; dims: Record<string, string>;
}
interface Approval { id: string; status: string; requested_pct: number; request_note: string | null; decision_note: string | null; decided_at: string | null; created_at: string }

let seq = 0;
const k = () => `l${++seq}`;
const num = (s: string) => (s.trim() === '' ? NaN : Number(s));
const toDims = (d: unknown): Record<string, string> =>
  Object.fromEntries(Object.entries((d as Record<string, unknown>) || {}).filter(([, v]) => v !== null && v !== undefined && v !== '').map(([k, v]) => [k, String(v)]));
const fromDims = (d: Record<string, string>) =>
  Object.fromEntries(Object.entries(d).filter(([, v]) => String(v).trim() !== '').map(([k, v]) => [k, k === 'why' ? v.trim() : gnum(v) ?? v]));
/** A catalogue product's size boxes to start with: its catalogue size, and the top that fits it */
const startDims = (p: Product): Record<string, string> => {
  const d = toDims(p.dims);
  const sug = p.top_rule ? topSuggest(p.top_rule, d) : null;
  return { ...d, ...(sug ? toDims(sug) : {}) };
};
const lineAmount = (l: Line) => {
  const q = num(l.qty) || 0, m = num(l.unit_mrp) || 0, d = num(l.discount_pct) || 0;
  return Math.round(q * m * (1 - d / 100));
};

export default function QuotePage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [quote, setQuote] = useState<QuoteRow & Record<string, unknown> | null>(null);
  const [lines, setLines] = useState<Line[]>([]);
  const [opts, setOpts] = useState({ show_gst: false, show_total: true, show_unit_discounted: true, show_discount_total: false, cover_page: false, advance_pct: '50', valid_until: '', site_city: '', notes: '' });
  const [slots, setSlots] = useState<Slot[]>([]);
  const [productSlots, setProductSlots] = useState<Record<string, string[]>>({});
  const [finishes, setFinishes] = useState<Record<string, FinishLite>>({});
  const [approvals, setApprovals] = useState<Approval[]>([]);
  const [limit, setLimit] = useState<number | null>(null);
  const [dirty, setDirty] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [notFound, setNotFound] = useState(false);
  const [picker, setPicker] = useState<{ line: number; set: number; slot: Slot } | null>(null);
  const [approvalNote, setApprovalNote] = useState('');
  const [pickPrimary, setPickPrimary] = useState<Set<string> | null>(null);
  const [presBusy, setPresBusy] = useState(false);
  const [guard, setGuard] = useState<Guard | null>(null);
  const [terms, setTerms] = useState<string[]>([]);
  const [ack, setAck] = useState<Set<string>>(new Set());
  const [finishNames, setFinishNames] = useState<string[]>([]);
  const ackLoaded = useRef(false);

  const load = useCallback(async () => {
    const [q, ln, sl, ap, lim] = await Promise.all([
      supabase.from('sales_quote_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('quote_lines').select(`*, product:products(${PRODUCT_COLS})`).eq('quote_id', id).order('sort'),
      supabase.from('material_slots').select('*').order('sort'),
      supabase.from('quote_approvals').select('*').eq('quote_id', id).order('created_at', { ascending: false }),
      supabase.rpc('os_discount_limit'),
    ]);
    if (!q.data) { setNotFound(true); return; }
    const qq = q.data as QuoteRow & Record<string, unknown>;
    setQuote(qq);
    setOpts({
      show_gst: !!qq.show_gst, show_total: !!qq.show_total, show_unit_discounted: !!qq.show_unit_discounted,
      show_discount_total: !!qq.show_discount_total, cover_page: !!qq.cover_page,
      advance_pct: qq.advance_pct != null ? String(qq.advance_pct) : '50', valid_until: qq.valid_until || '',
      site_city: (qq.site_city as string) || '', notes: (qq.notes as string) || '',
    });
    setSlots((sl.data as Slot[]) || []);
    setApprovals((ap.data as Approval[]) || []);
    setLimit(lim.data != null ? Number(lim.data) : null);

    type DbLine = { id: string; line_kind: Line['line_kind']; product: Product | null; description: string | null; qty: number; unit_mrp: number | null; discount_pct: number; option_group: string | null; customisation_note: string | null; placement: string | null; cost_sheet_id: string | null; costing_request_id: string | null; image_path: string | null; dims: Record<string, unknown> | null };
    const dbLines = (ln.data as DbLine[]) || [];
    const ids = dbLines.map((l) => l.id);
    const setsRes = ids.length
      ? await supabase.from('quote_line_material_sets').select('id, line_id, qty, sort, note, choices:quote_material_choices(slot_key, finish_option_id)').in('line_id', ids).order('sort')
      : { data: [] };
    type DbSet = { line_id: string; qty: number; note: string | null; choices: { slot_key: string; finish_option_id: string }[] };
    const sets = (setsRes.data as DbSet[]) || [];
    const finishIds = new Set<string>();
    sets.forEach((s) => s.choices.forEach((c) => finishIds.add(c.finish_option_id)));
    await loadFinishes([...finishIds]);
    const prodIds = [...new Set(dbLines.map((l) => l.product?.id).filter(Boolean))] as string[];
    if (prodIds.length) await loadProductSlots(prodIds);

    setLines(dbLines.map((l) => ({
      key: k(), line_kind: l.line_kind, product: l.product, description: l.description || '',
      qty: String(Number(l.qty)), unit_mrp: l.unit_mrp != null ? String(Number(l.unit_mrp)) : '',
      discount_pct: String(Number(l.discount_pct)), option_group: l.option_group || '',
      customisation_note: l.customisation_note || '', placement: l.placement || '', open: false, dbId: l.id,
      cost_sheet_id: l.cost_sheet_id, costing_request_id: l.costing_request_id, image_path: l.image_path, dims: toDims(l.dims),
      sets: sets.filter((s) => s.line_id === l.id).map((s) => ({
        qty: String(Number(s.qty)), note: s.note || '',
        choices: Object.fromEntries(s.choices.map((c) => [c.slot_key, c.finish_option_id])),
      })),
    })));
    setDirty(false);
    loadGuard();
  }, [id]);

  const brief = useBrief(id);
  const memory = useQuoteMemory(id);
  const offer = useOfferStatus(id);
  const loadGuard = useCallback(async () => {
    const { data } = await supabase.rpc('os_quote_guard', { p_quote: id });
    if (!data) return;
    const g = data as Guard & { checks_ack?: unknown };
    setGuard(g);
    if (!ackLoaded.current && Array.isArray(g.checks_ack)) {
      ackLoaded.current = true;
      setAck(new Set((g.checks_ack as unknown[]).filter((x): x is string => typeof x === 'string')));
    }
  }, [id]);
  useEffect(() => {
    supabase.rpc('os_quote_print_settings').then(({ data }) => setTerms(((data as { terms: string[] | null } | null)?.terms) || []));
    allPages(() => supabase.from('finish_options').select('name').eq('is_active', true).order('id'))
      .then(({ data }) => setFinishNames(((data as { name: string }[]) || []).map((f) => f.name)));
  }, []);

  const loadFinishes = async (ids: string[]) => {
    if (!ids.length) return;
    const { data } = await supabase.from('finish_options').select('id, family_code, code, name, maker, image_path').in('id', ids);
    setFinishes((f) => ({ ...f, ...Object.fromEntries(((data as FinishLite[]) || []).map((x) => [x.id, x])) }));
  };
  const loadProductSlots = async (ids: string[]) => {
    const { data } = await supabase.from('product_material_slots').select('product_id, slot_key').in('product_id', ids);
    const map: Record<string, string[]> = {};
    for (const r of (data as { product_id: string; slot_key: string }[]) || []) (map[r.product_id] ||= []).push(r.slot_key);
    setProductSlots((m) => ({ ...m, ...map }));
  };

  useEffect(() => { load(); }, [load]);

  const own = useSignedUrls('os-files', lines.map((l) => l.image_path));
  const imgs = useSignedUrls('os-catalogue', [
    ...lines.map((l) => l.product?.image_path),
    ...Object.values(finishes).map((f) => f.image_path),
  ]);

  const editable = !!quote && !!quote.number && quote.state === 'draft' && quote.approval_status !== 'pending' && access.can('sales.quotes', 'edit');
  // A booked quote: only the material sets can change, until the customer approves them on the order
  const orderId = (quote?.order_id as string | null) || null;
  const matEditable = !!quote && quote.state === 'confirmed' && quote.order_status === 'booked'
    && quote.order_materials_status === 'open' && access.can('sales.quotes', 'edit');
  const canBook = !!quote && !orderId && quote.state === 'sent' && ['primary', 'final_approved'].includes(quote.quote_type || '')
    && ['not_needed', 'approved'].includes(quote.approval_status) && access.can('sales.quotes', 'edit')
    && (!quote.valid_until || quote.valid_until >= new Date().toISOString().slice(0, 10));
  const isSelection = quote?.quote_type === 'selection';
  const productLines = lines.filter((l) => l.line_kind === 'product');
  const totalMrp = productLines.reduce((a, l) => a + (num(l.qty) || 0) * (num(l.unit_mrp) || 0), 0);
  const total = productLines.reduce((a, l) => a + lineAmount(l), 0);
  const maxDisc = productLines.reduce((a, l) => ((num(l.unit_mrp) || 0) > 0 ? Math.max(a, num(l.discount_pct) || 0) : a), 0);
  const groups = useMemo(() => [...new Set(lines.map((l) => l.option_group).filter(Boolean))], [lines]);
  const combos = useCombos(quote?.brand_id as string | null | undefined);
  const tol = guard?.tolerance_pct ?? 10;
  const segment = settings.segments.find((x) => x.code === quote?.segment_code);
  const usualDays = segment?.quote_validity_days || 15;
  const vocab = useMemo(() => [...finishNames, ...lines.map((l) => l.product?.name || '')], [finishNames, lines]);

  // Everything the quote check shows, worked out live as the salesperson types
  const issues = useMemo<Issue[]>(() => {
    if (!quote) return [];
    const out: Issue[] = [];
    const stop = (code: string, item: number | null, text: string) => out.push({ level: 'stop', code, item, text });
    const check = (code: string, item: number | null, text: string) => out.push({ level: 'check', code, item, text });
    const spell = (t: string | null | undefined, item: number | null, where: string) => {
      for (const x of spellIssues(t, vocab)) check('spell', item, `${where}: spelling “${x.word}”. Did you mean “${x.fix}”?`);
    };
    let n = 0;
    for (const l of lines) {
      if (l.line_kind !== 'product') {
        if (l.line_kind === 'note' && hasTerms(l.description)) stop('terms_in_note', null, 'A note line has payment or other terms typed in. Terms come from the payment terms and the brand terms; remove them from the note.');
        spell(l.description, null, l.line_kind === 'section' ? 'Section heading' : 'Note line');
        continue;
      }
      n += 1;
      const name = l.product?.name || l.description.split('\n')[0] || 'Custom item';
      out.push(...lineIssues({
        item: n, name, isCatalogue: !!l.product, description: l.description, catName: l.product?.name, cat: l.product?.dims,
        dims: l.dims, rule: l.product?.top_rule, note: l.customisation_note, unitMrp: num(l.unit_mrp) || 0, hasCost: !!l.cost_sheet_id,
        isService: (l.product as { category?: { name?: string } | null } | null)?.category?.name === 'Services and charges',
        qty: num(l.qty) || 0, setQty: l.sets.reduce((a, s) => a + (num(s.qty) || 0), 0), sets: l.sets.length,
        slotsShown: (l.product && productSlots[l.product.id]?.length) || 0,
        slotsChosen: l.sets.reduce((a, s) => a + Object.keys(s.choices).length, 0),
      }, tol));
      if (l.product?.mrp != null && !l.cost_sheet_id && num(l.unit_mrp) !== Number(l.product.mrp)) check('mrp', n, `Item ${n} (${name}): the MRP is ${money(num(l.unit_mrp))}, the catalogue MRP is ${money(l.product.mrp)}.`);
      spell(l.customisation_note, n, `Item ${n} note`);
      spell(l.dims.why, n, `Item ${n} reason`);
      spell(l.placement, n, `Item ${n} placement`);
      if (!l.product) spell(l.description, n, `Item ${n}`);
    }
    if (hasTerms(opts.notes)) stop('terms_in_note', null, 'The note to the customer has payment or other terms typed in. Terms come from the payment terms and the brand terms; remove them from the note.');
    if (hasSize(opts.notes)) stop('size_in_note', null, 'The note to the customer has a size in it. Put sizes only in the size boxes of the item.');
    else if (hasWeakSize(opts.notes)) check('size_maybe', null, 'The note to the customer has a measurement. Make sure it is not a product size.');
    spell(opts.notes, null, 'Note to the customer');
    if (guard) {
      const sc = guard.schedules.find((x) => x.code === guard.payment_schedule);
      if (!sc) stop('terms_missing', null, 'Pick the payment terms.');
      else if (guard.terms_status === 'needed') stop('terms_approval', null, `“${sc.name}” is not usual for this segment. Ask the Sales Head to approve it, or pick the usual terms.`);
      else if (guard.terms_status === 'pending') stop('terms_pending', null, 'Waiting for the Sales Head to approve the payment terms.');
      else if (guard.terms_status === 'rejected') stop('terms_rejected', null, 'The payment terms were declined. Pick other terms.');
      if (!dirty) for (const c of guard.checks) if (!out.some((o) => o.code === c.code && o.item === c.item)) out.push(c);
    }
    out.push(...briefIssues(brief, lines, guard?.payment_schedule));
    if (opts.valid_until) {
      const days = Math.round((+new Date(opts.valid_until) - +new Date(quote.quote_date || new Date())) / 864e5);
      if (days > usualDays) check('validity', null, `The quote is valid for ${days} days. The usual for ${settings.segmentName(quote.segment_code)} is ${usualDays} days.`);
    }
    return out;
  }, [quote, lines, opts.notes, opts.valid_until, guard, dirty, vocab, tol, productSlots, usualDays, settings, brief]);
  const stopCount = issues.filter((i) => i.level === 'stop').length;
  let itemNo = 0;

  const change = (i: number, patch: Partial<Line>) => { setLines((ls) => ls.map((l, j) => (j === i ? { ...l, ...patch } : l))); if (Object.keys(patch).some((key) => key !== 'open')) setDirty(true); };
  const add = (l: Partial<Line>) => {
    setLines((ls) => [...ls, {
      key: k(), line_kind: 'product', product: null, description: '', qty: '1', unit_mrp: '', discount_pct: '0',
      option_group: isSelection ? (groups[groups.length - 1] || 'Option A') : '', customisation_note: '', placement: '',
      sets: [], open: false, dims: l.product ? startDims(l.product) : {}, ...l,
    }]);
    setDirty(true);
  };
  const move = (i: number, d: -1 | 1) => {
    setLines((ls) => { const c = [...ls]; const j = i + d; if (j < 0 || j >= c.length) return ls; [c[i], c[j]] = [c[j], c[i]]; return c; });
    setDirty(true);
  };

  const copyLine = (i: number) => {
    setLines((ls) => { const l = ls[i]; const c = [...ls];
      c.splice(i + 1, 0, { ...l, key: k(), dbId: undefined, dims: { ...l.dims }, sets: l.sets.map((st) => ({ ...st, choices: { ...st.choices } })) });
      return c; });
    setDirty(true);
  };
  /** Same finishes on every item: copy these choices to each other item, for the materials that item has */
  const allFinishes = (from: number, choices: Record<string, string>) => {
    let n = 0;
    setLines((ls) => ls.map((l, j) => {
      if (j === from || l.line_kind !== 'product') return l;
      const allowed = l.product ? productSlots[l.product.id] : undefined;
      const pick = Object.fromEntries(Object.entries(choices).filter(([key]) => !allowed?.length || allowed.includes(key)));
      if (!Object.keys(pick).length) return l;
      n += 1;
      return { ...l, sets: l.sets.length ? l.sets.map((st) => ({ ...st, choices: { ...st.choices, ...pick } })) : [{ qty: l.qty || '1', note: '', choices: pick }] };
    }));
    setDirty(true);
    setTimeout(() => setInfo(n ? `Same finishes put on ${n} other item${n === 1 ? '' : 's'}. Save to keep them.` : 'No other item has these materials.'), 0);
  };
  /** Fit to budget: put a lower-priced version of the same piece on this line (quantity and discount stay; finishes it also has stay) */
  const swapProduct = async (key: string, pid: string) => {
    const { data } = await supabase.from('products').select(PRODUCT_COLS).eq('id', pid).maybeSingle();
    if (!data) return;
    const p = data as Product;
    const { data: sl } = await supabase.from('product_material_slots').select('slot_key').eq('product_id', pid);
    const allowed = ((sl as { slot_key: string }[]) || []).map((r) => r.slot_key);
    setProductSlots((m) => ({ ...m, [pid]: allowed }));
    setLines((ls) => ls.map((l) => (l.key !== key ? l : {
      ...l, product: p, description: p.name, unit_mrp: p.mrp != null ? String(p.mrp) : l.unit_mrp, dims: startDims(p), cost_sheet_id: null,
      sets: l.sets.map((st) => ({ ...st, choices: Object.fromEntries(Object.entries(st.choices).filter(([k2]) => !allowed.length || allowed.includes(k2))) })),
    })));
    setDirty(true);
    setInfo(`Swapped to ${p.name}. Check the finishes and save.`);
  };
  const addPack = async (bundleId: string) => {
    if (dirty && !(await save(true))) return;
    if (await rpc('os_quote_add_lines', { p_quote: id, p: { bundle_id: bundleId } }, 'Room pack added.')) await load();
  };

  const payload = () => ({
    show_gst: opts.show_gst, show_total: opts.show_total, show_unit_discounted: opts.show_unit_discounted,
    show_discount_total: opts.show_discount_total, cover_page: opts.cover_page, valid_until: opts.valid_until,
    site_city: opts.site_city, notes: opts.notes,
    lines: lines.map((l) => ({
      line_kind: l.line_kind, product_id: l.product?.id || null, description: l.description, qty: l.qty,
      unit_mrp: l.unit_mrp, discount_pct: l.discount_pct, option_group: l.option_group,
      customisation_note: l.customisation_note, placement: l.placement,
      cost_sheet_id: l.cost_sheet_id || null, costing_request_id: l.costing_request_id || null, image_path: l.image_path || null,
      dims: l.line_kind === 'product' ? fromDims(l.dims) : {},
      sets: l.sets.map((s) => ({ qty: s.qty, note: s.note, choices: s.choices })),
    })),
  });

  const save = async (quiet = false) => {
    setBusy(true); setError(''); setInfo('');
    const { data, error: e } = await supabase.rpc('os_quote_save', { p_quote: id, p: payload() });
    setBusy(false);
    if (e) { setError(rpcError(e)); return null; }
    if (!quiet) setInfo(data === 'needed' ? 'Saved. The discount is above your limit, so ask for approval before sending.' : 'Saved.');
    const openAt = lines.map((l) => l.open);
    await load();
    setLines((ls) => ls.map((l, i) => ({ ...l, open: openAt[i] ?? false })));
    return data as string;
  };

  const rpc = async (fn: string, args: Record<string, unknown>, ok?: string) => {
    setBusy(true); setError(''); setInfo('');
    const { data, error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return null; }
    if (ok) setInfo(ok);
    return data ?? true;
  };

  // Auto-save: a draft with changes is saved quietly once nobody is typing in a box for a few seconds
  const saveRef = useRef(save); saveRef.current = save;
  const autoRef = useRef({ dirty, busy, editable: false, picker: false });
  autoRef.current = { dirty, busy, editable: !!quote && !!quote.number && quote.state === 'draft' && quote.approval_status !== 'pending', picker: !!picker || !!pickPrimary };
  const [autoSavedAt, setAutoSavedAt] = useState<Date | null>(null);
  useEffect(() => {
    let lastChange = Date.now();
    const mark = () => { lastChange = Date.now(); };
    window.addEventListener('keydown', mark); window.addEventListener('pointerdown', mark);
    const t = setInterval(async () => {
      const a = autoRef.current;
      if (!a.dirty || a.busy || !a.editable || a.picker || Date.now() - lastChange < 6000) return;
      const el = document.activeElement as HTMLElement | null;
      if (el && ['INPUT', 'TEXTAREA', 'SELECT'].includes(el.tagName)) return;
      if (await saveRef.current(true)) setAutoSavedAt(new Date());
    }, 2000);
    const keys = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') { e.preventDefault(); if (autoRef.current.editable && autoRef.current.dirty) saveRef.current(); }
      const el = document.activeElement as HTMLElement | null;
      if (e.key === '/' && !(el && ['INPUT', 'TEXTAREA', 'SELECT'].includes(el.tagName))) { e.preventDefault(); document.getElementById('quick-add')?.focus(); }
    };
    window.addEventListener('keydown', keys);
    return () => { clearInterval(t); window.removeEventListener('keydown', mark); window.removeEventListener('pointerdown', mark); window.removeEventListener('keydown', keys); };
  }, []);

  // Approval live: while the discount waits for approval, check every 15 seconds and refresh the moment it is decided
  const approvalPending = quote?.approval_status === 'pending';
  useEffect(() => {
    if (!approvalPending) return;
    const t = setInterval(async () => {
      const { data } = await supabase.from('sales_quote_list').select('approval_status').eq('id', id).maybeSingle();
      const st = (data as { approval_status: string } | null)?.approval_status;
      if (st && st !== 'pending') {
        await load();
        setInfo(st === 'approved' ? 'Approved just now. You can send the quote.' : 'The discount was declined. See the note in Discount approval.');
      }
    }, 15000);
    return () => clearInterval(t);
  }, [approvalPending, id, load]);

  const saveMaterials = async () => {
    const payload = lines.filter((l) => l.line_kind === 'product' && l.dbId).map((l) => ({
      quote_line_id: l.dbId, sets: l.sets.map((s) => ({ qty: s.qty, note: s.note, choices: s.choices })),
    }));
    if (await rpc('os_order_materials_save', { p_order: orderId, p_lines: payload }, 'Materials saved on the order.')) await load();
  };

  const book = async () => {
    if (dirty) { setError('Save the quote first.'); return; }
    if (!confirm(`Book ${quote?.number} as an order for ${money(quote?.amount_total)}? The quote is then locked (materials stay editable until the customer approves them).`)) return;
    const oid = await rpc('os_order_create_from_quote', { p_quote: id });
    if (oid) router.push(`/orders/${oid}`);
  };

  const goTo = (item: number | null) => {
    const el = document.getElementById(item ? `item-${item}` : 'quote-check');
    el?.scrollIntoView({ behavior: 'smooth', block: 'center' });
  };
  const send = async () => {
    if (issues.some((i) => i.level === 'stop')) { setError('Fix the items in the quote check first.'); goTo(null); return false; }
    const open = issues.filter((i) => i.level === 'check' && !ack.has(issueKey(i)));
    if (open.length) { setError(`Tick the ${open.length === 1 ? 'check' : `${open.length} checks`} in the quote check once you have checked ${open.length === 1 ? 'it' : 'them'}.`); goTo(null); return false; }
    if (dirty) { const s = await save(true); if (!s) return false; if (s === 'needed') { setError('The discount needs approval before the quote is sent.'); return false; } }
    if (!(await rpc('os_quote_checks_ack', { p_quote: id, p_items: [...ack] }))) return false;
    if (await rpc('os_quote_mark_sent', { p_quote: id }, 'Marked as sent. The lead moved to "Quote sent" and a follow-up is set for 3 days.')) { await load(); return true; }
    return false;
  };

  if (notFound) return <Notice>This quote doesn&apos;t exist or you can&apos;t see it.</Notice>;
  if (!quote) return <p className="text-sm text-ms-muted">Loading…</p>;

  const pricing = (quote.approval_reason as string | null) || null;
  const statusTone = quote.approval_status === 'approved' || quote.approval_status === 'not_needed' ? 'ok'
    : quote.approval_status === 'rejected' ? 'bad' : 'warn';

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted">
        <Link href="/sales/quotes" className="hover:underline">Quotations</Link>
        {quote.lead_id && <> / <Link href={`/sales/leads/${quote.lead_id}`} className="hover:underline">{quote.contact_name || quote.lead_title}</Link></>}
      </div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{quote.number || quote.legacy_number}
          <Badge tone="accent">{QUOTE_TYPE[quote.quote_type || ''] || 'Quote'}{quote.revision ? ` · rev ${quote.revision}` : ''}</Badge>
          <Badge tone={quote.state === 'sent' ? 'accent' : quote.state === 'confirmed' ? 'ok' : quote.state === 'cancelled' ? 'bad' : 'neutral'}>{QUOTE_STATE[quote.state]}</Badge>
          {quote.state === 'draft' && <Badge tone={statusTone}>{APPROVAL[quote.approval_status]}</Badge>}</span>}
        subtitle={[quote.brand_name, quote.contact_name, quote.city, settings.segmentName(quote.segment_code),
          quote.salesperson_name, `Valid till ${when(quote.valid_until, false)}`].filter(Boolean).join(' · ')}
        actions={<>
          <Link href={`/sales/quotes/${id}/print`} target="_blank"><Button variant="ghost">Print / PDF</Button></Link>
          {quote.lead_id && productLines.length > 0 && <Button variant="ghost" disabled={busy || presBusy} onClick={async () => {
            if (dirty) await save();
            setPresBusy(true);
            const { data, error } = await supabase.rpc('os_pres_from_quote', { p_quote: id });
            setPresBusy(false);
            if (error) return setError(rpcError(error));
            router.push(`/sales/presentations/${data}?step=share`);
          }}>{presBusy ? 'Making…' : 'Make a presentation'}</Button>}
          {editable && <Link href={`/sales/costing/new?quote=${id}`}><Button variant="ghost">Request costing</Button></Link>}
          {editable && <Button variant="ghost" onClick={() => save()} disabled={busy || !dirty}>{dirty ? 'Save' : 'Saved'}</Button>}
          {matEditable && <Button variant="ghost" onClick={saveMaterials} disabled={busy || !dirty}>{dirty ? 'Save materials' : 'Materials saved'}</Button>}
          {orderId && <Link href={`/orders/${orderId}`}><Button variant="accent">Order {String(quote.order_ref || '')}</Button></Link>}
          <AdminDelete kind="quote" id={id} after="/sales/quotes" />
          {canBook && <Button variant="accent" onClick={book} disabled={busy || (!!guard?.spec_needed && !guard.spec_ok)}
            title={guard?.spec_needed && !guard.spec_ok ? 'The customer approves the final sizes first' : undefined}>Book order</Button>}
          {quote.state === 'draft' && !!quote.number && access.can('sales.quotes', 'edit') && ['not_needed', 'approved'].includes(quote.approval_status) && (
            <Button variant="accent" onClick={send} disabled={busy || productLines.length === 0}>Mark as sent</Button>
          )}
        </>}
      />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {orderId && quote.order_status === 'booked' && (
        <div className="mb-3"><Notice>{matEditable
          ? 'Booked as an order. Items and prices are locked; you can still choose materials until the customer approves them on the order.'
          : 'Booked as an order. The customer approved the materials, so they are locked. Reopen them on the order to change.'}</Notice></div>
      )}
      {quote.legacy_number && !quote.number && (
        <div className="mb-3"><Notice>Imported from Odoo ({quote.legacy_number}). Read-only here; make a revision to change it.</Notice></div>
      )}

      {quote.number && quote.state !== 'cancelled' && (() => {
        const ready = ['not_needed', 'approved'].includes(quote.approval_status);
        const at = quote.state === 'confirmed' ? 4 : quote.state === 'sent' ? 3 : productLines.length === 0 ? 0 : ready ? 2 : 1;
        const pct = approvals.find((a) => a.status === 'pending')?.requested_pct;
        const next = quote.state === 'confirmed' ? 'Order booked. Materials and payments continue on the order.'
          : quote.state === 'sent' ? (canBook && guard?.spec_needed && !guard.spec_ok ? 'Send the customer the sizes to approve (Customer approves the sizes). Then book the order when they pay the advance'
            : canBook ? 'When the customer confirms and pays the advance, press Book order'
            : isSelection ? 'When the customer picks their items, make the Primary quote from this one (below)'
            : 'Follow up with the customer on this quote')
          : productLines.length === 0 ? 'Add the items the customer is interested in'
          : quote.approval_status === 'pending' ? `Waiting for approval of the ${pct ?? ''}% discount. Editing is locked until then.`
          : quote.approval_status === 'rejected' ? 'Approval was declined. Change the discount or ask again with a reason.'
          : quote.approval_status === 'needed' ? 'The discount is above your limit. Ask for approval in the Discount approval box.'
          : stopCount ? `Fix ${stopCount === 1 ? 'the 1 item' : `the ${stopCount} items`} in the quote check`
          : 'Press Send to the customer (under the items): it marks the quote sent and opens WhatsApp with the quotation link';
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Items added', 'Discount approved', 'Ready to send', 'Sent to customer', 'Order booked']} current={at} />
            <div className="mt-4 flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
              <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
            </div>
          </div>
        );
      })()}

      <div className="grid grid-cols-[minmax(0,1fr)] gap-5 xl:grid-cols-[minmax(0,1fr)_320px]">
        <div className="space-y-4">
          <Card title={`Items (${productLines.length})`}>
            {lines.length === 0 && <p className="mb-3 text-sm text-ms-muted">No items yet. Type in the box below, e.g. <b>oki 2 950x750</b> and press Enter, or add a custom item.</p>}
            <LapseRescue quoteId={quote.id} number={quote.number} validUntil={quote.valid_until} state={quote.state} status={offer.status} leadId={quote.lead_id}
              onDone={() => { load(); offer.reload(); setInfo('Extended by 15 days.'); }} />
            {isSelection && editable && (
              <CustomerPick status={offer.status} lineName={(lid) => { const l = lines.find((x) => x.dbId === lid); return l ? (l.product?.name || l.description.split('\n')[0]) : null; }}
                onUse={(ids) => { setPickPrimary(new Set(lines.filter((l) => l.dbId && ids.includes(l.dbId)).map((l) => l.key))); }} />
            )}
            {memory && memory.customer_quotes > 0 && (
              <p className="mb-3 rounded-[10px] bg-ms-surface-2 px-3 py-2 text-xs text-ms-muted">Repeat customer: {memory.customer_quotes} earlier quote{memory.customer_quotes === 1 ? '' : 's'}
                {memory.customer_orders ? `, ${memory.customer_orders} ordered` : ''}. Their earlier price shows under each item they had before.</p>
            )}
            {editable && dirty && <p className="mb-2 text-[11px] text-ms-muted">Unsaved changes · saved by itself when you pause, or press Ctrl+S</p>}
            {editable && !dirty && autoSavedAt && <p className="mb-2 text-[11px] text-ms-ok">Saved by itself at {autoSavedAt.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' })}</p>}
            <div className="space-y-3">
              {lines.map((l, i) => { const n = l.line_kind === 'product' ? ++itemNo : 0; return (
                <LineEditor key={l.key} line={l} index={i} count={lines.length} editable={editable} matEditable={matEditable} isSelection={isSelection}
                  item={n} tol={tol} costingHref={`/sales/costing/new?quote=${id}`} vocab={vocab}
                  issues={n ? issues.filter((x) => x.item === n && x.level === 'stop') : []}
                  img={(l.image_path && own[l.image_path]) || (l.product?.image_path ? imgs[l.product.image_path] : undefined)} limit={limit}
                  ownPicture={!!l.image_path}
                  onPicture={async (file) => {
                    try { const a = await uploadAttachment('quote', id, file, { label: 'Picture: ' + (l.description || l.product?.name || 'item').slice(0, 60) });
                      change(i, { image_path: a.path }); } catch (e) { setError(rpcError(e as { message?: string })); }
                  }}
                  slots={slots} productSlots={l.product ? productSlots[l.product.id] : undefined}
                  finishes={finishes} imgs={imgs}
                  onChange={(p) => change(i, p)} onMove={(d) => move(i, d)}
                  onRemove={() => { setLines((ls) => ls.filter((_, j) => j !== i)); setDirty(true); }}
                  onCopy={() => copyLine(i)} onAllFinishes={productLines.length > 1 ? (c) => allFinishes(i, c) : undefined}
                  combos={combos.list} brandId={quote.brand_id as string | null} onCombosSaved={combos.reload}
                  onComboFinishes={(ids) => loadFinishes(ids)}
                  past={l.product ? memory?.customer.find((c) => c.product_id === l.product!.id) : undefined}
                  onPick={(set, slot) => setPicker({ line: i, set, slot })}
                  selectable={pickPrimary} onSelect={(on) => setPickPrimary((s) => { const x = new Set(s); if (on) x.add(l.key); else x.delete(l.key); return x; })} />
              ); })}
            </div>
            {editable && <AddBar onAdd={add} isSelection={isSelection} groups={groups} onProducts={loadProductSlots} quoteId={id} productIds={productLines.map((l) => l.product?.id).filter(Boolean) as string[]}
              mine={memory?.mine || []} onPack={addPack} />}
          </Card>

          {/* every quote's files, also quotes brought over from Odoo without an enquiry */}
          <Attachments entityType="quote" entityId={quote.id} canAdd={access.can('sales.quotes', 'edit')} canRemove={access.can('sales.quotes', 'delete')} title="Files on this quote" />
          {quote.legacy_number && <OdooNotes quoteId={quote.id} />}
          {quote.state !== 'cancelled' && quote.state !== 'confirmed' && <AskHelp quoteId={quote.id} compact />}
          {(quote.state === 'draft' || quote.state === 'sent') && quote.number ? (
            <QuoteSend quoteId={quote.id} leadId={quote.lead_id} number={quote.number} state={quote.state} status={offer.status}
              onSend={send} onReload={offer.reload} />
          ) : quote.lead_id && quote.state !== 'cancelled' && <QuoteWhatsApp leadId={quote.lead_id} number={quote.number || quote.legacy_number} />}
        </div>

        <div className="space-y-4">
          {brief && quote.state === 'draft' && <BriefCard b={brief} />}
          {quote.state === 'draft' && quote.number && (
            <CheckPanel issues={issues} ack={ack} dirty={dirty} hasItems={productLines.length > 0} onGo={goTo}
              onAck={(k, on) => setAck((a) => { const x = new Set(a); if (on) x.add(k); else x.delete(k); return x; })} />
          )}
          {editable && productLines.length > 0 && (
            <FitBudget totalMrp={productLines.reduce((a, l) => a + (num(l.qty) || 0) * (num(l.unit_mrp) || 0), 0)}
              total={productLines.reduce((a, l) => a + lineAmount(l), 0)} limit={limit}
              lines={productLines.map((l) => ({ key: l.key, name: l.product?.name || l.description.split('\n')[0] || 'Custom item', amount: (num(l.qty) || 0) * (num(l.unit_mrp) || 0),
                product_id: l.product?.id || null, qty: num(l.qty) || 1, mrp: num(l.unit_mrp) || 0 }))}
              onApply={(pct) => { setLines((ls) => ls.map((l) => (l.line_kind === 'product' ? { ...l, discount_pct: String(pct) } : l))); setDirty(true); }}
              onSwap={swapProduct} />
          )}
          {(quote.state === 'draft' || quote.state === 'sent') && productLines.length > 0 && (
            <WinDiscount quoteId={quote.id} limit={limit}
              current={(() => { const m = productLines.reduce((a, l) => a + (num(l.qty) || 0) * (num(l.unit_mrp) || 0), 0); return m > 0 ? Math.round((1 - productLines.reduce((a, l) => a + lineAmount(l), 0) / m) * 1000) / 10 : null; })()}
              onApply={editable ? (pct) => { setLines((ls) => ls.map((l) => (l.line_kind === 'product' ? { ...l, discount_pct: String(pct) } : l))); setDirty(true); } : undefined} />
          )}
          <Card title="Summary">
            <dl className="space-y-1.5 text-sm">
              <Row k="Total MRP" v={money(totalMrp)} />
              <Row k="Discount" v={totalMrp ? `${(100 - (total / totalMrp) * 100).toFixed(1)}% · ${money(totalMrp - total)}` : '—'} />
              <Row k="Highest line discount" v={<span className={limit != null && maxDisc > limit ? 'font-semibold text-ms-warn' : ''}>{maxDisc}%</span>} />
              <Row k={isSelection ? 'Sum of options (not printed)' : 'Total incl. GST'} v={<span className="font-bold">{money(total)}</span>} />
              <Row k="Booking advance" v={`${opts.advance_pct || 0}% · ${money(total * (Number(opts.advance_pct) || 0) / 100)}`} />
            </dl>
            {limit != null && <p className="mt-2 text-xs text-ms-muted">Your discount limit: {limit}%. Above it, the quote needs approval.</p>}
            {dirty && <p className="mt-2 text-xs font-semibold text-ms-warn">Unsaved changes</p>}
          </Card>

          {guard && quote.number && quote.state !== 'cancelled' && (
            <TermsCard quoteId={id} guard={guard} editable={editable} segmentName={settings.segmentName(quote.segment_code)} usualDays={usualDays}
              quoteDate={quote.quote_date || null} validUntil={opts.valid_until} terms={terms} brand={quote.brand_name || 'Minimal Stroke'}
              gstIncl={!!quote.price_includes_gst}
              onValid={(d) => { setOpts({ ...opts, valid_until: d }); setDirty(true); }}
              onChanged={(adv) => { if (adv >= 0) setOpts((o) => ({ ...o, advance_pct: String(adv) })); loadGuard(); }} />
          )}

          {guard && quote.number && quote.state !== 'cancelled' && !orderId && (
            <SpecApproval quoteId={id} leadId={quote.lead_id || null} guard={guard} canEdit={access.can('sales.quotes', 'edit')} dirty={dirty} onChanged={loadGuard} />
          )}

          {quote.state === 'draft' && quote.approval_status !== 'not_needed' && (
            <Card title={pricing && pricing !== 'discount' ? 'Approval (pricing)' : 'Discount approval'}>
              {quote.approval_status === 'pending' ? (
                <>
                  <p className="text-sm">{pricing === 'pricing' ? 'Waiting for the GM / MD to approve the prices.' : `Waiting for approval of ${quote.max_line_discount}%.`} Editing is locked meanwhile.</p>
                  <Button size="sm" variant="ghost" className="mt-2" disabled={busy}
                    onClick={async () => { if (await rpc('os_quote_withdraw_approval', { p_quote: id }, 'Request withdrawn.')) load(); }}>Withdraw request</Button>
                </>
              ) : quote.approval_status === 'approved' ? (
                <p className="text-sm text-ms-ok">Approved up to {quote.approved_discount_pct}%. You can send it.</p>
              ) : (
                <>
                  <p className="mb-2 text-sm">{quote.approval_status === 'rejected' ? 'Declined. Change the price or discount, or ask again with a reason.'
                    : pricing === 'pricing' ? 'Needs approval (pricing). The GM or MD must approve these prices before you send it.'
                    : pricing === 'both' ? `A line has ${quote.max_line_discount}% off, above your limit, and the prices need GM / MD approval.`
                    : `A line has ${quote.max_line_discount}% off, above your limit.`}</p>
                  <Input placeholder="Reason (repeat customer, project size…)" value={approvalNote} onChange={(e) => setApprovalNote(e.target.value)} />
                  <Button size="sm" className="mt-2" disabled={busy || dirty}
                    onClick={async () => { if (await rpc('os_quote_request_approval', { p_quote: id, p_note: approvalNote }, 'Sent for approval.')) { setApprovalNote(''); load(); } }}>
                    Ask for approval
                  </Button>
                  {dirty && <p className="mt-1 text-xs text-ms-muted">Save first.</p>}
                </>
              )}
              {approvals.length > 0 && (
                <ul className="mt-3 space-y-1 border-t border-ms-line pt-2 text-xs text-ms-muted">
                  {approvals.map((a) => (
                    <li key={a.id}>{when(a.created_at)} · {a.requested_pct}% · {a.status}{a.decision_note ? ` · “${a.decision_note}”` : ''}</li>
                  ))}
                </ul>
              )}
            </Card>
          )}

          <Fold title="Sets and partner price" hint="Bundle sets, dealer or franchise quotes">
            <QuoteOffersPanel quoteId={quote.id} draft={quote.state === 'draft'} dirty={dirty} onChanged={load} />
          </Fold>

          {quote.number && !isSelection && quote.state !== 'cancelled' && (
            <Fold title="Delivery date" hint="Earliest date and what you promise">
              <QuotePromise quoteId={quote.id} open={quote.state === 'draft' || quote.state === 'sent'} />
            </Fold>
          )}


          <Fold title="On the printed quote" hint="Totals, GST, cover page, note">
            <Card>
            <div className="space-y-2.5 text-sm">
              {([
                ['show_total', 'Show the grand total'], ['show_unit_discounted', 'Show discounted unit price'],
                ['show_discount_total', 'Show total discount'], ['show_gst', 'Show GST separately'], ['cover_page', 'Cover page'],
              ] as const).map(([key, label]) => (
                <label key={key} className="flex items-center justify-between gap-2">
                  <span>{label}</span>
                  <Toggle checked={opts[key]} disabled={!editable} onChange={(v) => { setOpts({ ...opts, [key]: v }); setDirty(true); }} />
                </label>
              ))}
              <Field label="Site city">
                <Input value={opts.site_city} disabled={!editable} onChange={(e) => { setOpts({ ...opts, site_city: e.target.value }); setDirty(true); }} />
              </Field>
              <Field label="Note to customer (no sizes or terms here)">
                <textarea value={opts.notes} disabled={!editable} rows={3} spellCheck
                  onChange={(e) => { setOpts({ ...opts, notes: e.target.value }); setDirty(true); }}
                  className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink disabled:opacity-60" />
              </Field>
            </div>
          </Card>
          </Fold>

          {access.can('sales.quotes', 'create') && quote.state !== 'confirmed' && (
            <Card title="Other actions">
              <div className="space-y-2">
                {isSelection && productLines.length > 0 && (pickPrimary ? (
                  <>
                    <p className="text-xs text-ms-muted">Tick the items the customer chose, then create the Primary quote.</p>
                    <div className="flex gap-2">
                      <Button size="sm" disabled={busy || pickPrimary.size === 0} onClick={async () => {
                        const ids = await primaryLineIds(id, lines, pickPrimary);
                        const nid = await rpc('os_quote_derive', { p_quote: id, p_type: 'primary', p_line_ids: ids });
                        if (nid) router.push(`/sales/quotes/${nid}`);
                      }}>Create Primary ({pickPrimary.size})</Button>
                      <Button size="sm" variant="ghost" onClick={() => setPickPrimary(null)}>Cancel</Button>
                    </div>
                  </>
                ) : (
                  <Button size="sm" variant="ghost" className="w-full" disabled={dirty} onClick={() => setPickPrimary(new Set())}>Selection → Primary quote</Button>
                ))}
                {(quote.state !== 'draft' || !quote.number) && (
                  <Button size="sm" variant="ghost" className="w-full" disabled={busy} onClick={async () => {
                    const nid = await rpc('os_quote_derive', { p_quote: id, p_type: quote.quote_type === 'selection' ? 'selection' : 'primary', p_line_ids: null });
                    if (nid) router.push(`/sales/quotes/${nid}`);
                  }}>Make a revision</Button>
                )}
                {quote.state !== 'cancelled' && access.can('sales.quotes', 'edit') && (
                  <Button size="sm" variant="danger" className="w-full" disabled={busy} onClick={async () => {
                    if (!confirm('Cancel this quote?')) return;
                    if (await rpc('os_quote_cancel', { p_quote: id }, 'Quote cancelled.')) load();
                  }}>Cancel quote</Button>
                )}
              </div>
            </Card>
          )}
        </div>
      </div>

      {picker && (
        <FinishPicker family={picker.slot.family_code} title={picker.slot.name} onClose={() => setPicker(null)}
          onPick={(f) => {
            const l = lines[picker.line];
            const sets = l.sets.map((s, j) => {
              if (j !== picker.set) return s;
              const choices = { ...s.choices };
              if (f) choices[picker.slot.key] = f.id; else delete choices[picker.slot.key];
              return { ...s, choices };
            });
            if (f) setFinishes((m) => ({ ...m, [f.id]: f }));
            change(picker.line, { sets });
            setPicker(null);
          }} />
      )}
    </>
  );
}

// Line ids for the chosen items: saved lines are matched by position among product lines
async function primaryLineIds(quoteId: string, lines: Line[], chosen: Set<string>) {
  const { data } = await supabase.from('quote_lines').select('id, sort, line_kind').eq('quote_id', quoteId).eq('line_kind', 'product').order('sort');
  const saved = (data as { id: string }[]) || [];
  const products = lines.filter((l) => l.line_kind === 'product');
  return products.map((l, i) => (chosen.has(l.key) ? saved[i]?.id : null)).filter(Boolean);
}

function Row({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="text-ms-muted">{k}</dt><dd className="text-right">{v}</dd></div>;
}

function LineEditor({ line: l, index, count, editable, matEditable, isSelection, img, ownPicture, onPicture, limit, slots, productSlots, finishes, imgs, onChange, onMove, onRemove, onPick, selectable, onSelect, item, tol, costingHref, vocab, issues,
  onCopy, onAllFinishes, combos, brandId, onCombosSaved, onComboFinishes, past }: {
  onCopy?: () => void; onAllFinishes?: (c: Record<string, string>) => void; combos?: Combo[]; brandId?: string | null; onCombosSaved?: () => void;
  onComboFinishes?: (ids: string[]) => void; past?: Memory['customer'][number];
  line: Line; index: number; count: number; editable: boolean; matEditable?: boolean; isSelection: boolean; img?: string; limit: number | null;
  item: number; tol: number; costingHref: string; vocab: string[]; issues: Issue[];
  ownPicture?: boolean; onPicture?: (f: File) => void;
  slots: Slot[]; productSlots?: string[]; finishes: Record<string, FinishLite>; imgs: Record<string, string>;
  onChange: (p: Partial<Line>) => void; onMove: (d: -1 | 1) => void; onRemove: () => void;
  onPick: (set: number, slot: Slot) => void; selectable: Set<string> | null; onSelect: (on: boolean) => void;
}) {
  const tools = editable && (
    <div className="flex shrink-0 gap-1 text-ms-muted">
      <button disabled={index === 0} onClick={() => onMove(-1)} className="px-1 hover:text-ms-ink disabled:opacity-30" aria-label="Move up">↑</button>
      <button disabled={index === count - 1} onClick={() => onMove(1)} className="px-1 hover:text-ms-ink disabled:opacity-30" aria-label="Move down">↓</button>
      {onCopy && l.line_kind === 'product' && <button onClick={onCopy} className="px-1 text-xs font-semibold hover:text-ms-ink" title="Copy this item with its sizes and finishes">Copy</button>}
      <button onClick={onRemove} className="px-1 hover:text-ms-bad" aria-label="Remove">✕</button>
    </div>
  );
  if (l.line_kind !== 'product') {
    return (
      <div className={`flex items-center gap-2 ${l.line_kind === 'section' ? 'border-b border-ms-ink pb-1' : ''}`}>
        <input value={l.description} disabled={!editable} onChange={(e) => onChange({ description: e.target.value })}
          placeholder={l.line_kind === 'section' ? 'Section heading (e.g. Living room)' : 'Note'}
          className={`flex-1 bg-transparent outline-none ${l.line_kind === 'section' ? 'text-sm font-bold uppercase tracking-wide' : 'text-sm italic text-ms-muted'}`} />
        {tools}
      </div>
    );
  }
  const over = limit != null && (Number(l.discount_pct) || 0) > limit && (Number(l.unit_mrp) || 0) > 0;
  const shownSlots = (productSlots?.length ? slots.filter((s) => productSlots.includes(s.key))
    : slots.filter((s) => l.sets.some((st) => st.choices[s.key])));
  const extraSlots = slots.filter((s) => !shownSlots.includes(s));
  const chosenCount = l.sets.reduce((a, s) => a + Object.keys(s.choices).length, 0);
  const setQty = l.sets.reduce((a, s) => a + (Number(s.qty) || 0), 0);
  const matEdit = editable || !!matEditable;
  const p = l.product;
  // Old text typed on the line (earlier quotes): offer the catalogue text, and move any size into the size boxes
  const oldText = !!p && l.description.trim() !== '' && l.description.trim() !== p.name.trim();
  const found = hasSize(l.description) ? parseSize(l.description) : null;
  const foundText = found ? sizeText(found) : '';
  const moveSize = () => {
    const d = { ...l.dims, ...toDims(found) };
    const changedFromCat = !!p?.dims && Object.entries(found || {}).some(([k, v]) => gnum(p.dims?.[k]) !== null && gnum(p.dims?.[k]) !== gnum(v));
    if (changedFromCat && !d.why) d.why = 'As agreed in the earlier quote';
    onChange({ dims: d, description: p ? p.name : stripSizes(l.description) || l.description });
  };
  const spec = p ? stripSizes(p.spec_text || p.description) : '';
  const noteSpell = editable ? spellIssues(l.customisation_note, vocab) : [];
  const fixWord = (field: 'customisation_note' | 'description', w: string, fix: string) =>
    onChange({ [field]: l[field].replace(new RegExp(`\\b${w}\\b`, 'g'), fix) } as Partial<Line>);

  return (
    <div id={item ? `item-${item}` : undefined} className={`rounded-ms border p-3 ${issues.length ? 'border-ms-bad' : 'border-ms-line'}`}>
      <div className="flex flex-col gap-3 sm:flex-row">
        {selectable && (
          <input type="checkbox" className="mt-1" checked={selectable.has(l.key)} onChange={(e) => onSelect(e.target.checked)} aria-label="Customer chose this" />
        )}
        <div className="flex shrink-0 items-end gap-2 sm:block sm:text-center">
          <div className="h-20 w-20 overflow-hidden rounded-ms border border-ms-line bg-ms-surface-2">
            {img ? <img src={img} alt="" className="h-full w-full object-cover" /> : <div className="flex h-full items-center justify-center px-1 text-[10px] text-ms-muted">{l.product ? 'No photo' : 'Custom item'}</div>}
          </div>
          {editable && onPicture && (
            <label className="mt-1 block cursor-pointer text-[10px] font-semibold text-ms-accent hover:underline">
              {ownPicture ? 'Change picture' : img ? 'Own picture' : '+ Picture'}
              <input type="file" accept="image/*" className="hidden" onChange={(e) => { const f = e.target.files?.[0]; if (f) onPicture(f); e.target.value = ''; }} />
            </label>
          )}
          {editable && ownPicture && <button className="block w-full text-[10px] text-ms-muted hover:text-ms-bad" onClick={() => onChange({ image_path: null })}>Use catalogue</button>}
        </div>
        <div className="min-w-0 flex-1 space-y-2">
          <div className="flex items-start gap-2">
            <div className="min-w-0 flex-1">
              <div className="text-xs text-ms-muted"><span className="font-semibold text-ms-ink">Item {item}</span> · {p ? (p.code || p.legacy_code || 'Catalogue item') : 'Custom item'}
                {l.costing_request_id && <Link href={`/sales/costing/${l.costing_request_id}`} className="ml-2 font-semibold text-ms-ok hover:underline">Costed by Costing</Link>}</div>
              {p ? (
                <>
                  <div className="px-1 py-0.5 text-sm font-semibold" title="The catalogue text cannot be changed on a quote. Put customer changes in the size boxes or the customisation note: they stay on this quote and its copies, never on the product.">{p.name}</div>
                  {spec && <Spec text={spec} />}
                </>
              ) : (
                <textarea value={l.description} disabled={!editable} rows={2} spellCheck onChange={(e) => onChange({ description: e.target.value })}
                  placeholder="What it is and what it is made of. No sizes here: use the size boxes below."
                  className="w-full resize-y rounded-ms border border-transparent bg-transparent px-1 py-0.5 text-sm font-semibold outline-none hover:border-ms-line focus:border-ms-ink disabled:opacity-100" />
              )}
            </div>
            {tools}
          </div>
          {(oldText || (!p && found)) && (
            <div className="rounded-[10px] bg-ms-warn-soft p-2 text-xs">
              {oldText && <p className="mb-1"><span className="font-semibold">Old text on this line:</span> <span className="whitespace-pre-line text-ms-muted">{l.description.slice(0, 220)}{l.description.length > 220 ? '…' : ''}</span></p>}
              {found && <p className="mb-1">It has a size typed in: <b>{foundText}</b>. The customer must see one size, so it goes in the size boxes.</p>}
              {editable && (
                <div className="flex flex-wrap gap-2">
                  {found && <Button size="sm" onClick={moveSize}>{p ? 'Use catalogue text and move the size' : 'Move the size to the size boxes'}</Button>}
                  {oldText && <Button size="sm" variant="ghost" onClick={() => onChange({ description: p!.name })}>Use catalogue text</Button>}
                </div>
              )}
            </div>
          )}
          <SizeBoxes cat={p?.dims} dims={l.dims} rule={p?.top_rule} tol={tol} editable={editable} isCatalogue={!!p}
            onChange={(d) => onChange({ dims: d })} costingHref={costingHref} hideFar={!!p} />
          {p && <SizePrice productId={p.id} dims={l.dims} unitMrp={l.unit_mrp} costSheetId={l.cost_sheet_id} editable={editable}
            costingHref={costingHref} onUse={(v) => onChange(v)} />}
          {editable && p && (
            <SizeMemory productId={p.id} current={l.dims} onUse={(d, c) => {
              const changed = !!p.dims && Object.entries(d).some(([key, v]) => gnum(p.dims?.[key]) !== null && gnum(p.dims?.[key]) !== gnum(v));
              onChange({ dims: { ...d, ...(changed && !c ? { why: l.dims.why || 'Made in this size before' } : {}) },
                ...(c?.mrp ? { unit_mrp: String(c.mrp), cost_sheet_id: c.cost_sheet_id, costing_request_id: c.costing_request_id } : {}) });
            }} />
          )}
          <PastPrice past={past} editable={editable} onUse={(d) => onChange({ discount_pct: String(d) })} />
          <div className="grid grid-cols-2 gap-2 sm:grid-cols-5">
            {isSelection && (
              <label className="text-[11px] text-ms-muted">Option
                <input value={l.option_group} disabled={!editable} onChange={(e) => onChange({ option_group: e.target.value })}
                  className="mt-0.5 h-8 w-full rounded-ms border border-ms-line bg-ms-surface px-2 text-sm text-ms-ink" />
              </label>
            )}
            <label className="text-[11px] text-ms-muted">Qty
              <input value={l.qty} disabled={!editable} inputMode="decimal" onChange={(e) => onChange({ qty: e.target.value.replace(/[^\d.]/g, '') })}
                className="mt-0.5 h-8 w-full rounded-ms border border-ms-line bg-ms-surface px-2 text-sm text-ms-ink" />
            </label>
            <label className="text-[11px] text-ms-muted">MRP / unit
              <input value={l.unit_mrp} disabled={!editable} inputMode="decimal" onChange={(e) => onChange({ unit_mrp: e.target.value.replace(/[^\d.]/g, '') })}
                className="mt-0.5 h-8 w-full rounded-ms border border-ms-line bg-ms-surface px-2 text-sm text-ms-ink" />
            </label>
            <label className={`text-[11px] ${over ? 'font-semibold text-ms-warn' : 'text-ms-muted'}`}>Disc %{over ? ' (above limit)' : ''}
              <input value={l.discount_pct} disabled={!editable} inputMode="decimal" onChange={(e) => onChange({ discount_pct: e.target.value.replace(/[^\d.]/g, '') })}
                className={`mt-0.5 h-8 w-full rounded-ms border bg-ms-surface px-2 text-sm text-ms-ink ${over ? 'border-ms-warn' : 'border-ms-line'}`} />
            </label>
            <div className="text-[11px] text-ms-muted">Amount
              <div className="mt-0.5 flex h-8 items-center text-sm font-bold text-ms-ink">{money(lineAmount(l))}</div>
            </div>
          </div>
          <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-xs">
            <button className="font-semibold text-ms-accent hover:underline" onClick={() => onChange({ open: !l.open })}>
              {l.open ? 'Hide materials' : `Materials${chosenCount ? ` (${chosenCount} chosen${l.sets.length > 1 ? `, ${l.sets.length} sets` : ''})` : ''}`}
            </button>
            {!l.open && !l.customisation_note && editable && (
              <button className="font-semibold text-ms-muted hover:text-ms-ink hover:underline" onClick={() => onChange({ open: true })}>+ Customisation note</button>
            )}
            {l.product?.mrp != null && Number(l.unit_mrp) !== Number(l.product.mrp) && (
              <span className="text-ms-warn">Catalogue MRP is {money(l.product.mrp)}</span>
            )}
          </div>
          {(l.open || l.customisation_note) && (
            <div className="grid gap-2 sm:grid-cols-2">
              <input value={l.customisation_note} disabled={!editable} spellCheck onChange={(e) => onChange({ customisation_note: e.target.value })}
                placeholder="Customisation for this quote only (extra pillows, no armrest…). Sizes go in the size boxes."
                className={`h-8 rounded-ms border bg-ms-surface px-2 text-xs ${hasSize(l.customisation_note) || hasTerms(l.customisation_note) ? 'border-ms-bad' : 'border-ms-line'}`} />
              <input value={l.placement} disabled={!editable} onChange={(e) => onChange({ placement: e.target.value })}
                placeholder="Placement (balcony, lobby…)" className="h-8 rounded-ms border border-ms-line bg-ms-surface px-2 text-xs" />
            </div>
          )}
          {noteSpell.length > 0 && (
            <p className="flex flex-wrap items-center gap-1.5 text-[11px] text-ms-warn">Spelling:
              {noteSpell.map((x) => (
                <button key={x.word} onClick={() => fixWord('customisation_note', x.word, x.fix)} className="rounded border border-ms-warn px-1.5 py-0.5 hover:bg-ms-warn-soft">
                  {x.word} → {x.fix}
                </button>
              ))}
            </p>
          )}
          <PrintsAs name={p?.name || l.description.split('\n')[0] || 'Custom item'} dims={l.dims} cat={p?.dims} rule={p?.top_rule} note={l.customisation_note} />
          {issues.length > 0 && (
            <ul className="space-y-0.5 text-[11px] text-ms-bad">{issues.map((x) => <li key={x.code + x.text}>• {x.text.replace(/^Item \d+ \([^)]*\): /, '')}</li>)}</ul>
          )}
          {l.open && (
            <div className="space-y-2">
              {l.sets.length === 0 && <p className="text-xs text-ms-muted">No materials chosen yet.</p>}
              {l.sets.map((s, si) => (
                <div key={si} className="rounded-ms bg-ms-surface-2 p-2">
                  <div className="mb-2 flex items-center gap-2 text-xs">
                    <span className="font-semibold">Finish choice {si + 1}</span>
                    <span className="text-ms-muted">for</span>
                    <input value={s.qty} disabled={!matEdit} inputMode="decimal"
                      onChange={(e) => onChange({ sets: l.sets.map((x, j) => (j === si ? { ...x, qty: e.target.value.replace(/[^\d.]/g, '') } : x)) })}
                      className="h-7 w-14 rounded-ms border border-ms-line bg-ms-surface px-1.5 text-xs" />
                    <span className="text-ms-muted">pieces</span>
                    {matEdit && <button className="ml-auto text-ms-muted hover:text-ms-bad" onClick={() => onChange({ sets: l.sets.filter((_, j) => j !== si) })}>Remove set</button>}
                  </div>
                  <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
                    {shownSlots.map((slot) => {
                      const f = s.choices[slot.key] ? finishes[s.choices[slot.key]] : undefined;
                      return (
                        <button key={slot.key} disabled={!matEdit} onClick={() => onPick(si, slot)}
                          className="flex items-center gap-2 rounded-ms border border-ms-line bg-ms-surface p-1.5 text-left hover:border-ms-ink disabled:hover:border-ms-line">
                          <span className="h-8 w-8 shrink-0 overflow-hidden rounded-full border border-ms-line bg-ms-surface-2">
                            {f?.image_path && imgs[f.image_path] && <img src={imgs[f.image_path]} alt="" className="h-full w-full object-cover" />}
                          </span>
                          <span className="min-w-0">
                            <span className="block truncate text-[10px] text-ms-muted">{slot.name}</span>
                            <span className="block truncate text-xs font-semibold">{f ? f.name : 'Choose…'}</span>
                          </span>
                        </button>
                      );
                    })}
                  </div>
                  {matEdit && combos && (
                    <ComboBar combos={combos} choices={s.choices} brandId={brandId}
                      onSaved={() => onCombosSaved?.()}
                      onApply={(c) => {
                        const allowed = productSlots?.length ? productSlots : null;
                        const pick = Object.fromEntries(Object.entries(c.choices).filter(([key]) => !allowed || allowed.includes(key)));
                        onComboFinishes?.(Object.values(pick));
                        onChange({ sets: l.sets.map((x, j) => (j === si ? { ...x, choices: { ...x.choices, ...pick } } : x)) });
                        supabase.rpc('os_finish_combo_used', { p_id: c.id }).then(() => null);
                      }} />
                  )}
                  {matEdit && onAllFinishes && Object.keys(s.choices).length > 0 && (
                    <button className="mt-1 text-xs font-semibold text-ms-accent hover:underline" onClick={() => onAllFinishes(s.choices)}>Same finishes on all other items</button>
                  )}
                  {matEdit && extraSlots.length > 0 && (
                    <select value="" onChange={(e) => { const sl = slots.find((x) => x.key === e.target.value); if (sl) onPick(si, sl); }}
                      className="mt-2 h-7 rounded-ms border border-ms-line bg-ms-surface px-2 text-xs text-ms-muted">
                      <option value="">+ Another material…</option>
                      {extraSlots.map((x) => <option key={x.key} value={x.key}>{x.name}</option>)}
                    </select>
                  )}
                </div>
              ))}
              {matEdit && (
                <div className="flex items-center gap-3">
                  <Button size="sm" variant="ghost" onClick={() => onChange({
                    sets: [...l.sets, { qty: String(Math.max((Number(l.qty) || 1) - setQty, 1)), note: '', choices: l.sets.length ? { ...l.sets[l.sets.length - 1].choices } : {} }],
                  })}>+ Finish choice</Button>
                  {l.sets.length > 0 && setQty !== (Number(l.qty) || 0) && (
                    <span className="text-xs text-ms-warn">Finish choices cover {setQty} of {l.qty} pieces</span>
                  )}
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}

/** The product description from the catalogue, shown in full (long ones fold after 6 lines) */
function Spec({ text }: { text: string }) {
  const [all, setAll] = useState(false);
  const long = text.split('\n').length > 6 || text.length > 420;
  return (
    <div className="px-1">
      <p className={`whitespace-pre-line text-xs leading-relaxed text-ms-ink/80 ${long && !all ? 'line-clamp-6' : ''}`}>{text}</p>
      {long && <button className="text-[11px] font-semibold text-ms-accent hover:underline" onClick={() => setAll(!all)}>{all ? 'Show less' : 'Show the full description'}</button>}
    </div>
  );
}

function AddBar({ onAdd, isSelection, groups, onProducts, quoteId, productIds, mine, onPack }: {
  onAdd: (l: Partial<Line>) => void; isSelection: boolean; groups: string[]; onProducts: (ids: string[]) => Promise<void>;
  quoteId: string; productIds: string[]; mine: string[]; onPack: (bundleId: string) => void;
}) {
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<Product[]>([]);
  const [all, setAll] = useState(false);
  const [usual, setUsual] = useState<Product[]>([]);
  const [packs, setPacks] = useState<{ id: string; name: string; bundle_price: number | null; items: number }[]>([]);
  const [focus, setFocus] = useState(false);
  const [panel, setPanel] = useState<'' | 'photo' | 'say'>('');
  const box = useRef<HTMLDivElement>(null);
  const urls = useSignedUrls('os-catalogue', [...rows, ...usual].map((r) => r.image_path));
  const quick = useMemo(() => parseQuick(q), [q]);
  const rank = useMemo(() => new Map(mine.map((pid, i) => [pid, i])), [mine]);

  useEffect(() => {
    supabase.rpc('os_quote_tools', { p_quote: quoteId }).then(({ data }) => setPacks(((data as { sets?: typeof packs } | null)?.sets) || []));
  }, [quoteId]);
  useEffect(() => {
    const ids = mine.slice(0, 8);
    if (!ids.length) return;
    supabase.from('products').select(PRODUCT_COLS).in('id', ids).eq('archived', false).then(({ data }) =>
      setUsual(((data as Product[]) || []).sort((a, b) => (rank.get(a.id) ?? 99) - (rank.get(b.id) ?? 99))));
  }, [mine, rank]);
  useEffect(() => {
    const s = quick.words.replace(/[%,()]/g, ' ').trim();
    if (s.length < 2) { setRows([]); return; }
    const t = setTimeout(async () => {
      // every word must match (name or code), so "yogi 2 seater" finds "Yogi - Two Seater"-like names by its words
      const words = s.toLowerCase().split(' ').filter((w) => w.length > 1).slice(0, 4);
      const key = [...words].sort((a, b) => b.length - a.length)[0] || s;
      let query = supabase.from('products').select(PRODUCT_COLS).or(`name.ilike.%${key}%,code.ilike.%${key}%,legacy_code.ilike.%${key}%`)
        .order('use_count', { ascending: false }).limit(60);
      if (!all) query = query.eq('is_catalogue', true).eq('archived', false);
      const { data } = await query;
      const hay = (p: Product) => `${p.name} ${p.code || ''} ${p.legacy_code || ''}`.toLowerCase();
      // every word must match; the salesperson's own usual items first
      const list = ((data as Product[]) || []).filter((p) => words.every((w) => hay(p).includes(w))).map((p, i) => ({ p, i })).sort((a, b) => ((rank.get(a.p.id) ?? 999) - (rank.get(b.p.id) ?? 999)) || a.i - b.i).map((x) => x.p);
      setRows(list.slice(0, 12));
    }, 200);
    return () => clearTimeout(t);
  }, [quick.words, all, rank]);
  const take = async (p: Product) => {
    await onProducts([p.id]);
    const d = Object.fromEntries(Object.entries(quick.dims).map(([key, v]) => [key, String(v)]));
    const base = startDims(p);
    onAdd({ product: p, description: p.name, unit_mrp: p.mrp != null ? String(p.mrp) : '', qty: String(quick.qty || 1),
      dims: { ...base, ...d }, option_group: isSelection ? (groups[groups.length - 1] || 'Option A') : '' });
    setQ(''); setRows([]);
  };
  // add a product by id (from a photo, spoken items or the enquiry), with the quantity, sizes and note that came with it
  const takeId = async (pid: string, extra?: TakeExtra) => {
    const { data } = await supabase.from('products').select(PRODUCT_COLS).eq('id', pid).maybeSingle();
    if (!data) return;
    const p = data as Product;
    await onProducts([p.id]);
    const d = Object.fromEntries(Object.entries(extra?.dims || {}).filter(([, v]) => v != null && v !== 0).map(([key, v]) => [key, String(v)]));
    onAdd({ product: p, description: p.name, unit_mrp: p.mrp != null ? String(p.mrp) : '', qty: String(extra?.qty || 1),
      dims: { ...startDims(p), ...d }, customisation_note: extra?.note || '', option_group: isSelection ? (groups[groups.length - 1] || 'Option A') : '' });
  };
  const packHits = quick.words.length >= 2 ? packs.filter((x) => x.name.toLowerCase().includes(quick.words.toLowerCase())) : [];

  const nextGroup = () => {
    const last = groups[groups.length - 1];
    if (!last) return 'Option A';
    const m = last.match(/^(.*?)([A-Z])$/);
    return m ? m[1] + String.fromCharCode(m[2].charCodeAt(0) + 1) : last + ' 2';
  };

  return (
    <div ref={box} className="mt-4 border-t border-ms-line pt-4">
      <FromEnquiry quoteId={quoteId} productIds={productIds} onTake={takeId} />
      <div className="flex flex-wrap items-center gap-2">
        <Input id="quick-add" placeholder="Type to add: oki 2 950x750 ↵  (press / to jump here)" value={q} onChange={(e) => setQ(e.target.value)}
          onFocus={() => setFocus(true)} onBlur={() => setTimeout(() => setFocus(false), 200)}
          onKeyDown={(e) => { if (e.key === 'Enter' && rows[0]) { e.preventDefault(); take(rows[0]); } if (e.key === 'Escape') { setQ(''); setRows([]); } }}
          className="min-w-[220px] flex-1" />
        <label className="flex items-center gap-1 text-xs text-ms-muted">
          <input type="checkbox" checked={all} onChange={(e) => setAll(e.target.checked)} /> Include past one-off items
        </label>
        <SmartButtons onSpeak={(t) => { setQ(t); document.getElementById('quick-add')?.focus(); }}
          onPhoto={() => setPanel(panel === 'photo' ? '' : 'photo')} onSay={() => setPanel(panel === 'say' ? '' : 'say')} />
        <Button size="sm" variant="ghost" onClick={() => onAdd({ description: '', dims: {} })}>+ Custom item</Button>
        <Button size="sm" variant="ghost" onClick={() => onAdd({ line_kind: 'section', description: '', qty: '0' })}>+ Section</Button>
        <Button size="sm" variant="ghost" onClick={() => onAdd({ line_kind: 'note', description: '', qty: '0' })}>+ Note</Button>
        {isSelection && (
          <Select className="w-auto" value="" onChange={(e) => e.target.value && onAdd({ line_kind: 'section', description: e.target.value, option_group: e.target.value, qty: '0' })}>
            <option value="">+ New option…</option>
            <option value={nextGroup()}>{nextGroup()}</option>
          </Select>
        )}
      </div>
      {panel === 'photo' && <PhotoFind onTake={async (pid) => { await takeId(pid); setPanel(''); }} onClose={() => setPanel('')}
        onCustom={(desc) => { onAdd({ description: desc, dims: {}, customisation_note: 'Made like the customer\'s photo' }); setPanel(''); }} />}
      {panel === 'say' && <SayItems onTake={takeId} onClose={() => setPanel('')} />}
      {rows.length > 0 && quickText(quick) && <p className="mt-1 text-[11px] text-ms-muted">Enter adds <b>{rows[0].name}</b> {quickText(quick)}</p>}
      {packHits.length > 0 && (
        <div className="mt-2 flex flex-wrap gap-1.5">
          {packHits.map((x) => <button key={x.id} onClick={() => { onPack(x.id); setQ(''); }} className="rounded-full border border-ms-accent bg-ms-accent-soft px-3 py-1 text-xs font-semibold text-ms-accent">
            Room pack: {x.name} · {x.items} items{x.bundle_price ? ` · ${money(x.bundle_price)}` : ''}</button>)}
        </div>
      )}
      {!q && (focus || packs.length > 0) && (usual.length > 0 || packs.length > 0) && (
        <div className="mt-2 flex flex-wrap items-center gap-1.5">
          {usual.length > 0 && <span className="text-[11px] font-semibold text-ms-muted">Your usual:</span>}
          {usual.map((p) => <button key={p.id} onMouseDown={(e) => e.preventDefault()} onClick={() => take(p)}
            className="flex items-center gap-1.5 rounded-full border border-ms-line px-2 py-0.5 text-xs hover:border-ms-ink">
            {p.image_path && urls[p.image_path] && <img src={urls[p.image_path]} alt="" className="h-5 w-5 rounded-full object-cover" />}{p.name}</button>)}
          {packs.length > 0 && <span className="ml-2 text-[11px] font-semibold text-ms-muted">Room packs:</span>}
          {packs.slice(0, 6).map((x) => <button key={x.id} onClick={() => onPack(x.id)} className="rounded-full border border-ms-line px-2 py-0.5 text-xs hover:border-ms-ink">{x.name} · {x.items}</button>)}
        </div>
      )}
      {!isSelection && rows.length === 0 && (
        <Hints quoteId={quoteId} productIds={productIds} onTake={async (hint) => {
          const { data } = await supabase.from('products').select(PRODUCT_COLS).eq('id', hint.id).maybeSingle();
          const p = (data as Product | null) || hint;
          await onProducts([p.id]);
          onAdd({ product: p, description: p.name, unit_mrp: p.mrp != null ? String(p.mrp) : '' });
          supabase.rpc('os_quote_hint_taken', { p_quote: quoteId, p_product: p.id }).then(() => null);
        }} />
      )}
      {rows.length > 0 && (
        <ul className="mt-2 max-h-80 divide-y divide-ms-line overflow-y-auto rounded-ms border border-ms-line">
          {rows.map((p) => (
            <li key={p.id}>
              <button className="flex w-full items-center gap-3 px-3 py-2 text-left hover:bg-ms-surface-2"
                onClick={() => take(p)}>
                <span className="h-10 w-10 shrink-0 overflow-hidden rounded-ms border border-ms-line bg-ms-surface-2">
                  {p.image_path && urls[p.image_path] && <img src={urls[p.image_path]} alt="" className="h-full w-full object-cover" />}
                </span>
                <span className="min-w-0 flex-1">
                  <span className="block truncate text-sm font-semibold">{p.name}</span>
                  <span className="block text-xs text-ms-muted">{p.code || p.legacy_code || '—'}{rank.has(p.id) ? ' · you quote this often' : ''}</span>
                </span>
                <span className="text-sm">{money(p.mrp)}</span>
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

interface Hint { id: string; name: string; code: string | null; mrp: number | null; image_path: string | null; with_name: string | null; orders: number; quotes: number; set_name: string | null }

/** "Customers also took": products often ordered together with what is already on this quote. */
function Hints({ quoteId, productIds, onTake }: { quoteId: string; productIds: string[]; onTake: (p: Product) => Promise<void> }) {
  const [hints, setHints] = useState<Hint[]>([]);
  const key = [...productIds].sort().join(',');
  useEffect(() => {
    if (!key) { setHints([]); return; }
    const t = setTimeout(() => {
      supabase.rpc('os_quote_hints', { p_quote: quoteId, p_products: key.split(','), p_limit: 5 })
        .then(({ data }) => setHints((data as Hint[]) || []));
    }, 600);
    return () => clearTimeout(t);
  }, [quoteId, key]);
  const urls = useSignedUrls('os-catalogue', hints.map((h) => h.image_path));
  if (hints.length === 0) return null;
  return (
    <div className="mt-3">
      <p className="mb-1.5 text-xs font-semibold text-ms-muted">Customers also took</p>
      <div className="flex gap-2 overflow-x-auto pb-1">
        {hints.map((h) => (
          <button key={h.id} title={h.set_name ? `Part of the set "${h.set_name}"` : `Taken with ${h.with_name} in ${h.orders} order(s)`}
            onClick={() => { setHints((x) => x.filter((y) => y.id !== h.id)); onTake({ id: h.id, name: h.name, code: h.code, legacy_code: null, mrp: h.mrp, image_path: h.image_path, brand_id: null }); }}
            className="flex w-56 shrink-0 items-center gap-2 rounded-ms border border-ms-line bg-ms-surface p-2 text-left hover:border-ms-accent">
            <span className="h-11 w-11 shrink-0 overflow-hidden rounded-[8px] bg-ms-surface-2">
              {h.image_path && urls[h.image_path] && <img src={urls[h.image_path]} alt="" className="h-full w-full object-cover" />}
            </span>
            <span className="min-w-0 flex-1">
              <span className="block truncate text-sm font-semibold">{h.name}</span>
              <span className="block truncate text-[11px] text-ms-muted">{h.set_name ? `In the set ${h.set_name}` : `With ${h.with_name} · ${h.orders} orders`}</span>
              <span className="block text-xs font-semibold">+ {money(h.mrp)}</span>
            </span>
          </button>
        ))}
      </div>
    </div>
  );
}

/** A folded section for settings that are rarely changed, so the side column stays short. */
function Fold({ title, hint, children }: { title: string; hint: string; children: React.ReactNode }) {
  return (
    <details className="group rounded-ms border border-ms-line/70 bg-ms-surface shadow-ms">
      <summary className="flex cursor-pointer list-none items-center justify-between gap-2 px-5 py-4">
        <span className="text-[15px] font-bold">{title}</span>
        <span className="text-xs font-semibold text-ms-accent group-open:hidden" title={hint}>Show</span>
      </summary>
      <div className="px-2 pb-2 [&>section]:border-0 [&>section]:shadow-none">{children}</div>
    </details>
  );
}
