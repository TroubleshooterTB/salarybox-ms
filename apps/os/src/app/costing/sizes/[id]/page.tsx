'use client';

// The size rules of one product: for each cost line, how it grows with the size and how much of it grows. Try any
// size to see the cost and the price sales would get, then mark the rules checked. Until checked, sales only see an
// estimate and ask Costing.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rupees } from '@/lib/costing';
import { rpcError, when } from '@/lib/sales';
import { GROWS, SIZE_KEYS, SIZE_SHORT, sizeLine } from '@/lib/sizing';

type Dims = Record<string, number>;
interface CalcLine { id: string; line_type: 'material' | 'fixed'; name: string; unit?: string; grows_with: string; grow_share: number; set: boolean;
  factor: number; qty?: number; new_qty?: number; cost: number; new_cost: number; note: string | null }
interface View {
  sheet: { id: string; name: string; type_label: string | null; product_id: string; product_name: string; product_code: string | null;
    catalogue_mrp: number | null; catalogue_dims: Dims; base_dims: Dims; own_base: boolean; checked_at: string | null; checked_by: string | null; kind: string };
  try: { lines: CalcLine[]; base_dims: Dims; dims: Dims; base_unit_cost: number; unit_cost: number; base_mrp: number; sheet_mrp: number; cost_ratio: number | null };
  try_price: number | null; can_edit: boolean;
  settings: { max_change_pct: number; premium_pct: number; min_price_pct: number; tolerance_pct: number };
}
type Rule = { grows_with: string; grow_share: number };

const clean = (d: Record<string, string>) => Object.fromEntries(SIZE_KEYS.filter((k) => Number(d[k]) > 0).map((k) => [k, Number(d[k])]));
const asText = (d: Dims) => Object.fromEntries(SIZE_KEYS.map((k) => [k, d[k] ? String(d[k]) : '']));

function DimInputs({ value, onChange, disabled, keys }: { value: Record<string, string>; onChange: (v: Record<string, string>) => void; disabled?: boolean; keys: string[] }) {
  return (
    <div className="grid grid-cols-3 gap-2 sm:grid-cols-6">
      {keys.map((k) => (
        <label key={k} className="text-[11px] text-ms-muted">{SIZE_SHORT[k]} (mm)
          <Input value={value[k] || ''} disabled={disabled} inputMode="numeric" onChange={(e) => onChange({ ...value, [k]: e.target.value.replace(/[^\d]/g, '') })} />
        </label>
      ))}
    </div>
  );
}

export default function SizeRulePage() {
  const { id } = useParams<{ id: string }>();
  const [v, setV] = useState<View | null>(null);
  const [rules, setRules] = useState<Record<string, Rule>>({});
  const [base, setBase] = useState<Record<string, string>>({});
  const [tryDims, setTryDims] = useState<Record<string, string>>({});
  const [dirty, setDirty] = useState(false);
  const [msg, setMsg] = useState('');
  const [error, setError] = useState('');

  const load = useCallback(async (opts?: { rules?: Record<string, Rule>; base?: Record<string, string>; tryDims?: Record<string, string> }) => {
    const r = opts?.rules;
    const { data, error: e } = await supabase.rpc('os_size_rule_view', {
      p_sheet: id, p_dims: opts?.tryDims ? clean(opts.tryDims) : null,
      p_rules: r ? Object.entries(r).map(([lid, x]) => ({ id: lid, ...x })) : null, p_base: opts?.base ? clean(opts.base) : null,
    });
    if (e) return setError(rpcError(e));
    const d = data as View;
    setV(d);
    if (!r) setRules(Object.fromEntries(d.try.lines.map((l) => [l.id, { grows_with: l.grows_with, grow_share: Number(l.grow_share) }])));
    if (!opts?.base) setBase(asText(d.try.base_dims));
    if (!opts?.tryDims) setTryDims(asText(d.try.dims));
  }, [id]);
  useEffect(() => { load(); }, [load]);

  // live preview while editing
  useEffect(() => {
    if (!dirty) return;
    const t = setTimeout(() => load({ rules, base, tryDims }), 400);
    return () => clearTimeout(t);
  }, [rules, base, tryDims, dirty, load]);

  if (!v) return error ? <Notice tone="bad">{error}</Notice> : <p className="text-sm text-ms-muted">Loading…</p>;
  const s = v.sheet;
  const keys = SIZE_KEYS.filter((k) => Number(v.try.base_dims[k]) > 0 || Number(base[k]) > 0 || ['l', 'w', 'h'].includes(k));
  const change = Math.max(0, ...SIZE_KEYS.map((k) => (Number(base[k]) > 0 && Number(tryDims[k]) > 0 ? Math.abs(Number(tryDims[k]) - Number(base[k])) / Number(base[k]) * 100 : 0)));
  const prem = change > v.settings.tolerance_pct ? v.settings.premium_pct : 0;
  let salesPrice = v.try_price != null ? Math.ceil((v.try_price * (1 + prem / 100)) / 100) * 100 : null;
  if (salesPrice != null && s.catalogue_mrp && salesPrice < s.catalogue_mrp * v.settings.min_price_pct / 100) salesPrice = Math.ceil(s.catalogue_mrp * v.settings.min_price_pct / 10000) * 100;

  const save = async (checked?: boolean) => {
    setMsg(''); setError('');
    const p: Record<string, unknown> = { lines: Object.entries(rules).map(([lid, x]) => ({ id: lid, ...x })), base_dims: clean(base) };
    if (checked !== undefined) p.checked = checked;
    const { error: e } = await supabase.rpc('os_size_rules_save', { p_sheet: id, p });
    if (e) return setError(rpcError(e));
    setDirty(false);
    setMsg(checked ? 'Checked. Sales now get the price of a new size of this product on the quote.' : checked === false ? 'Marked not checked: sales see an estimate and ask Costing.' : 'Saved.');
    load({ tryDims });
  };
  const edit = (lid: string, x: Partial<Rule>) => { setRules((r) => ({ ...r, [lid]: { ...r[lid], ...x } })); setDirty(true); };

  return (
    <>
      <PageHeader title={s.product_name} subtitle={`Size rules · ${[s.product_code, s.type_label].filter(Boolean).join(' · ')} · catalogue MRP ${rupees(s.catalogue_mrp)}`}
        actions={<Link href="/costing/sizes" className="text-sm text-ms-accent hover:underline">All products</Link>} />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {msg && <div className="mb-4"><Notice tone="ok">{msg}</Notice></div>}
      <div className="mb-4">
        {s.checked_at ? <Notice tone="ok">Checked by {s.checked_by || '—'} {when(s.checked_at)}. Sales get new-size prices up to {v.settings.max_change_pct}% from the catalogue size.</Notice>
          : <Notice tone="warn">Not checked yet. The rules below are the starting rules: check each line, try a few sizes, then mark them checked.</Notice>}
      </div>

      <div className="grid items-start gap-5 xl:grid-cols-[1.7fr_1fr]">
        <Card title="How each cost grows with the size" subtitle="“Share that grows”: the part of the line that changes with the size; the rest stays the same (joints, end pieces, setting up).">
          <Table head={['Cost line', 'Grows with', 'Share that grows', 'Now', 'At the size you try']}>
            {v.try.lines.map((l) => {
              const r = rules[l.id] || { grows_with: l.grows_with, grow_share: l.grow_share };
              return (
                <tr key={l.id}>
                  <td><div className="font-semibold">{l.name}</div>
                    <div className="text-xs text-ms-muted">{l.line_type === 'material' ? `${l.qty} ${l.unit || ''} → ${l.new_qty} ${l.unit || ''}` : 'Fixed amount'}{!l.set && ' · starting rule'}</div></td>
                  <td><Select value={r.grows_with} disabled={!v.can_edit} onChange={(e) => edit(l.id, { grows_with: e.target.value, grow_share: e.target.value === 'none' ? 0 : r.grow_share || 100 })}>
                    {GROWS.map((g) => <option key={g.code} value={g.code}>{g.label}</option>)}</Select>
                    <div className="mt-0.5 text-[10px] text-ms-muted">{GROWS.find((g) => g.code === r.grows_with)?.hint}</div></td>
                  <td><Input type="number" className="w-20" value={r.grow_share} disabled={!v.can_edit || r.grows_with === 'none'}
                    onChange={(e) => edit(l.id, { grow_share: Math.max(0, Math.min(100, Number(e.target.value))) })} /></td>
                  <td className="whitespace-nowrap">{rupees(l.cost)}</td>
                  <td className="whitespace-nowrap">{rupees(l.new_cost)} <span className="text-xs text-ms-muted">×{Number(l.factor).toFixed(2)}</span></td>
                </tr>
              );
            })}
          </Table>
          {v.can_edit && (
            <div className="mt-3 flex flex-wrap gap-2">
              <Button onClick={() => save(true)}>Save and mark checked</Button>
              <Button variant="ghost" onClick={() => save()} disabled={!dirty}>Save</Button>
              {s.checked_at && <Button variant="ghost" onClick={() => save(false)}>Mark not checked</Button>}
            </div>
          )}
        </Card>

        <div className="grid gap-5">
          <Card title="Size this cost sheet is for" subtitle={s.own_base ? 'Set here' : 'From the catalogue size of the product'}>
            <DimInputs value={base} keys={keys} disabled={!v.can_edit} onChange={(x) => { setBase(x); setDirty(true); }} />
            <p className="mt-2 text-xs text-ms-muted">Catalogue size: {sizeLine(s.catalogue_dims) || 'none'}. Change it only if this cost sheet was made for another size.</p>
          </Card>
          <Card title="Try a size">
            <DimInputs value={tryDims} keys={keys} onChange={(x) => { setTryDims(x); setDirty(true); }} />
            <dl className="mt-3 grid grid-cols-2 gap-y-1 text-sm">
              <dt className="text-ms-muted">Unit cost now</dt><dd className="text-right">{rupees(v.try.base_unit_cost)}</dd>
              <dt className="text-ms-muted">Unit cost at this size</dt><dd className="text-right font-semibold">{rupees(v.try.unit_cost)}</dd>
              <dt className="text-ms-muted">Cost goes up by</dt><dd className="text-right">{v.try.cost_ratio != null ? `${((v.try.cost_ratio - 1) * 100).toFixed(1)}%` : '—'}</dd>
              <dt className="text-ms-muted">Biggest size change</dt><dd className="text-right">{change.toFixed(1)}%</dd>
              <dt className="text-ms-muted">Price sales get</dt><dd className="text-right text-base font-bold">{change > v.settings.max_change_pct ? 'Goes to Costing' : rupees(salesPrice)}</dd>
            </dl>
            <p className="mt-2 text-xs text-ms-muted">Price = catalogue MRP × cost increase{prem ? ` + ${prem}% for a custom size` : ''}, rounded up to ₹100,
              never below {v.settings.min_price_pct}% of the catalogue MRP. Sizes more than {v.settings.max_change_pct}% away go to Costing. These numbers are in Costing settings.</p>
            {s.catalogue_mrp && salesPrice ? <Badge tone={salesPrice >= s.catalogue_mrp ? 'neutral' : 'warn'}>{salesPrice >= s.catalogue_mrp ? '+' : ''}{Math.round((salesPrice / s.catalogue_mrp - 1) * 100)}% vs catalogue</Badge> : null}
          </Card>
        </div>
      </div>
    </>
  );
}
