'use client';

// The cost editor used everywhere in Costing (cost sheets, Sales requests, project items), laid out like the cost
// accountant's sheet: materials in its column order (aluminium, MS, SS, wicker, rope, fabric) with a named grade, weight
// and wastage, then every other cost head of the sheet in its order. Every change is saved
// by itself after a short pause and the server works out all totals, price, MRP and margins from approved rates, so there
// is only ever one formula. Figures that came from a similar product show the suggested value beside them; a changed
// figure is marked. History of every saved version and photos of the working papers sit beside the lines.

import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Card, Input, Notice } from '@ms/ui/components';
import { History, Search, X } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { COST_GROUPS, type CostGroup, type MaterialRow, type SheetLine, type SheetView, pct, rupees } from '@/lib/costing';
import { useLang } from '@/lib/costingLang';
import WorkingPapers from '@/components/costing/WorkingPapers';

interface Head { code: string; name: string; sort: number }
interface EditLine { key: string; line_type: 'material' | 'fixed'; material_id: string; qty: string; wastage: string; head_code: string; amount: string; note: string }
export interface SuggestedLine { id: string; line_type: string; name: string; new_qty?: number; new_cost?: number; factor?: number }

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

const gradeLabel = (m: MaterialRow, unit: string) => {
  const nm = m.name.replace(/^[^·]*·\s*/, '');
  return /₹/.test(nm) ? nm : `${nm} · ₹${Number(m.rate ?? 0).toLocaleString('en-IN')}/${unit}`;
};

export default function SheetEditor({ sheet, onSaved, extraPayload, suggested, discountPct, papersEntity, compact }:
  { sheet: SheetView; onSaved: () => void; extraPayload?: () => Record<string, unknown>; suggested?: SuggestedLine[] | null;
    discountPct?: number | null; papersEntity?: { type: string; id: string }; compact?: boolean }) {
  const { t } = useLang();
  const [materials, setMaterials] = useState<MaterialRow[]>([]);
  const [heads, setHeads] = useState<Head[]>([]);
  const [lines, setLines] = useState<EditLine[]>([]);
  const [state, setState] = useState<'idle' | 'dirty' | 'saving' | 'saved'>('idle');
  const [error, setError] = useState('');
  const [showHistory, setShowHistory] = useState(false);
  const [ownFor, setOwnFor] = useState<string | null>(null);   // line key whose own rate is being typed
  const [ownRate, setOwnRate] = useState('');
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const latest = useRef<EditLine[]>([]);
  const editable = sheet.can_edit;

  const loadMaterials = useCallback(async () => {
    const [m, h] = await Promise.all([
      supabase.from('cost_material_list').select('*').order('name'),
      supabase.from('cost_heads').select('*').eq('is_active', true).order('sort'),
    ]);
    setMaterials((m.data as MaterialRow[]) || []);
    setHeads((h.data as Head[]) || []);
  }, []);
  useEffect(() => { loadMaterials(); }, [loadMaterials]);
  // reload from the server only when nothing is waiting to be saved
  useEffect(() => {
    if (state === 'dirty' || state === 'saving') return;
    const pending = latest.current.filter((l) => !complete(l));
    const l = [...sheet.lines.map(toEdit), ...pending];
    setLines(l); latest.current = l;
  }, [sheet]); // eslint-disable-line react-hooks/exhaustive-deps
  const mats = useMemo(() => new Map(materials.map((m) => [m.id, m])), [materials]);
  const grades = useMemo(() => {
    const out = new Map<CostGroup, MaterialRow[]>();
    COST_GROUPS.forEach((g) => out.set(g.code, materials.filter((m) => m.cost_group === g.code && !m.is_one_off && m.is_active)
      .sort((x, y) => (y.sheet_count || 0) - (x.sheet_count || 0))));
    return out;
  }, [materials]);

  const save = useCallback(async () => {
    setState('saving'); setError('');
    const payload = {
      ...(extraPayload ? extraPayload() : {}),
      lines: latest.current.filter((l) => l.line_type === 'material' || l.amount !== '').map((l) => (l.line_type === 'material'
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
  const addMaterial = (g: CostGroup | null) => {
    const first = g ? grades.get(g)?.[0] : undefined;
    const next = [...lines, { key: key(), line_type: 'material' as const, material_id: first?.id || '', qty: '', wastage: '', head_code: '', amount: '', note: '' }];
    if (first) update(next); else { setLines(next); latest.current = next; }
  };
  const setHead = (code: string, amount: string) => {
    const has = lines.find((l) => l.line_type === 'fixed' && l.head_code === code);
    if (has) update(amount === '' ? lines.filter((l) => l.key !== has.key) : lines.map((l) => (l.key === has.key ? { ...l, amount } : l)));
    else if (amount !== '') update([...lines, { key: key(), line_type: 'fixed', material_id: '', qty: '', wastage: '', head_code: code, amount, note: '' }]);
  };
  const useOwnRate = async (k: string, g: CostGroup) => {
    const r = Number(ownRate);
    if (!ownRate || Number.isNaN(r)) return;
    const { data, error: e } = await supabase.rpc('os_cost_own_rate', { p_group: g, p_rate: r });
    if (e) { setError(rpcError(e)); return; }
    await loadMaterials();
    setOwnFor(null); setOwnRate('');
    change(k, { material_id: data as string });
  };

  // the server's figures per line: the server keeps complete lines only, in the same order
  const sent = (l: EditLine) => complete(l) && (l.line_type === 'material' || l.amount !== '');
  const srvIdx = useMemo(() => { let n = 0; return lines.map((l) => (sent(l) ? n++ : -1)); }, [lines]); // eslint-disable-line react-hooks/exhaustive-deps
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

  const rows = lines.map((l, i) => ({ l, i }));
  const groupOf = (l: EditLine) => (l.line_type === 'material' ? (mats.get(l.material_id)?.cost_group || null) : null);
  const matRows = rows.filter(({ l }) => l.line_type === 'material');
  const sheetRows = COST_GROUPS.flatMap((g) => matRows.filter(({ l }) => groupOf(l) === g.code).map((r) => ({ ...r, g })));
  const otherRows = matRows.filter(({ l }) => !groupOf(l) && (l.material_id || !sheetRows.some((x) => x.l.key === l.key)));
  const matTotal = matRows.reduce((n, { i }) => n + Number(srvByIndex(i)?.cost ?? 0), 0);
  const fixTotal = rows.filter(({ l }) => l.line_type === 'fixed').reduce((n, { i }) => n + Number(srvByIndex(i)?.cost ?? 0), 0);
  const statusText = state === 'saving' || state === 'dirty' ? t('saving') : t('saved');
  const cell = 'rounded-ms border border-ms-line bg-ms-surface px-2 py-1.5 text-sm';

  const sugNote = (l: EditLine) => {
    const sug = sugMap.get(l.key);
    if (!sug) return null;
    const v = l.line_type === 'material' ? sug.new_qty : sug.new_cost;
    if (v == null) return null;
    const cur = Number(l.line_type === 'material' ? l.qty : l.amount);
    const changed = Math.abs(cur - Number(v)) > 0.0005;
    return <div className={`text-[11px] ${changed ? 'font-semibold text-ms-warn' : 'text-ms-muted'}`}>{t('suggested')} {l.line_type === 'material' ? Number(v) : rupees(Number(v))}{sug.factor && sug.factor !== 1 ? ` (×${sug.factor})` : ''}</div>;
  };

  return (
    <div className="min-w-0 space-y-4">
      {error && <Notice tone="bad">{error}</Notice>}
      {sheet.missing_rates > 0 && <Notice tone="warn">{sheet.missing_rates} × {t('no_rate')}. → Rates</Notice>}
      <div className={compact ? 'grid min-w-0 gap-4 [&>*]:min-w-0' : 'grid min-w-0 gap-4 2xl:grid-cols-[minmax(0,1fr)_300px] [&>*]:min-w-0'}>
        <Card title={t('lines')} actions={<span className={`text-xs ${state === 'dirty' || state === 'saving' ? 'text-ms-warn' : 'text-ms-muted'}`}>{statusText}</span>}>
          {/* ── materials, in the sheet's column order ── */}
          <div className="mb-1 flex items-center justify-between border-b border-ms-line pb-1">
            <h4 className="text-xs font-bold uppercase tracking-wider text-ms-muted">{t('materials')}</h4>
            <span className="text-xs tabular-nums text-ms-muted">{rupees(matTotal)}</span>
          </div>
          <div className="overflow-x-auto">
            <table className={`w-full text-sm ${compact ? "" : "min-w-[460px]"}`}>
              <thead><tr className="text-left text-[11px] uppercase tracking-wider text-ms-muted">
                <th className="w-24 py-1 pr-2 font-semibold">{t('mat_col')}</th><th className="py-1 pr-2 font-semibold">{t('grade')}</th>
                <th className="w-28 py-1 pr-2 text-right font-semibold">{t('weight')}</th><th className="w-16 py-1 pr-2 text-right font-semibold">{t('waste')}</th>
                <th className={`w-24 py-1 text-right font-semibold ${compact ? 'hidden' : ''}`}>{t('cost')}</th><th className="w-6" />
              </tr></thead>
              <tbody>
                {sheetRows.map(({ l, i, g }) => {
                  const m = mats.get(l.material_id); const srv = srvByIndex(i);
                  const list = grades.get(g.code) || [];
                  const opts = m && !list.some((x) => x.id === m.id) ? [m, ...list] : list;
                  return (
                    <tr key={l.key} className={`border-t border-ms-line/60 align-top ${sugMap.get(l.key) && Math.abs(Number(l.qty) - Number(sugMap.get(l.key)?.new_qty)) > 0.0005 ? 'bg-ms-warn/10' : ''}`}>
                      <td className="py-1.5 pr-2 font-semibold">{g.label}{compact && <div className="mt-1 font-semibold tabular-nums text-ms-ink">{srv ? rupees(srv.cost) : '…'}</div>}</td>
                      <td className="py-1.5 pr-2">
                        {editable ? (ownFor === l.key ? (
                          <div className="flex items-center gap-1">
                            <span className="text-xs text-ms-muted">₹</span>
                            <Input autoFocus inputMode="decimal" className="w-24 text-right" value={ownRate} placeholder={`/${g.unit}`}
                              onChange={(e) => setOwnRate(num(e.target.value))} onKeyDown={(e) => { if (e.key === 'Enter') useOwnRate(l.key, g.code); if (e.key === 'Escape') setOwnFor(null); }} />
                            <button className="text-xs font-semibold text-ms-accent" onClick={() => useOwnRate(l.key, g.code)}>OK</button>
                            <button className="text-xs text-ms-muted" onClick={() => setOwnFor(null)}>✕</button>
                          </div>
                        ) : (
                          <select className={`${cell} w-full min-w-[9.5rem]`} value={l.material_id}
                            onChange={(e) => { if (e.target.value === '__own') { setOwnFor(l.key); setOwnRate(m?.rate != null ? String(m.rate) : ''); } else change(l.key, { material_id: e.target.value }); }}>
                            {opts.map((x) => <option key={x.id} value={x.id}>{gradeLabel(x, g.unit)}</option>)}
                            <option value="__own">{t('own_rate')}…</option>
                          </select>
                        )) : <span>{m ? gradeLabel(m, g.unit) : srv?.name}</span>}
                      </td>
                      <td className="py-1.5 pr-2">
                        {editable ? <div className="flex items-center gap-1"><Input value={l.qty} inputMode="decimal" className="w-20 shrink-0 text-right" placeholder="0" onChange={(e) => change(l.key, { qty: num(e.target.value) })} /><span className="w-5 text-xs text-ms-muted">{g.unit}</span></div>
                          : <span className="tabular-nums">{l.qty} {g.unit}</span>}
                        {sugNote(l)}
                      </td>
                      <td className="py-1.5 pr-2">
                        {editable ? <Input value={l.wastage} inputMode="decimal" className="w-16 text-right" placeholder={`${m?.wastage_used ?? ''}%`} onChange={(e) => change(l.key, { wastage: num(e.target.value) })} />
                          : <span className="text-xs text-ms-muted">{srv?.wastage_pct ?? m?.wastage_used ?? 0}%</span>}
                      </td>
                      <td className={`py-1.5 text-right ${compact ? 'hidden' : ''}`}>
                        <div className="font-semibold tabular-nums">{srv ? rupees(srv.cost) : '…'}</div>
                        {srv?.total_qty != null && <div className="text-[11px] text-ms-muted">{Number(srv.total_qty)} {g.unit} × {rupees(srv.rate)}</div>}
                      </td>
                      <td className="py-1.5 pl-1 text-right">{editable && <button className="text-ms-muted hover:text-ms-bad" aria-label="Remove line" onClick={() => remove(l.key)}><X className="h-4 w-4" /></button>}</td>
                    </tr>
                  );
                })}
                {otherRows.map(({ l, i }) => {
                  const m = mats.get(l.material_id); const srv = srvByIndex(i);
                  return (
                    <tr key={l.key} className="border-t border-ms-line/60 align-top">
                      <td className="py-1.5 pr-2 text-ms-muted">{t('other')}{compact && <div className="mt-1 font-semibold tabular-nums text-ms-ink">{srv ? rupees(srv.cost) : '…'}</div>}</td>
                      <td className="py-1.5 pr-2">{editable ? <MaterialPicker value={l.material_id} materials={materials} kinds={[]} placeholder={t('pick_material')} onPick={(id) => change(l.key, { material_id: id })} /> : <span>{srv?.name || m?.name}</span>}</td>
                      <td className="py-1.5 pr-2">{editable ? <div className="flex items-center gap-1"><Input value={l.qty} inputMode="decimal" className="w-20 shrink-0 text-right" onChange={(e) => change(l.key, { qty: num(e.target.value) })} /><span className="w-5 text-xs text-ms-muted">{m?.unit}</span></div> : <span>{l.qty} {m?.unit}</span>}</td>
                      <td className="py-1.5 pr-2">{editable && <Input value={l.wastage} inputMode="decimal" className="w-16 text-right" placeholder={`${m?.wastage_used ?? ''}%`} onChange={(e) => change(l.key, { wastage: num(e.target.value) })} />}</td>
                      <td className={`py-1.5 text-right font-semibold tabular-nums ${compact ? 'hidden' : ''}`}>{srv ? rupees(srv.cost) : '…'}</td>
                      <td className="py-1.5 pl-1 text-right">{editable && <button className="text-ms-muted hover:text-ms-bad" aria-label="Remove line" onClick={() => remove(l.key)}><X className="h-4 w-4" /></button>}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
          {editable && (
            <div className="mt-2 flex flex-wrap items-center gap-1.5 text-xs">
              <span className="text-ms-muted">{t('add')}:</span>
              {COST_GROUPS.map((g) => <button key={g.code} className="rounded-full border border-ms-line px-2.5 py-1 font-semibold hover:border-ms-accent hover:text-ms-accent" onClick={() => addMaterial(g.code)}>+ {g.label}</button>)}
              <button className="ml-1 text-ms-muted underline-offset-2 hover:underline" onClick={() => addMaterial(null)}>{t('store_item')}</button>
            </div>
          )}

          {/* ── other costs, every head of the sheet in its order ── */}
          <div className="mb-1 mt-5 flex items-center justify-between border-b border-ms-line pb-1">
            <h4 className="text-xs font-bold uppercase tracking-wider text-ms-muted">{t('other_costs')}</h4>
            <span className="text-xs tabular-nums text-ms-muted">{rupees(fixTotal)}</span>
          </div>
          <div className={`grid gap-x-4 gap-y-1.5 ${compact ? 'sm:grid-cols-2' : 'sm:grid-cols-2 xl:grid-cols-3'}`}>
            {heads.filter((h) => editable || lines.some((l) => l.head_code === h.code)).map((h) => {
              const l = lines.find((x) => x.line_type === 'fixed' && x.head_code === h.code);
              const filled = !!l && l.amount !== '' && Number(l.amount) !== 0;
              return (
                <label key={h.code} className="flex min-w-0 items-center justify-between gap-2 text-sm">
                  <span className={`min-w-0 leading-tight ${filled ? 'font-semibold' : 'text-ms-muted'}`}>{h.name}</span>
                  <span className="flex flex-col items-end">
                    {editable ? <Input value={l?.amount ?? ''} inputMode="decimal" placeholder="—" className="w-24 text-right" onChange={(e) => setHead(h.code, num(e.target.value))} />
                      : <span className="tabular-nums">{rupees(Number(l?.amount || 0))}</span>}
                    {l && sugNote(l)}
                  </span>
                </label>
              );
            })}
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
        <R k={t('other_costs')} v={rupees(sheet.fixed_cost)} />
        <R k={<b>TOTAL</b>} v={<b>{rupees(sheet.total_cost)}</b>} />
        <R k={`+ ${t('factory_exp')}`} v={rupees(sheet.factory_expense)} />
        <R k={<b>GRAND TOTAL</b>} v={<b>{rupees(sheet.grand_total)}</b>} />
        <R k={`× ${Number(sheet.multiplier).toFixed(2).replace(/\.?0+$/, '')} + ${t('transport')} ${rupees(sheet.transport)}`} v={rupees(sheet.price)} />
        <R k={`+ GST ${sheet.gst_pct}% → MRP`} v={<b className="text-ms-accent">{rupees(sheet.suggested_mrp)}</b>} />
      </dl>
      {sheet.excel_total != null && Math.abs(Number(sheet.excel_total) - Number(sheet.total_cost)) > 1 && (
        <p className="mt-2 rounded-ms bg-ms-warn/10 px-2 py-1 text-[11px] text-ms-warn">{t('sheet_total_was')} {rupees(sheet.excel_total)}</p>
      )}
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

function R({ k, v }: { k: React.ReactNode; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="text-ms-muted">{k}</dt><dd className="tabular-nums">{v}</dd></div>;
}

