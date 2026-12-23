'use client';

// Cost a new product: laid out like the Excel cost sheet. Weights go in fixed rows (aluminium, MS, SS, wicker, rope,
// fabric) with the approved rate filled in; fixed amounts go in one box per cost head. Totals, price, MRP and channel
// margins update as you type, using the same formula as the server (os_cost_sheet_calc). Saving makes a draft cost
// sheet, which the server works out again from today's approved rates.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { type MaterialRow, type SheetListRow, type SheetView, pct, rupees } from '@/lib/costing';
import { rpcError } from '@/lib/sales';

interface Head { code: string; name: string; sort: number }
interface Mult { brand_id: string | null; category_id: string | null; price_group: string | null; multiplier: number }
interface Floor { brand_id: string | null; category_id: string | null; min_margin_pct: number }
interface ChannelSet { code: string; name: string; discount_pct: number; extra_loss_pct?: number }
interface Settings { fx: number; tr: number; gst: number; round: number; mult: number; floor: number; channels: ChannelSet[] }
interface Row { material_id: string; qty: string; wastage: string }

const FAMILIES: { key: string; label: string; prefix: string; unit: string }[] = [
  { key: 'al', label: 'Aluminium', prefix: 'XL-AL-', unit: 'kg' },
  { key: 'ms', label: 'Mild steel (MS)', prefix: 'XL-MS-', unit: 'kg' },
  { key: 'ss', label: 'Stainless steel (SS)', prefix: 'XL-SS-', unit: 'kg' },
  { key: 'wkr', label: 'Wicker', prefix: 'XL-WKR-', unit: 'kg' },
  { key: 'rope', label: 'Rope', prefix: 'XL-ROPE-', unit: 'kg' },
  { key: 'fab', label: 'Fabric', prefix: 'XL-FAB-', unit: 'm' },
];
const DEFAULTS: Settings = { fx: 8, tr: 1.5, gst: 18, round: 100, mult: 3.8, floor: 30, channels: [] };
const num = (s: string) => { const n = Number(s); return Number.isFinite(n) && n > 0 ? n : 0; };
const r2 = (n: number) => Math.round(n * 100) / 100;
const clean = (s: string) => s.replace(/[^\d.]/g, '');
const emptyRows = () => Object.fromEntries(FAMILIES.map((f) => [f.key, { material_id: '', qty: '', wastage: '' }])) as Record<string, Row>;
const blankDetails = { name: '', type_label: '', size_label: '', brand_id: '', category_id: '', price_group: '', notes: '' };

export default function CostCalculator() {
  const access = useWorkspaceAccess();
  const router = useRouter();
  const [materials, setMaterials] = useState<MaterialRow[]>([]);
  const [heads, setHeads] = useState<Head[]>([]);
  const [mults, setMults] = useState<Mult[]>([]);
  const [floors, setFloors] = useState<Floor[]>([]);
  const [brands, setBrands] = useState<{ id: string; code: string; name: string }[]>([]);
  const [cats, setCats] = useState<{ id: string; name: string; full_name: string | null }[]>([]);
  const [cfg, setCfg] = useState<Settings>(DEFAULTS);
  const [details, setDetails] = useState(blankDetails);
  const [rows, setRows] = useState<Record<string, Row>>(emptyRows);
  const [extras, setExtras] = useState<Row[]>([]);
  const [fixed, setFixed] = useState<Record<string, string>>({});
  const [from, setFrom] = useState<string>('');
  const [q, setQ] = useState('');
  const [found, setFound] = useState<SheetListRow[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    (async () => {
      const [m, h, mu, fl, st, b, c] = await Promise.all([
        supabase.from('cost_material_list').select('*').eq('is_active', true).order('name'),
        supabase.from('cost_heads').select('code, name, sort').eq('is_active', true).order('sort'),
        supabase.from('cost_multipliers').select('brand_id, category_id, price_group, multiplier'),
        supabase.from('margin_floors').select('brand_id, category_id, min_margin_pct'),
        supabase.from('os_settings').select('key, value').like('key', 'costing.%'),
        supabase.from('brands').select('id, code, name').order('code'),
        supabase.from('product_categories').select('id, name, full_name').order('name'),
      ]);
      if (m.error) setError(rpcError(m.error));
      const mats = (m.data as MaterialRow[]) || [];
      setMaterials(mats);
      setHeads((h.data as Head[]) || []);
      setMults(((mu.data as Mult[]) || []).map((x) => ({ ...x, multiplier: Number(x.multiplier) })));
      setFloors(((fl.data as Floor[]) || []).map((x) => ({ ...x, min_margin_pct: Number(x.min_margin_pct) })));
      const b0 = (b.data as { id: string; code: string; name: string }[]) || [];
      setBrands(b0);
      setCats((c.data as { id: string; name: string; full_name: string | null }[]) || []);
      const s = Object.fromEntries(((st.data as { key: string; value: unknown }[]) || []).map((x) => [x.key, x.value]));
      const n = (k: string, d: number) => (s[k] != null && Number.isFinite(Number(s[k])) ? Number(s[k]) : d);
      setCfg({
        fx: n('costing.factory_expense_pct', 8), tr: n('costing.transport_pct', 1.5), gst: n('costing.gst_pct', 18),
        round: Math.max(n('costing.mrp_round', 100), 1), mult: n('costing.default_multiplier', 3.8), floor: n('costing.default_floor_pct', 30),
        channels: Array.isArray(s['costing.channels']) ? (s['costing.channels'] as ChannelSet[]) : [],
      });
      setDetails((d) => ({ ...d, brand_id: d.brand_id || b0.find((x) => x.code === 'MS')?.id || '' }));
      // each row starts on the rate used most in today's sheets
      setRows((r) => {
        const next = { ...r };
        for (const f of FAMILIES) {
          if (next[f.key].material_id) continue;
          const pick = mats.filter((x) => x.code.startsWith(f.prefix) && x.rate != null).sort((a, z) => z.sheet_count - a.sheet_count)[0];
          if (pick) next[f.key] = { ...next[f.key], material_id: pick.id };
        }
        return next;
      });
    })();
  }, []);

  // search approved and draft sheets to start from
  useEffect(() => {
    const s = q.trim().replace(/[%,()]/g, ' ');
    if (s.length < 2) { setFound([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('cost_sheet_list').select('*').neq('status', 'superseded')
        .or(`name.ilike.%${s}%,type_label.ilike.%${s}%,product_name.ilike.%${s}%,product_code.ilike.%${s}%`)
        .order('status').order('name').limit(12);
      setFound((data as SheetListRow[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q]);

  const mat = (id: string) => materials.find((x) => x.id === id);
  const fam = (prefix: string) => materials.filter((x) => x.code.startsWith(prefix));
  const others = useMemo(() => materials.filter((x) => !FAMILIES.some((f) => x.code.startsWith(f.prefix))), [materials]);

  // same rules as os_cost_multiplier and os_margin_floor
  const multiplier = useMemo(() => {
    const b = details.brand_id || null; const c = details.category_id || null; const g = details.price_group || null;
    if (g) {
      const hit = mults.filter((x) => x.price_group === g && (x.brand_id === b || x.brand_id == null)).sort((a) => (a.brand_id == null ? 1 : -1))[0];
      if (hit) return hit.multiplier;
    }
    return mults.find((x) => x.brand_id === b && c && x.category_id === c && !x.price_group)?.multiplier
      ?? mults.find((x) => x.brand_id === b && !x.category_id && !x.price_group)?.multiplier ?? cfg.mult;
  }, [mults, details.brand_id, details.category_id, details.price_group, cfg.mult]);
  const floor = useMemo(() => {
    const b = details.brand_id || null; const c = details.category_id || null;
    return floors.find((x) => x.brand_id === b && c && x.category_id === c)?.min_margin_pct
      ?? floors.find((x) => x.brand_id === b && !x.category_id)?.min_margin_pct ?? cfg.floor;
  }, [floors, details.brand_id, details.category_id, cfg.floor]);
  const groups = useMemo(() => [...new Set(mults.map((x) => x.price_group).filter(Boolean) as string[])].sort(), [mults]);

  const lineCost = (r: Row) => {
    const m = mat(r.material_id);
    if (!m || !num(r.qty)) return { cost: 0, missing: false, w: m?.wastage_used ?? 0 };
    const w = r.wastage !== '' ? Number(r.wastage) : Number(m.wastage_used) || 0;
    return { cost: r2(num(r.qty) * (1 + w / 100) * Number(m.rate || 0)), missing: m.rate == null, w };
  };

  const calc = useMemo(() => {
    const all = [...FAMILIES.map((f) => rows[f.key]), ...extras];
    let mat_ = 0; let missing = 0;
    for (const r of all) { const c = lineCost(r); mat_ += c.cost; if (c.missing && num(r.qty)) missing += 1; }
    const fix = Object.values(fixed).reduce((s, v) => s + num(v), 0);
    const total = mat_ + fix;
    const fx = r2(total * cfg.fx / 100);
    const tr = r2(total * cfg.tr / 100);
    const grand = total + fx;
    const unit = grand + tr;
    const price = r2(grand * multiplier + tr);
    const mrp = Math.ceil(price * (1 + cfg.gst / 100) / cfg.round) * cfg.round;
    const basis = mrp / (1 + cfg.gst / 100);
    const margin = mrp > 0 ? r2((basis - unit) / basis * 100) : null;
    const channels = cfg.channels.map((ch) => {
      const net = r2(basis * (1 - (Number(ch.discount_pct) || 0) / 100) * (1 - (Number(ch.extra_loss_pct) || 0) / 100));
      return { ...ch, net, margin: net > 0 ? r2((net - unit) / net * 100) : null };
    });
    return { mat: mat_, fix, total, fx, tr, grand, unit, price, mrp, margin, channels, missing };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [rows, extras, fixed, materials, cfg, multiplier]);

  const setRow = (k: string, p: Partial<Row>) => setRows((r) => ({ ...r, [k]: { ...r[k], ...p } }));
  const setDet = (k: keyof typeof blankDetails, v: string) => setDetails((d) => ({ ...d, [k]: v }));

  const startFrom = async (s: SheetListRow) => {
    setBusy(true); setError('');
    const { data, error: e } = await supabase.rpc('os_cost_sheet_view', { p_sheet: s.id });
    setBusy(false);
    if (e) return setError(rpcError(e));
    const v = data as SheetView;
    const nextRows = emptyRows(); const nextExtras: Row[] = []; const nextFixed: Record<string, string> = {};
    for (const l of v.lines) {
      if (l.line_type === 'material' && l.material_id) {
        const r: Row = { material_id: l.material_id, qty: l.qty != null ? String(Number(l.qty)) : '', wastage: l.wastage_override != null ? String(Number(l.wastage_override)) : '' };
        const f = FAMILIES.find((x) => (l.code || '').startsWith(x.prefix));
        if (f && !nextRows[f.key].qty) nextRows[f.key] = r; else nextExtras.push(r);
      } else if (l.line_type === 'fixed' && l.head_code) {
        nextFixed[l.head_code] = String(r2(num(nextFixed[l.head_code] || '') + Number(l.cost || 0)));
      }
    }
    // keep the default rate in rows the old sheet did not use
    for (const f of FAMILIES) if (!nextRows[f.key].material_id) nextRows[f.key].material_id = rows[f.key].material_id;
    setRows(nextRows); setExtras(nextExtras); setFixed(nextFixed);
    setDetails({
      name: `${v.name} (new)`, type_label: v.type_label || '', size_label: v.size_label || '', brand_id: v.brand_id || details.brand_id,
      category_id: v.category_id || '', price_group: v.price_group || '', notes: `Started from ${v.name}${v.type_label ? ' · ' + v.type_label : ''}${v.size_label ? ' · ' + v.size_label : ''}`,
    });
    setFrom(`${v.name}${v.type_label ? ' · ' + v.type_label : ''}${v.size_label ? ' · ' + v.size_label : ''}`);
    setQ(''); setFound([]);
  };

  const clearAll = () => {
    setRows((r) => Object.fromEntries(FAMILIES.map((f) => [f.key, { material_id: r[f.key].material_id, qty: '', wastage: '' }])));
    setExtras([]); setFixed({}); setFrom('');
    setDetails((d) => ({ ...blankDetails, brand_id: d.brand_id }));
  };

  const save = async () => {
    if (!details.name.trim()) return setError('Give the product a name before saving.');
    setBusy(true); setError('');
    const lines = [
      ...[...FAMILIES.map((f) => rows[f.key]), ...extras].filter((r) => r.material_id && num(r.qty))
        .map((r) => ({ line_type: 'material', material_id: r.material_id, qty: r.qty, wastage_pct: r.wastage, note: '' })),
      ...heads.filter((h) => num(fixed[h.code] || '')).map((h) => ({ line_type: 'fixed', head_code: h.code, amount: fixed[h.code], note: '' })),
    ];
    const { data, error: e } = await supabase.rpc('os_cost_sheet_save', { p_sheet: null, p: { ...details, lines } });
    setBusy(false);
    if (e) return setError(rpcError(e));
    router.push(`/costing/sheets/${data}`);
  };

  const canEdit = access.can('costing', 'edit');
  const below = calc.margin != null && calc.total > 0 && calc.margin < floor;
  const R = ({ k, v, strong }: { k: string; v: React.ReactNode; strong?: boolean }) => (
    <div className={`flex justify-between gap-3 py-1 ${strong ? 'font-semibold' : ''}`}><span className="text-ms-muted">{k}</span><span className="tabular-nums">{v}</span></div>
  );

  return (
    <>
      <PageHeader title="Cost a new product"
        subtitle="Fill in weights and fixed amounts like the Excel sheet. The cost, price and margins update as you type."
        actions={<div className="flex gap-2">
          <Button variant="ghost" onClick={clearAll} disabled={busy}>Clear</Button>
          {canEdit && <Button variant="accent" onClick={save} disabled={busy || calc.total <= 0}>Save as draft sheet</Button>}
        </div>} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}

      <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_340px]">
        <div className="space-y-4">
          <Card title="Start from a similar product (optional)">
            <Input value={q} placeholder="Search cost sheets, e.g. Reva 2 seater" onChange={(e) => setQ(e.target.value)} />
            {found.length > 0 && (
              <ul className="mt-1 max-h-64 overflow-y-auto rounded-ms border border-ms-line text-sm">
                {found.map((s) => (
                  <li key={s.id}><button className="flex w-full items-center justify-between gap-2 px-2 py-1.5 text-left hover:bg-ms-surface-2" disabled={busy} onClick={() => startFrom(s)}>
                    <span className="truncate">{s.name}{s.type_label ? ` · ${s.type_label}` : ''}{s.size_label ? ` · ${s.size_label}` : ''}
                      {s.status !== 'approved' && <span className="ml-1 text-xs text-ms-muted">(draft)</span>}</span>
                    <span className="shrink-0 text-xs text-ms-muted">MRP {rupees(s.current_mrp ?? s.approved_mrp ?? s.suggested_mrp)}</span>
                  </button></li>
                ))}
              </ul>
            )}
            {from && <p className="mt-2 text-xs text-ms-muted">Numbers copied from <b>{from}</b>. Change what is different.</p>}
          </Card>

          <Card title="Product">
            <div className="grid gap-2.5 text-sm sm:grid-cols-2">
              <Field label="Name"><Input value={details.name} placeholder="e.g. Reva lounger" onChange={(e) => setDet('name', e.target.value)} /></Field>
              <Field label="Type"><Input value={details.type_label} placeholder="e.g. 2 seater" onChange={(e) => setDet('type_label', e.target.value)} /></Field>
              <Field label="Size"><Input value={details.size_label} placeholder="e.g. 1800 × 850 × 750" onChange={(e) => setDet('size_label', e.target.value)} /></Field>
              <Field label="Brand">
                <Select value={details.brand_id} onChange={(e) => setDet('brand_id', e.target.value)}>
                  {brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
                </Select>
              </Field>
              <Field label="Category">
                <Select value={details.category_id} onChange={(e) => setDet('category_id', e.target.value)}>
                  <option value="">Not set</option>
                  {cats.map((c) => <option key={c.id} value={c.id}>{c.full_name || c.name}</option>)}
                </Select>
              </Field>
              <Field label="Multiplier" hint={`×${multiplier} for this product`}>
                <Select value={details.price_group} onChange={(e) => setDet('price_group', e.target.value)}>
                  <option value="">Brand / category multiplier</option>
                  {groups.map((g) => <option key={g} value={g}>{g.replace(/_/g, ' ')} (×{mults.find((x) => x.price_group === g)?.multiplier})</option>)}
                </Select>
              </Field>
            </div>
          </Card>

          <Card title="Materials by weight">
            <div className="hidden grid-cols-12 gap-2 px-1 pb-1 text-xs font-semibold text-ms-muted sm:grid">
              <div className="col-span-3">Material</div><div className="col-span-4">Rate</div><div className="col-span-2">Weight</div>
              <div className="col-span-1">Waste %</div><div className="col-span-2 text-right">Cost</div>
            </div>
            <div className="space-y-2">
              {FAMILIES.map((f) => {
                const r = rows[f.key]; const c = lineCost(r); const m = mat(r.material_id);
                return (
                  <div key={f.key} className="grid grid-cols-12 items-center gap-2 text-sm">
                    <div className="col-span-12 font-semibold sm:col-span-3">{f.label}</div>
                    <div className="col-span-12 sm:col-span-4">
                      <Select value={r.material_id} onChange={(e) => setRow(f.key, { material_id: e.target.value })}>
                        <option value="">Pick a rate…</option>
                        {fam(f.prefix).map((x) => <option key={x.id} value={x.id}>{x.rate != null ? `${rupees(x.rate)}/${x.unit}` : 'no rate yet'}{x.sheet_count ? ` · in ${x.sheet_count} sheets` : ''}</option>)}
                      </Select>
                    </div>
                    <div className="col-span-5 sm:col-span-2"><Input value={r.qty} inputMode="decimal" placeholder={f.unit} onChange={(e) => setRow(f.key, { qty: clean(e.target.value) })} /></div>
                    <div className="col-span-3 sm:col-span-1"><Input value={r.wastage} inputMode="decimal" placeholder={String(m?.wastage_used ?? 0)} onChange={(e) => setRow(f.key, { wastage: clean(e.target.value) })} /></div>
                    <div className={`col-span-4 text-right tabular-nums sm:col-span-2 ${c.missing ? 'text-ms-bad' : ''}`}>{num(r.qty) ? (c.missing ? 'no rate' : rupees(c.cost)) : '—'}</div>
                  </div>
                );
              })}
              {extras.map((r, i) => {
                const c = lineCost(r); const m = mat(r.material_id);
                const upd = (p: Partial<Row>) => setExtras((xs) => xs.map((x, j) => (j === i ? { ...x, ...p } : x)));
                return (
                  <div key={i} className="grid grid-cols-12 items-center gap-2 text-sm">
                    <div className="col-span-12 sm:col-span-7">
                      <Select value={r.material_id} onChange={(e) => upd({ material_id: e.target.value })}>
                        <option value="">Pick a material…</option>
                        {[...others, ...materials.filter((x) => !others.includes(x))].map((x) => <option key={x.id} value={x.id}>{x.name}{x.rate == null ? ' (no rate)' : ''}</option>)}
                      </Select>
                    </div>
                    <div className="col-span-5 sm:col-span-2"><Input value={r.qty} inputMode="decimal" placeholder={m?.unit || 'qty'} onChange={(e) => upd({ qty: clean(e.target.value) })} /></div>
                    <div className="col-span-3 sm:col-span-1"><Input value={r.wastage} inputMode="decimal" placeholder={String(m?.wastage_used ?? 0)} onChange={(e) => upd({ wastage: clean(e.target.value) })} /></div>
                    <div className="col-span-3 text-right tabular-nums sm:col-span-1">{num(r.qty) ? (c.missing ? 'no rate' : rupees(c.cost)) : '—'}</div>
                    <button className="col-span-1 text-right text-xs text-ms-muted hover:text-ms-bad" aria-label="Remove"
                      onClick={() => setExtras((xs) => xs.filter((_, j) => j !== i))}>✕</button>
                  </div>
                );
              })}
            </div>
            <div className="mt-3 flex items-center justify-between">
              <Button size="sm" variant="ghost" onClick={() => setExtras((xs) => [...xs, { material_id: '', qty: '', wastage: '' }])}>+ Another material</Button>
              <span className="text-sm">Materials <b className="tabular-nums">{rupees(calc.mat)}</b></span>
            </div>
          </Card>

          <Card title="Fixed amounts (₹ per piece)">
            <div className="grid gap-2.5 text-sm sm:grid-cols-2 xl:grid-cols-3">
              {heads.map((h) => (
                <Field key={h.code} label={h.name}>
                  <Input value={fixed[h.code] || ''} inputMode="decimal" placeholder="0" onChange={(e) => setFixed((f) => ({ ...f, [h.code]: clean(e.target.value) }))} />
                </Field>
              ))}
            </div>
            <div className="mt-3 text-right text-sm">Fixed amounts <b className="tabular-nums">{rupees(calc.fix)}</b></div>
          </Card>
        </div>

        <div className="space-y-4 lg:sticky lg:top-4 lg:self-start">
          <Card title="Cost and price">
            {calc.missing > 0 && <div className="mb-2"><Notice tone="warn">{calc.missing} material{calc.missing === 1 ? ' has' : 's have'} no approved rate and count as zero.</Notice></div>}
            <div className="text-sm">
              <R k="Materials" v={rupees(calc.mat)} />
              <R k="Fixed amounts" v={rupees(calc.fix)} />
              <R k="Total" v={rupees(calc.total)} strong />
              <R k={`Factory expense (${cfg.fx}%)`} v={rupees(calc.fx)} />
              <R k="Grand total" v={rupees(calc.grand)} strong />
              <R k={`Transport (${cfg.tr}%)`} v={rupees(calc.tr)} />
              <R k="Cost per piece" v={rupees(calc.unit)} strong />
              <div className="my-2 border-t border-ms-line" />
              <R k={`Price (grand total × ${multiplier} + transport)`} v={rupees(calc.price)} />
              <div className="mt-1 flex items-baseline justify-between gap-3">
                <span className="text-ms-muted">Suggested MRP <span className="text-xs">(incl. {cfg.gst}% GST, rounded up to ₹{cfg.round})</span></span>
                <span className="text-xl font-bold tabular-nums">{calc.total > 0 ? rupees(calc.mrp) : '—'}</span>
              </div>
              <R k="Margin at MRP" v={calc.total > 0 ? pct(calc.margin) : '—'} />
              {below && <div className="mt-1"><Badge tone="bad">Below the {floor}% margin floor</Badge></div>}
            </div>
          </Card>

          <Card title="Channels and margins">
            <table className="w-full text-sm">
              <thead><tr className="text-left text-xs text-ms-muted"><th className="py-1">Channel</th><th className="py-1 text-right">We get</th><th className="py-1 text-right">Margin</th></tr></thead>
              <tbody>
                {calc.channels.map((ch) => (
                  <tr key={ch.code} className="border-t border-ms-line">
                    <td className="py-1 pr-2">{ch.name} <span className="text-xs text-ms-muted">−{ch.discount_pct}%{ch.extra_loss_pct ? ` −${ch.extra_loss_pct}%` : ''}</span></td>
                    <td className="py-1 text-right tabular-nums">{calc.total > 0 ? rupees(ch.net) : '—'}</td>
                    <td className={`py-1 text-right tabular-nums ${calc.total > 0 && ch.margin != null && ch.margin < floor ? 'text-ms-bad' : ''}`}>{calc.total > 0 ? pct(ch.margin) : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
            <p className="mt-2 text-xs text-ms-muted">Before GST. Margin = (what we get − cost per piece) ÷ what we get.</p>
          </Card>

          {canEdit ? (
            <p className="text-xs text-ms-muted">Saving makes a draft cost sheet you can submit for approval or use for a costing request. Nothing is saved until you press Save.</p>
          ) : (
            <p className="text-xs text-ms-muted">You can work out prices here. Saving a sheet needs costing edit rights.</p>
          )}
          <p className="text-xs"><Link href="/costing/sheets" className="text-ms-muted hover:underline">All cost sheets →</Link></p>
        </div>
      </div>
    </>
  );
}
