'use client';

// The cost editor used everywhere in Costing (cost sheets, Sales requests, project items). Lines are grouped the way the
// factory thinks (frame, weaving, fabric and cushions, coating, wood/stone/glass, labour, other). Every change is saved
// by itself after a short pause and the server works out all totals, price, MRP and margins from approved rates, so there
// is only ever one formula. Figures that came from a similar product show the suggested value beside them; a changed
// figure is marked. History of every saved version and photos of the working papers sit beside the lines.

import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Card, Input, Notice } from '@ms/ui/components';
import { History, Search, X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { type MaterialRow, type SheetLine, type SheetView, pct, rupees } from '@/lib/costing';
import { type WordKey, useLang } from '@/lib/costingLang';
import WorkingPapers from '@/components/costing/WorkingPapers';

interface Head { code: string; name: string; sort: number }
interface EditLine { key: string; line_type: 'material' | 'fixed'; material_id: string; qty: string; wastage: string; head_code: string; amount: string; note: string; sec?: WordKey }
export interface SuggestedLine { id: string; line_type: string; name: string; new_qty?: number; new_cost?: number; factor?: number }

type Sec = { key: WordKey; kinds: string[]; heads: string[] };
const SECTIONS: Sec[] = [
  { key: 'frame', kinds: ['metal'], heads: [] },
  { key: 'weave', kinds: ['weave'], heads: [] },
  { key: 'upholstery', kinds: ['fabric'], heads: ['cushion'] },
  { key: 'finishing', kinds: [], heads: ['powder_coating', 'paint', 'polish'] },
  { key: 'wood_stone', kinds: [], heads: ['wood_work', 'stone', 'glass'] },
  { key: 'labour', kinds: ['labour'], heads: ['labour_fabrication', 'labour_weaving', 'labour_special'] },
  { key: 'other', kinds: ['bought', 'process', 'other'], heads: ['interlock', 'hardware', 'accessory_loading', 'special_accessories', 'special_hardware', 'plant_maintenance', 'depreciation', 'other'] },
];

let seq = 0;
const key = () => `c${++seq}`;
const toEdit = (l: SheetLine): EditLine => ({
  key: key(), line_type: l.line_type, material_id: l.material_id || '', qty: l.qty != null ? String(Number(l.qty)) : '',
  wastage: l.wastage_override != null ? String(Number(l.wastage_override)) : '', head_code: l.head_code || '',
  amount: l.line_type === 'fixed' && l.cost != null ? String(Number(l.cost)) : '', note: l.note || '',
});
const num = (s: string) => s.replace(/[^\d.]/g, '');

export function useSheet(sheetId: string | null) {
  const [sheet, setSheet] = useState<SheetView | null>(null);
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    if (!sheetId) { setSheet(null); return; }
    const { data, error: e } = await supabase.rpc('os_cost_sheet_view', { p_sheet: sheetId });
    if (e) setError(rpcError(e)); else { setError(''); setSheet(data as SheetView); }
  }, [sheetId]);
  useEffect(() => { load(); }, [load]);
  return { sheet, error, reload: load };
}

const complete = (l: EditLine) => (l.line_type === 'material' ? !!l.material_id : !!l.head_code);

function secOf(l: EditLine, mats: Map<string, MaterialRow>): WordKey {
  if (l.sec) return l.sec;
  if (l.line_type === 'material') {
    const k = mats.get(l.material_id)?.kind || '';
    return (SECTIONS.find((s) => s.kinds.includes(k)) || SECTIONS[SECTIONS.length - 1]).key;
  }
  return (SECTIONS.find((s) => s.heads.includes(l.head_code)) || SECTIONS[SECTIONS.length - 1]).key;
}

function MaterialPicker({ value, materials, kinds, onPick, placeholder }:
  { value: string; materials: MaterialRow[]; kinds: string[]; onPick: (id: string) => void; placeholder: string }) {
  const [q, setQ] = useState('');
  const [open, setOpen] = useState(false);
  const cur = materials.find((m) => m.id === value);
  const list = useMemo(() => {
    const s = q.trim().toLowerCase();
    return materials.filter((m) => m.is_active && (!kinds.length || kinds.includes(m.kind) || s.length > 1)
      && (!s || m.name.toLowerCase().includes(s) || m.code.toLowerCase().includes(s))).slice(0, 40);
  }, [q, materials, kinds]);
  return (
    <div className="relative">
      <div className="flex items-center gap-1 rounded-ms border border-ms-line bg-ms-surface px-2">
        <Search className="h-3.5 w-3.5 shrink-0 text-ms-muted" />
        <input className="w-full bg-transparent py-1.5 text-sm outline-none" value={open ? q : cur?.name || ''} placeholder={placeholder}
          onFocus={() => { setOpen(true); setQ(''); }} onBlur={() => setTimeout(() => setOpen(false), 150)} onChange={(e) => setQ(e.target.value)} />
      </div>
      {open && (
        <ul className="absolute z-30 mt-1 max-h-64 w-full min-w-[260px] overflow-y-auto rounded-ms border border-ms-line bg-ms-surface shadow-lg">
          {list.length === 0 && <li className="px-2 py-1.5 text-xs text-ms-muted">—</li>}
          {list.map((m) => (
            <li key={m.id}><button type="button" className="flex w-full justify-between gap-2 px-2 py-1.5 text-left text-sm hover:bg-ms-surface-2"
              onMouseDown={(e) => { e.preventDefault(); onPick(m.id); setOpen(false); }}>
              <span className="truncate">{m.name}</span>
              <span className={`shrink-0 text-xs ${m.rate == null ? 'text-ms-bad' : 'text-ms-muted'}`}>{m.rate == null ? '—' : `${rupees(m.rate)}/${m.unit}`}</span>
            </button></li>
          ))}
        </ul>
      )}
    </div>
  );
}

export default function SheetEditor({ sheet, onSaved, extraPayload, suggested, discountPct, papersEntity, compact }:
  { sheet: SheetView; onSaved: () => void; extraPayload?: () => Record<string, unknown>; suggested?: SuggestedLine[] | null;
    discountPct?: number | null; papersEntity?: { type: string; id: string }; compact?: boolean }) {
  // compact: the editor sits in a narrow column (project item), so it stacks instead of following the screen width
  const col = compact
    ? { name: 'col-span-12', qty: 'col-span-5', waste: 'col-span-3', cost: 'col-span-3', grid: 'grid gap-4' }
    : { name: 'col-span-12 sm:col-span-5', qty: 'col-span-4 sm:col-span-2', waste: 'col-span-4 sm:col-span-2', cost: 'col-span-3 sm:col-span-2', grid: 'grid gap-4 2xl:grid-cols-[1fr_300px]' };
  const { t } = useLang();
  const [materials, setMaterials] = useState<MaterialRow[]>([]);
  const [heads, setHeads] = useState<Head[]>([]);
  const [lines, setLines] = useState<EditLine[]>([]);
  const [state, setState] = useState<'idle' | 'dirty' | 'saving' | 'saved'>('idle');
  const [error, setError] = useState('');
  const [showHistory, setShowHistory] = useState(false);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const latest = useRef<EditLine[]>([]);
  const editable = sheet.can_edit;

  useEffect(() => {
    (async () => {
      const [m, h] = await Promise.all([
        supabase.from('cost_material_list').select('*').order('kind').order('name'),
        supabase.from('cost_heads').select('*').eq('is_active', true).order('sort'),
      ]);
      setMaterials((m.data as MaterialRow[]) || []);
      setHeads((h.data as Head[]) || []);
    })();
  }, []);
  // reload from the server only when nothing is waiting to be saved
  useEffect(() => {
    if (state === 'dirty' || state === 'saving') return;
    // keep lines still being filled in (no material / cost head yet), which the server does not store
    const pending = latest.current.filter((l) => !complete(l));
    const l = [...sheet.lines.map(toEdit).map((x, j) => ({ ...x, sec: latest.current.filter(complete)[j]?.sec })), ...pending];
    setLines(l); latest.current = l;
  }, [sheet]); // eslint-disable-line react-hooks/exhaustive-deps
  const mats = useMemo(() => new Map(materials.map((m) => [m.id, m])), [materials]);

  const save = useCallback(async () => {
    setState('saving'); setError('');
    const payload = {
      ...(extraPayload ? extraPayload() : {}),
      lines: latest.current.map((l) => (l.line_type === 'material'
        ? { line_type: 'material', material_id: l.material_id, qty: l.qty, wastage_pct: l.wastage, note: l.note }
        : { line_type: 'fixed', head_code: l.head_code, amount: l.amount, note: l.note })),
    };
    const { error: e } = await supabase.rpc('os_cost_sheet_save', { p_sheet: sheet.id, p: payload });
    if (e) { setState('dirty'); setError(rpcError(e)); return; }
    setState('saved');
    onSaved();
  }, [sheet.id, extraPayload, onSaved]);

  const update = (next: EditLine[]) => {
    setLines(next); latest.current = next; setState('dirty');
    if (timer.current) clearTimeout(timer.current);
    timer.current = setTimeout(save, 900);
  };
  useEffect(() => () => { if (timer.current) clearTimeout(timer.current); }, []);
  const change = (k: string, p: Partial<EditLine>) => update(lines.map((l) => (l.key === k ? { ...l, ...p } : l)));
  const remove = (k: string) => update(lines.filter((l) => l.key !== k));
  const addLine = (s: Sec, type: 'material' | 'fixed') => {
    const next = [...lines, { key: key(), line_type: type, material_id: '', qty: '', wastage: '', head_code: type === 'fixed' ? (s.heads.find((h) => !lines.some((l) => l.head_code === h)) || s.heads[0] || 'other') : '', amount: '', note: '', sec: s.key }];
    if (type === 'fixed') update(next); else { setLines(next); latest.current = next; }
  };

  // the server's figures per line: the server keeps complete lines only, in the same order
  const srvIdx = useMemo(() => { let n = 0; return lines.map((l) => (complete(l) ? n++ : -1)); }, [lines]);
  const srvByIndex = (i: number) => (state === 'idle' || state === 'saved') && srvIdx[i] >= 0 ? sheet.lines[srvIdx[i]] : null;
  // suggested figures (from the similar product) matched by material / cost head name
  const sugMap = useMemo(() => {
    const out = new Map<string, SuggestedLine>();
    if (!suggested) return out;
    const used = new Set<number>();
    lines.forEach((l) => {
      const nm = l.line_type === 'material' ? mats.get(l.material_id)?.name : heads.find((h) => h.code === l.head_code)?.name;
      const j = suggested.findIndex((s, k) => !used.has(k) && s.line_type === l.line_type && s.name === nm);
      if (j >= 0) { used.add(j); out.set(l.key, suggested[j]); }
    });
    return out;
  }, [suggested, lines, mats, heads]);
  const sugFor = (i: number) => sugMap.get(lines[i].key) || null;

  const grouped = SECTIONS.map((s) => ({ s, rows: lines.map((l, i) => ({ l, i })).filter(({ l }) => secOf(l, mats) === s.key) }));
  const statusText = state === 'saving' || state === 'dirty' ? t('saving') : t('saved');

  return (
    <div className="space-y-4">
      {error && <Notice tone="bad">{error}</Notice>}
      {sheet.missing_rates > 0 && <Notice tone="warn">{sheet.missing_rates} × {t('no_rate')}. → Rates</Notice>}
      <div className={col.grid}>
        <Card title={t('lines')} actions={<span className={`text-xs ${state === 'dirty' || state === 'saving' ? 'text-ms-warn' : 'text-ms-muted'}`}>{statusText}</span>}>
          <div className="space-y-5">
            {grouped.map(({ s, rows }) => (rows.length > 0 || editable) && (
              <section key={s.key}>
                <div className="mb-1.5 flex items-center justify-between gap-2 border-b border-ms-line pb-1">
                  <h4 className="text-xs font-bold uppercase tracking-wider text-ms-muted">{t(s.key)}</h4>
                  <span className="text-xs tabular-nums text-ms-muted">
                    {rupees(rows.reduce((n, { i }) => n + Number(srvByIndex(i)?.cost ?? 0), 0))}
                  </span>
                </div>
                <div className="space-y-1.5">
                  {rows.map(({ l, i }) => {
                    const srv = srvByIndex(i);
                    const m = mats.get(l.material_id);
                    const sug = sugFor(i);
                    const sugVal = sug ? (l.line_type === 'material' ? sug.new_qty : sug.new_cost) : null;
                    const curVal = Number(l.line_type === 'material' ? l.qty : l.amount);
                    const changed = sugVal != null && Math.abs(curVal - Number(sugVal)) > 0.0005;
                    return (
                      <div key={l.key} className={`grid grid-cols-12 items-center gap-2 rounded-ms px-1.5 py-1 text-sm ${changed ? 'bg-ms-warn/10' : ''}`}>
                        <div className={col.name}>
                          {l.line_type === 'material' ? (editable
                            ? <MaterialPicker value={l.material_id} materials={materials} kinds={s.kinds} placeholder={t('pick_material')} onPick={(id) => change(l.key, { material_id: id })} />
                            : <span className="font-semibold">{srv?.name || m?.name}</span>)
                            : (editable ? (
                              <select className="w-full rounded-ms border border-ms-line bg-ms-surface px-2 py-1.5 text-sm" value={l.head_code} onChange={(e) => change(l.key, { head_code: e.target.value })}>
                                {heads.map((h) => <option key={h.code} value={h.code}>{h.name}</option>)}
                              </select>) : <span className="font-semibold">{heads.find((h) => h.code === l.head_code)?.name || l.head_code}</span>)}
                          {l.note && <div className="mt-0.5 truncate text-[11px] text-ms-muted" title={l.note}>{l.note}</div>}
                        </div>
                        <div className={col.qty}>
                          {editable ? (
                            <div className="flex items-center gap-1">
                              <Input value={l.line_type === 'material' ? l.qty : l.amount} inputMode="decimal" className="text-right"
                                placeholder={l.line_type === 'material' ? m?.unit || 'qty' : '₹'}
                                onChange={(e) => change(l.key, l.line_type === 'material' ? { qty: num(e.target.value) } : { amount: num(e.target.value) })} />
                              {l.line_type === 'material' && <span className="w-6 text-xs text-ms-muted">{m?.unit}</span>}
                            </div>
                          ) : <span className="tabular-nums">{l.line_type === 'material' ? `${l.qty} ${m?.unit || ''}` : rupees(Number(l.amount))}</span>}
                          {sugVal != null && <div className={`mt-0.5 text-right text-[11px] ${changed ? 'font-semibold text-ms-warn' : 'text-ms-muted'}`}>
                            {t('suggested')} {l.line_type === 'material' ? Number(sugVal) : rupees(Number(sugVal))}{sug?.factor && sug.factor !== 1 ? ` (×${sug.factor})` : ''}</div>}
                        </div>
                        <div className={`${col.waste} text-xs text-ms-muted`}>
                          {l.line_type === 'material' && (editable
                            ? <Input value={l.wastage} inputMode="decimal" className="text-right" placeholder={`${m?.wastage_used ?? ''}% ${t('waste')}`} onChange={(e) => change(l.key, { wastage: num(e.target.value) })} />
                            : <>+{srv?.wastage_pct ?? m?.wastage_used ?? 0}% {t('waste')}</>)}
                        </div>
                        <div className={`${col.cost} text-right`}>
                          <div className="font-semibold tabular-nums">{srv ? rupees(srv.cost) : '…'}</div>
                          {l.line_type === 'material' && <div className={`text-[11px] ${(srv?.rate ?? m?.rate) == null ? 'text-ms-bad' : 'text-ms-muted'}`}>
                            {(srv?.rate ?? m?.rate) != null ? `@ ${rupees(srv?.rate ?? m?.rate)}` : t('no_rate')}</div>}
                        </div>
                        {editable && <button className="col-span-1 justify-self-end text-ms-muted hover:text-ms-bad" aria-label="Remove line" onClick={() => remove(l.key)}><X className="h-4 w-4" /></button>}
                      </div>
                    );
                  })}
                  {editable && (
                    <div className="flex gap-3 pl-1.5 pt-0.5 text-xs font-semibold">
                      {s.kinds.length > 0 && <button className="text-ms-muted hover:text-ms-accent" onClick={() => addLine(s, 'material')}>{t('add_material')}</button>}
                      {s.heads.length > 0 && <button className="text-ms-muted hover:text-ms-accent" onClick={() => addLine(s, 'fixed')}>{t('add_amount')}</button>}
                    </div>
                  )}
                </div>
              </section>
            ))}
          </div>
        </Card>
        <div className="space-y-4">
          <Summary sheet={sheet} discountPct={discountPct} />
          {papersEntity && <WorkingPapers entityType={papersEntity.type} entityId={papersEntity.id} canAdd />}
          {!papersEntity && <WorkingPapers entityType="cost_sheet" entityId={sheet.id} canAdd={editable} />}
          <Card title={t('versions')} actions={<button className="text-xs font-semibold text-ms-muted hover:text-ms-accent" onClick={() => setShowHistory((v) => !v)}>
            <History className="inline h-3.5 w-3.5" /> {showHistory ? '−' : '+'}</button>}>
            {showHistory ? <SheetHistory sheetId={sheet.id} /> : <p className="text-xs text-ms-muted">{t('versions')} · {sheet.versions.length}</p>}
          </Card>
        </div>
      </div>
    </div>
  );
}

function Summary({ sheet, discountPct }: { sheet: SheetView; discountPct?: number | null }) {
  const { t } = useLang();
  const floor = sheet.floor_pct;
  const disc = discountPct ?? null;
  const net = disc != null ? Number(sheet.suggested_mrp) * (1 - disc / 100) / (1 + sheet.gst_pct / 100) : null;
  const m = net && net > 0 ? ((net - Number(sheet.unit_cost)) / net) * 100 : null;
  const below = m != null && floor != null && m < floor;
  return (
    <Card title={t('cost_price')}>
      <div className="mb-3 grid grid-cols-2 gap-2">
        <Big label={t('unit_cost')} value={rupees(sheet.unit_cost)} />
        <Big label={t('suggested_mrp')} value={rupees(sheet.suggested_mrp)} accent />
        {disc != null && <Big label={`${t('project_price')} (−${disc}%)`} value={rupees(net)} />}
        {disc != null && <Big label={t('margin')} value={pct(m)} tone={below ? 'bad' : 'ok'} sub={`${t('floor')} ${pct(floor, 0)}`} />}
      </div>
      <dl className="space-y-1 text-xs">
        <R k={t('materials_cost')} v={rupees(sheet.material_cost)} />
        <R k={t('fixed_cost')} v={rupees(sheet.fixed_cost)} />
        <R k={t('factory_exp')} v={rupees(sheet.factory_expense)} />
        <R k={t('transport')} v={rupees(sheet.transport)} />
        <R k={`${t('price')} (×${Number(sheet.multiplier).toFixed(2)})`} v={rupees(sheet.price)} />
      </dl>
      <div className="mt-3 border-t border-ms-line pt-2">
        <div className="mb-1 text-[11px] font-bold uppercase tracking-wider text-ms-muted">{t('channels')}</div>
        {sheet.channels.map((c) => (
          <div key={c.code} className="flex justify-between text-xs">
            <span className="text-ms-muted">{c.name} −{c.discount_pct}%</span>
            <span className={`tabular-nums ${c.margin_pct != null && floor != null && c.margin_pct < floor ? 'font-semibold text-ms-bad' : ''}`}>{rupees(c.net)} · {pct(c.margin_pct)}</span>
          </div>
        ))}
      </div>
    </Card>
  );
}

function Big({ label, value, accent, tone, sub }: { label: string; value: string; accent?: boolean; tone?: 'ok' | 'bad'; sub?: string }) {
  return (
    <div className="rounded-ms border border-ms-line px-2.5 py-2">
      <div className="text-[11px] text-ms-muted">{label}</div>
      <div className={`text-lg font-bold tabular-nums ${accent ? 'text-ms-accent' : tone === 'bad' ? 'text-ms-bad' : tone === 'ok' ? 'text-ms-ok' : ''}`}>{value}</div>
      {sub && <div className="text-[11px] text-ms-muted">{sub}</div>}
    </div>
  );
}

interface HistRow { id: string; at: string; by: string | null; status: string | null; unit_cost: number | null; suggested_mrp: number | null; lines: { line_type: string; material: string | null; unit: string | null; qty: number | null; head: string | null; amount: number | null }[] }
export function SheetHistory({ sheetId }: { sheetId: string }) {
  const { t } = useLang();
  const [rows, setRows] = useState<HistRow[] | null>(null);
  const [open, setOpen] = useState<string | null>(null);
  useEffect(() => { supabase.rpc('os_cost_sheet_history_view', { p_sheet: sheetId }).then(({ data }) => setRows((data as HistRow[]) || [])); }, [sheetId]);
  if (!rows) return <p className="text-xs text-ms-muted">…</p>;
  if (!rows.length) return <p className="text-xs text-ms-muted">{t('no_history')}</p>;
  return (
    <ul className="max-h-80 space-y-1 overflow-y-auto text-xs">
      {rows.map((r, k) => {
        const prev = rows[k + 1];
        const d = prev && r.unit_cost != null && prev.unit_cost != null ? Number(r.unit_cost) - Number(prev.unit_cost) : null;
        return (
          <li key={r.id} className="rounded-ms border border-ms-line px-2 py-1.5">
            <button className="flex w-full justify-between gap-2 text-left" onClick={() => setOpen(open === r.id ? null : r.id)}>
              <span>{when(r.at)} · {r.by || '—'}</span>
              <span className="tabular-nums font-semibold">{rupees(r.unit_cost)}{d ? <span className={d > 0 ? ' text-ms-bad' : ' text-ms-ok'}> {d > 0 ? '+' : ''}{rupees(d)}</span> : null}</span>
            </button>
            {open === r.id && (
              <ul className="mt-1 space-y-0.5 text-ms-muted">
                {r.lines.map((l, j) => <li key={j}>{l.line_type === 'material' ? `${l.material}: ${l.qty} ${l.unit || ''}` : `${l.head}: ${rupees(l.amount)}`}</li>)}
                <li>MRP {rupees(r.suggested_mrp)}{r.status ? ` · ${r.status}` : ''}</li>
              </ul>
            )}
          </li>
        );
      })}
    </ul>
  );
}

// The full breakdown, still used by pages that show a sheet without editing it
export function Breakdown({ sheet }: { sheet: SheetView }) {
  return <Summary sheet={sheet} />;
}

function R({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="text-ms-muted">{k}</dt><dd className="tabular-nums">{v}</dd></div>;
}

