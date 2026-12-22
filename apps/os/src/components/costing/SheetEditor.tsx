'use client';

// Cost sheet lines and the server's breakdown: materials (weight × rate from the rate master, plus wastage) and
// fixed amounts (cushion, coating, labour, …). Totals, price, MRP and margins are always worked out by the server.

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { MATERIAL_KIND, type MaterialRow, type SheetLine, type SheetView, pct, rupees } from '@/lib/costing';

interface Head { code: string; name: string; sort: number }
interface EditLine { key: string; line_type: 'material' | 'fixed'; material_id: string; qty: string; wastage: string; head_code: string; amount: string; note: string }

let seq = 0;
const key = () => `c${++seq}`;
const toEdit = (l: SheetLine): EditLine => ({
  key: key(), line_type: l.line_type, material_id: l.material_id || '', qty: l.qty != null ? String(Number(l.qty)) : '',
  wastage: l.wastage_override != null ? String(Number(l.wastage_override)) : '', head_code: l.head_code || '',
  amount: l.line_type === 'fixed' && l.cost != null ? String(Number(l.cost)) : '', note: l.note || '',
});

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

export default function SheetEditor({ sheet, onSaved, extraPayload }:
  { sheet: SheetView; onSaved: () => void; extraPayload?: () => Record<string, unknown> }) {
  const [materials, setMaterials] = useState<MaterialRow[]>([]);
  const [heads, setHeads] = useState<Head[]>([]);
  const [lines, setLines] = useState<EditLine[]>([]);
  const [dirty, setDirty] = useState(false);
  const [noteOpen, setNoteOpen] = useState<Record<number, boolean>>({});
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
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
  useEffect(() => { setLines(sheet.lines.map(toEdit)); setDirty(false); }, [sheet]);

  const byKind = useMemo(() => {
    const g: Record<string, MaterialRow[]> = {};
    for (const m of materials) if (m.is_active || lines.some((l) => l.material_id === m.id)) (g[m.kind] ||= []).push(m);
    return g;
  }, [materials, lines]);
  const mat = (id: string) => materials.find((m) => m.id === id);

  const change = (i: number, p: Partial<EditLine>) => { setLines((ls) => ls.map((l, j) => (j === i ? { ...l, ...p } : l))); setDirty(true); };
  const add = (t: 'material' | 'fixed') => {
    setLines((ls) => [...ls, { key: key(), line_type: t, material_id: '', qty: '', wastage: '', head_code: '', amount: '', note: '' }]);
    setDirty(true);
  };

  const save = async () => {
    setBusy(true); setError('');
    const payload = {
      ...(extraPayload ? extraPayload() : {}),
      lines: lines.map((l) => (l.line_type === 'material'
        ? { line_type: 'material', material_id: l.material_id, qty: l.qty, wastage_pct: l.wastage, note: l.note }
        : { line_type: 'fixed', head_code: l.head_code, amount: l.amount, note: l.note })),
    };
    const { error: e } = await supabase.rpc('os_cost_sheet_save', { p_sheet: sheet.id, p: payload });
    setBusy(false);
    if (e) return setError(rpcError(e));
    setDirty(false);
    onSaved();
  };

  // Line cost preview from the rate master (the server's figure replaces it on save)
  const preview = (l: EditLine) => {
    if (l.line_type === 'fixed') return Number(l.amount) || 0;
    const m = mat(l.material_id);
    if (!m || m.rate == null) return null;
    const w = l.wastage !== '' ? Number(l.wastage) : m.wastage_used;
    return (Number(l.qty) || 0) * (1 + (w || 0) / 100) * m.rate;
  };

  return (
    <div className="space-y-4">
      {error && <Notice tone="bad">{error}</Notice>}
      {sheet.missing_rates > 0 && <Notice tone="warn">{sheet.missing_rates} material line{sheet.missing_rates === 1 ? ' has' : 's have'} no approved rate, so {sheet.missing_rates === 1 ? 'it counts' : 'they count'} as zero. Set the rate in Rates.</Notice>}
      <Card title="Lines" actions={editable && (
        <div className="flex gap-2">
          <Button size="sm" variant="ghost" onClick={() => add('material')}>+ Material</Button>
          <Button size="sm" variant="ghost" onClick={() => add('fixed')}>+ Fixed amount</Button>
          <Button size="sm" onClick={save} disabled={busy || !dirty}>{dirty ? 'Save & recalculate' : 'Saved'}</Button>
        </div>
      )}>
        {lines.length === 0 && <p className="text-sm text-ms-muted">No lines yet.{editable ? ' Add materials by weight or metres, and fixed amounts such as cushions, coating and labour.' : ''}</p>}
        <div className="space-y-2">
          {lines.map((l, i) => {
            const srv = sheet.lines[i] && !dirty ? sheet.lines[i] : null;
            const m = mat(l.material_id);
            const cost = srv ? srv.cost : preview(l);
            return (
              <div key={l.key} className="grid grid-cols-12 items-center gap-2 rounded-ms border border-ms-line px-2 py-2 text-sm">
                {l.line_type === 'material' ? (
                  <>
                    <div className="col-span-12 sm:col-span-5">
                      {editable ? (
                        <Select value={l.material_id} onChange={(e) => change(i, { material_id: e.target.value })}>
                          <option value="">Pick a material…</option>
                          {Object.entries(byKind).map(([k, ms]) => (
                            <optgroup key={k} label={MATERIAL_KIND[k] || k}>
                              {ms.map((x) => <option key={x.id} value={x.id}>{x.name}{x.rate == null ? ' (no rate)' : ''}</option>)}
                            </optgroup>
                          ))}
                        </Select>
                      ) : <span className="font-semibold">{srv?.name || m?.name}</span>}
                    </div>
                    <div className="col-span-4 sm:col-span-2">
                      {editable ? <Input value={l.qty} inputMode="decimal" placeholder={m?.unit || 'qty'} onChange={(e) => change(i, { qty: e.target.value.replace(/[^\d.]/g, '') })} />
                        : <span>{l.qty} {m?.unit}</span>}
                    </div>
                    <div className="col-span-4 sm:col-span-2 text-xs text-ms-muted">
                      {editable ? <Input value={l.wastage} inputMode="decimal" placeholder={`waste ${m?.wastage_used ?? ''}%`} onChange={(e) => change(i, { wastage: e.target.value.replace(/[^\d.]/g, '') })} />
                        : <>+{srv?.wastage_pct ?? m?.wastage_used ?? 0}% waste</>}
                    </div>
                    <div className="col-span-4 sm:col-span-2 text-right text-xs text-ms-muted">
                      {(srv?.rate ?? m?.rate) != null ? `@ ${rupees(srv?.rate ?? m?.rate)}/${m?.unit || srv?.unit || ''}` : <span className="text-ms-bad">no rate</span>}
                    </div>
                  </>
                ) : (
                  <>
                    <div className="col-span-8 sm:col-span-7">
                      {editable ? (
                        <Select value={l.head_code} onChange={(e) => change(i, { head_code: e.target.value })}>
                          <option value="">Pick a cost head…</option>
                          {heads.map((h) => <option key={h.code} value={h.code}>{h.name}</option>)}
                        </Select>
                      ) : <span className="font-semibold">{srv?.name || heads.find((h) => h.code === l.head_code)?.name}</span>}
                    </div>
                    <div className="col-span-4 sm:col-span-4">
                      {editable ? <Input value={l.amount} inputMode="decimal" placeholder="₹ amount" onChange={(e) => change(i, { amount: e.target.value.replace(/[^\d.]/g, '') })} />
                        : <span className="text-xs text-ms-muted">fixed amount</span>}
                    </div>
                  </>
                )}
                <div className="col-span-10 sm:col-span-10 sm:order-last">
                  {editable ? (l.note || noteOpen[i] ? <Input value={l.note} autoFocus={!l.note} placeholder="Note (optional)" onChange={(e) => change(i, { note: e.target.value })} />
                    : <button type="button" className="text-xs font-semibold text-ms-muted hover:text-ms-accent" onClick={() => setNoteOpen({ ...noteOpen, [i]: true })}>+ note</button>)
                    : l.note ? <span className="text-xs text-ms-muted">{l.note}</span> : null}
                </div>
                <div className="col-span-1 text-right font-semibold tabular-nums">{cost == null ? '—' : rupees(cost)}</div>
                {editable && (
                  <button className="col-span-1 text-right text-xs text-ms-muted hover:text-ms-bad" aria-label="Remove line"
                    onClick={() => { setLines((ls) => ls.filter((_, j) => j !== i)); setDirty(true); }}>✕</button>
                )}
              </div>
            );
          })}
        </div>
        {dirty && <p className="mt-2 text-xs font-semibold text-ms-warn">Unsaved: the totals below update when you save.</p>}
      </Card>
      <Breakdown sheet={sheet} />
    </div>
  );
}

export function Breakdown({ sheet }: { sheet: SheetView }) {
  const floor = sheet.floor_pct;
  const below = (m: number | null | undefined) => m != null && floor != null && m < floor;
  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <Card title="Cost and price">
        <dl className="space-y-1.5 text-sm">
          <R k="Materials" v={rupees(sheet.material_cost)} />
          <R k="Fixed amounts" v={rupees(sheet.fixed_cost)} />
          <R k="Total" v={<b>{rupees(sheet.total_cost)}</b>} />
          <R k="Factory expense" v={rupees(sheet.factory_expense)} />
          <R k="Grand total" v={rupees(sheet.grand_total)} />
          <R k="Transport" v={rupees(sheet.transport)} />
          <R k="Unit cost" v={<b>{rupees(sheet.unit_cost)}</b>} />
          <R k={`Price (× ${Number(sheet.multiplier).toFixed(2)} + transport)`} v={rupees(sheet.price)} />
          <R k={`Suggested MRP (incl. ${sheet.gst_pct}% GST, rounded up)`} v={<b>{rupees(sheet.suggested_mrp)}</b>} />
          {sheet.current_mrp != null && <R k="Product's MRP today" v={rupees(sheet.current_mrp)} />}
          {sheet.approved_unit_cost != null && (
            <R k="Change since approval" v={<span className={Number(sheet.variance) > 0 ? 'text-ms-bad' : Number(sheet.variance) < 0 ? 'text-ms-ok' : ''}>
              {Number(sheet.variance) > 0 ? '+' : ''}{rupees(sheet.variance)} on {rupees(sheet.approved_unit_cost)}</span>} />
          )}
        </dl>
        {sheet.excel_total != null && (
          <div className="mt-3 border-t border-ms-line pt-2 text-xs text-ms-muted">
            Excel: total {rupees(sheet.excel_total)}{Math.abs(Number(sheet.excel_total) - Number(sheet.total_cost)) > 1
              ? <span className="font-semibold text-ms-warn"> (differs by {rupees(Number(sheet.total_cost) - Number(sheet.excel_total))})</span> : ' (matches)'}
            {sheet.excel_price != null && <> · price {rupees(sheet.excel_price)}</>}
            {sheet.zoho_cost && <> · Zoho {sheet.zoho_cost}</>}
            {sheet.suggested_price_ref && <> · suggested {sheet.suggested_price_ref}</>}
          </div>
        )}
      </Card>
      <Card title="Channels and margins">
        <p className="mb-2 text-xs text-ms-muted">Margin = (net price before GST − unit cost) ÷ net price. Floor {pct(floor, 0)}.</p>
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead><tr className="text-left text-[11px] uppercase tracking-wider text-ms-muted">
              <th className="py-1 pr-2">Channel</th><th className="py-1 pr-2 text-right">Net</th><th className="py-1 pr-2 text-right">Margin</th>
              {sheet.current_mrp != null && <th className="py-1 text-right">At today&apos;s MRP</th>}
            </tr></thead>
            <tbody>
              <tr className="border-t border-ms-line">
                <td className="py-1 pr-2">MRP (no discount)</td><td className="py-1 pr-2 text-right">{rupees(Number(sheet.suggested_mrp) / (1 + sheet.gst_pct / 100))}</td>
                <td className={`py-1 pr-2 text-right font-semibold ${below(sheet.margin_at_mrp) ? 'text-ms-bad' : ''}`}>{pct(sheet.margin_at_mrp)}</td>
                {sheet.current_mrp != null && <td className={`py-1 text-right ${below(sheet.margin_at_current_mrp) ? 'text-ms-bad' : ''}`}>{pct(sheet.margin_at_current_mrp)}</td>}
              </tr>
              {sheet.channels.map((c) => (
                <tr key={c.code} className="border-t border-ms-line">
                  <td className="py-1 pr-2">{c.name} <span className="text-xs text-ms-muted">−{c.discount_pct}%{c.extra_loss_pct ? ` −${c.extra_loss_pct}%` : ''}</span></td>
                  <td className="py-1 pr-2 text-right">{rupees(c.net)}</td>
                  <td className={`py-1 pr-2 text-right font-semibold ${below(c.margin_pct) ? 'text-ms-bad' : ''}`}>{pct(c.margin_pct)}</td>
                  {sheet.current_mrp != null && <td className={`py-1 text-right ${below(c.margin_current) ? 'text-ms-bad' : ''}`}>{pct(c.margin_current)}</td>}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {below(sheet.margin_at_mrp) && <div className="mt-2"><Badge tone="bad">Below the margin floor at MRP</Badge></div>}
      </Card>
    </div>
  );
}

function R({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="text-ms-muted">{k}</dt><dd className="tabular-nums">{v}</dd></div>;
}
