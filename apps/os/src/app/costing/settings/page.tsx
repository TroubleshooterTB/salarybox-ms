'use client';

// Costing settings: multipliers and margin floors per brand and category, the price formula, channel discounts,
// default wastage, turnaround targets and the approval threshold. Only the GM or MD change them; changing the
// formula recalculates every sheet.

import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { MATERIAL_KIND } from '@/lib/costing';
import { rpcError } from '@/lib/sales';

interface Mult { id: string; brand_id: string | null; category_id: string | null; price_group: string | null; multiplier: number; note: string | null; brand: { code: string } | null; category: { name: string } | null }
interface Floor { id: string; brand_id: string; category_id: string | null; min_margin_pct: number; note: string | null; brand: { code: string } | null; category: { name: string } | null }
interface Setting { key: string; value: unknown; description: string | null }
interface Ch { code: string; name: string; discount_pct: number; extra_loss_pct?: number | null }

const NUMBERS: [string, string, string][] = [
  ['costing.factory_expense_pct', 'Factory expense %', 'on the total'], ['costing.transport_pct', 'Transport %', 'on the total'],
  ['costing.gst_pct', 'GST %', 'added to the price for the MRP'], ['costing.mrp_round', 'Round MRP up to ₹', 'e.g. 100'],
  ['costing.default_multiplier', 'Default multiplier', 'when no brand / category multiplier applies'],
  ['costing.default_floor_pct', 'Default margin floor %', 'when no brand floor applies'],
  ['costing.sla_hours', 'Costing target (hours)', 'normal requests'], ['costing.sla_urgent_hours', 'Urgent target (hours)', ''],
  ['costing.escalate_after_hours', 'Escalate to MD after (hours late)', ''],
  ['costing.approval_value', 'GM / MD approval from ₹', 'request total'], ['costing.price_change_days', 'MRP change notice (days)', ''],
  ['costing.size_max_change_pct', 'New sizes priced automatically up to (%)', 'away from the catalogue size; further ones go to Costing'],
  ['costing.size_premium_pct', 'Extra for a custom size (%)', 'on sizes beyond the size tolerance'],
  ['costing.size_min_price_pct', 'Smaller size never below (% of MRP)', ''],
  ['costing.size_reuse_days', 'Same size reuses its price for (days)', ''],
];

export default function CostingSettings() {
  const [mults, setMults] = useState<Mult[]>([]);
  const [floors, setFloors] = useState<Floor[]>([]);
  const [settings, setSettings] = useState<Record<string, Setting>>({});
  const [brands, setBrands] = useState<{ id: string; code: string; name: string }[]>([]);
  const [cats, setCats] = useState<{ id: string; name: string; full_name: string | null }[]>([]);
  const [top, setTop] = useState(false);
  const [canPf, setCanPf] = useState(false);
  const [pf, setPf] = useState('');
  const [vals, setVals] = useState<Record<string, string>>({});
  const [channels, setChannels] = useState<Ch[]>([]);
  const [wastage, setWastage] = useState<Record<string, string>>({});
  const [newMult, setNewMult] = useState({ brand: '', category: '', group: '', multiplier: '' });
  const [newFloor, setNewFloor] = useState({ brand: '', category: '', pct: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');

  const load = useCallback(async () => {
    const [m, f, s, b, c, t, cp] = await Promise.all([
      supabase.from('cost_multipliers').select('*, brand:brands(code), category:product_categories(name)').order('multiplier'),
      supabase.from('margin_floors').select('*, brand:brands(code), category:product_categories(name)'),
      supabase.from('os_settings').select('key, value, description').like('key', 'costing.%'),
      supabase.from('brands').select('id, code, name').order('code'),
      supabase.from('product_categories').select('id, name, full_name').order('name'),
      supabase.rpc('os_is_top_exec'),
      supabase.rpc('os_can_set_multiplier', { p_group: 'pepperfry' }),
    ]);
    setMults((m.data as Mult[]) || []);
    const pfRow = ((m.data as Mult[]) || []).find((x) => x.price_group === 'pepperfry' && !x.brand_id && !x.category_id);
    setPf(pfRow ? String(pfRow.multiplier) : '');
    setCanPf(cp.data === true);
    setFloors((f.data as Floor[]) || []);
    const map = Object.fromEntries(((s.data as Setting[]) || []).map((x) => [x.key, x]));
    setSettings(map);
    setVals(Object.fromEntries(NUMBERS.map(([k]) => [k, map[k] != null ? String(map[k].value) : ''])));
    setChannels(((map['costing.channels']?.value as Ch[]) || []).map((x) => ({ ...x })));
    setWastage(Object.fromEntries(Object.entries((map['costing.wastage_default']?.value as Record<string, number>) || {}).map(([k, v]) => [k, String(v)])));
    setBrands((b.data as { id: string; code: string; name: string }[]) || []);
    setCats((c.data as { id: string; name: string; full_name: string | null }[]) || []);
    setTop(t.data === true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return false; }
    setInfo(ok);
    await load();
    return true;
  };
  const saveNumbers = async () => {
    for (const [k] of NUMBERS) {
      if (String(settings[k]?.value) === vals[k] || vals[k] === '') continue;
      if (!(await run('os_costing_setting_set', { p_key: k, p_value: Number(vals[k]) }, 'Settings saved. Sheets were recalculated where the formula changed.'))) return;
    }
  };
  const label = (b: { code: string } | null, c: { name: string } | null, g?: string | null) =>
    [b?.code || 'Any brand', c?.name || (g ? null : 'all categories'), g === 'alu_framing' ? 'Alu framing' : g === 'pepperfry' ? 'Pepperfry' : g?.startsWith('excel_x') ? `Cost sheet rows at ×${g.slice(7).replace('_', '.')}` : g].filter(Boolean).join(' · ');

  return (
    <>
      <PageHeader title="Costing settings" subtitle={top ? 'You can change these. Formula changes recalculate every sheet.' : 'Only the GM or MD can change these.'} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}

      <div className="grid gap-5 lg:grid-cols-2">
        {(top || canPf) && (
          <Card title="Pepperfry multiplier">
            <p className="mb-2 text-xs text-ms-muted">Pepperfry price = grand total × this number + transport. Every Pepperfry cost sheet is recalculated when you save. The Cost Accountant can set this one.</p>
            <div className="flex items-end gap-2">
              <Field label="Multiplier"><Input value={pf} placeholder="× 2.5" inputMode="decimal" onChange={(e) => setPf(e.target.value.replace(/[^\d.]/g, ''))} /></Field>
              <Button disabled={busy || !(Number(pf) >= 1)} onClick={() => {
                const row = mults.find((x) => x.price_group === 'pepperfry' && !x.brand_id && !x.category_id);
                run('os_cost_multiplier_save', { p_id: row?.id || null, p_brand: null, p_category: null, p_group: 'pepperfry', p_multiplier: Number(pf), p_note: 'Pepperfry range' }, 'Pepperfry multiplier saved; Pepperfry sheets recalculated.');
              }}>Save</Button>
            </div>
          </Card>
        )}
        <Card title="Price multipliers">
          <p className="mb-2 text-xs text-ms-muted">Price = grand total × multiplier + transport. The most specific row wins: group, then brand + category, then brand.</p>
          <Table head={['Applies to', 'Multiplier', '']}>
            {mults.map((m) => (
              <tr key={m.id}><td>{label(m.brand, m.category, m.price_group)}</td><td className="font-semibold">× {Number(m.multiplier).toFixed(2)}</td>
                <td className="text-right">{top && <Button size="sm" variant="ghost" disabled={busy} onClick={() => run('os_cost_multiplier_delete', { p_id: m.id }, 'Removed.')}>Remove</Button>}</td></tr>
            ))}
          </Table>
          {top && (
            <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-5">
              <Select value={newMult.brand} onChange={(e) => setNewMult({ ...newMult, brand: e.target.value })}><option value="">Any brand</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.code}</option>)}</Select>
              <Select value={newMult.category} onChange={(e) => setNewMult({ ...newMult, category: e.target.value })} className="sm:col-span-2"><option value="">All categories</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.full_name || c.name}</option>)}</Select>
              <Input value={newMult.multiplier} placeholder="× 3.8" inputMode="decimal" onChange={(e) => setNewMult({ ...newMult, multiplier: e.target.value.replace(/[^\d.]/g, '') })} />
              <Button disabled={busy || !Number(newMult.multiplier)} onClick={async () => {
                if (await run('os_cost_multiplier_save', { p_id: null, p_brand: newMult.brand || null, p_category: newMult.category || null, p_group: newMult.group || null, p_multiplier: Number(newMult.multiplier), p_note: null }, 'Multiplier saved; sheets recalculated.'))
                  setNewMult({ brand: '', category: '', group: '', multiplier: '' });
              }}>Add</Button>
            </div>
          )}
        </Card>

        <Card title="Margin floors">
          <p className="mb-2 text-xs text-ms-muted">A quote or costing request priced below its floor needs the GM or MD, even when the discount is within the ladder. Sales sees only “needs approval (pricing)”.</p>
          <Table head={['Applies to', 'Minimum margin', '']}>
            {floors.map((f) => (
              <tr key={f.id}><td>{label(f.brand, f.category)}</td><td className="font-semibold">{Number(f.min_margin_pct)}%</td>
                <td className="text-right">{top && <Button size="sm" variant="ghost" disabled={busy} onClick={() => run('os_margin_floor_delete', { p_id: f.id }, 'Removed.')}>Remove</Button>}</td></tr>
            ))}
          </Table>
          {top && (
            <div className="mt-3 grid grid-cols-2 gap-2 sm:grid-cols-5">
              <Select value={newFloor.brand} onChange={(e) => setNewFloor({ ...newFloor, brand: e.target.value })}><option value="">Brand…</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.code}</option>)}</Select>
              <Select value={newFloor.category} onChange={(e) => setNewFloor({ ...newFloor, category: e.target.value })} className="sm:col-span-2"><option value="">All categories</option>{cats.map((c) => <option key={c.id} value={c.id}>{c.full_name || c.name}</option>)}</Select>
              <Input value={newFloor.pct} placeholder="30 %" inputMode="decimal" onChange={(e) => setNewFloor({ ...newFloor, pct: e.target.value.replace(/[^\d.]/g, '') })} />
              <Button disabled={busy || !newFloor.brand || newFloor.pct === ''} onClick={async () => {
                const existing = floors.find((f) => f.brand_id === newFloor.brand && (f.category_id || '') === newFloor.category);
                if (await run('os_margin_floor_save', { p_id: existing?.id || null, p_brand: newFloor.brand, p_category: newFloor.category || null, p_pct: Number(newFloor.pct), p_note: null }, 'Floor saved.'))
                  setNewFloor({ brand: '', category: '', pct: '' });
              }}>Save</Button>
            </div>
          )}
        </Card>

        <Card title="Formula, targets and approval">
          <div className="grid gap-3 sm:grid-cols-2">
            {NUMBERS.map(([k, l, hint]) => (
              <Field key={k} label={l} hint={hint || undefined}>
                <Input value={vals[k] ?? ''} disabled={!top} inputMode="decimal" onChange={(e) => setVals({ ...vals, [k]: e.target.value.replace(/[^\d.]/g, '') })} />
              </Field>
            ))}
          </div>
          {top && <Button className="mt-3" disabled={busy} onClick={saveNumbers}>Save</Button>}
        </Card>

        <div className="space-y-5">
          <Card title="Channel discounts">
            <p className="mb-2 text-xs text-ms-muted">Taken off the price before GST to show each channel&apos;s net price and margin.</p>
            <div className="space-y-2">
              {channels.map((c, i) => (
                <div key={c.code} className="grid grid-cols-3 items-center gap-2 text-sm">
                  <span>{c.name}</span>
                  <Input value={String(c.discount_pct)} disabled={!top} inputMode="decimal" onChange={(e) => setChannels(channels.map((x, j) => (j === i ? { ...x, discount_pct: Number(e.target.value.replace(/[^\d.]/g, '')) } : x)))} />
                  <Input value={c.extra_loss_pct != null ? String(c.extra_loss_pct) : ''} placeholder="extra loss %" disabled={!top} inputMode="decimal"
                    onChange={(e) => setChannels(channels.map((x, j) => (j === i ? { ...x, extra_loss_pct: e.target.value === '' ? null : Number(e.target.value.replace(/[^\d.]/g, '')) } : x)))} />
                </div>
              ))}
            </div>
            {top && <Button className="mt-3" size="sm" disabled={busy} onClick={() => run('os_costing_setting_set', { p_key: 'costing.channels', p_value: channels }, 'Channels saved.')}>Save channels</Button>}
          </Card>
          <Card title="Default wastage by material kind">
            <div className="grid grid-cols-2 gap-2 sm:grid-cols-3">
              {Object.entries(wastage).map(([k, v]) => (
                <Field key={k} label={`${MATERIAL_KIND[k] || k} %`}>
                  <Input value={v} disabled={!top} inputMode="decimal" onChange={(e) => setWastage({ ...wastage, [k]: e.target.value.replace(/[^\d.]/g, '') })} />
                </Field>
              ))}
            </div>
            {top && <Button className="mt-3" size="sm" disabled={busy} onClick={() => run('os_costing_setting_set', { p_key: 'costing.wastage_default', p_value: Object.fromEntries(Object.entries(wastage).map(([k, v]) => [k, Number(v) || 0])) }, 'Wastage saved; sheets recalculated.')}>Save wastage</Button>}
          </Card>
        </div>
      </div>
    </>
  );
}
