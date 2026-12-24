'use client';

// Material forecast: what the open enquiries are likely to need over the next months, against free stock and what is
// already on order. Worked out from each enquiry's latest quote and the products' cost sheets, weighted by how sure the
// salesperson is. A guide for buying early; purchase orders still go through approval.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Card, EmptyState, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { useSignedUrls } from '@/lib/files';

interface Mat { id: string; code: string; name: string; kind: string; unit: string; free: number; on_order: number; months: number[]; no_month: number; total: number; short: number }
interface Month { month: string; last_year: number; usual: number; factor: number | null }
interface Shade { id: string; family: string | null; code: string | null; name: string; image_path: string | null; units: number }
interface Forecast { months: Month[]; materials: Mat[]; shades: Shade[]; counts: { enquiries: number; lines: number; lines_without_sheet: number; no_month: number } }

const KIND: Record<string, string> = { metal: 'Metal', weave: 'Wicker and rope', fabric: 'Fabric', bought: 'Bought items', process: 'Process', labour: 'Labour', other: 'Other' };
const n = (x: number) => (x === 0 ? '—' : x.toLocaleString('en-IN', { maximumFractionDigits: 1 }));
const mon = (d: string) => new Date(d).toLocaleDateString('en-IN', { month: 'short', year: '2-digit' });

export default function ForecastPage() {
  const [f, setF] = useState<Forecast | null>(null);
  const [err, setErr] = useState('');
  const [months, setMonths] = useState(3);
  const [kind, setKind] = useState('');
  const [q, setQ] = useState('');
  useEffect(() => {
    setF(null);
    supabase.rpc('os_material_forecast', { p_months: months }).then(({ data, error }) => { setErr(errorText(error)); setF(data as Forecast); });
  }, [months]);
  const urls = useSignedUrls('os-catalogue', (f?.shades || []).map((s) => s.image_path));
  const rows = useMemo(() => (f?.materials || []).filter((m) => (!kind || m.kind === kind) && (!q || m.name.toLowerCase().includes(q.toLowerCase()))), [f, kind, q]);
  const short = (f?.materials || []).filter((m) => m.short > 0).length;

  return (
    <>
      <PageHeader title="Material forecast" subtitle="What open enquiries will probably need, from their quotes and cost sheets, weighted by how sure the salesperson is. Compare with free stock and what is on order, and buy early where it is short. A guide only: purchase orders still need approval." />
      {err && <Notice tone="bad">{err}</Notice>}
      {!f ? <p className="text-sm text-ms-muted">Working it out…</p> : (
        <>
          <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
            <Stat label="Open enquiries with a quote" value={f.counts.enquiries} />
            <Stat label="Materials needed" value={f.materials.length} />
            <Stat label="Short of stock and orders" value={short} tone={short ? 'warn' : 'ok'} />
            <Stat label="Quote lines without a cost sheet" value={f.counts.lines_without_sheet} note={`of ${f.counts.lines}; not counted`} />
          </div>
          {f.counts.no_month > 0 && (
            <div className="mb-4"><Notice tone="warn">{f.counts.no_month} of {f.counts.enquiries} enquiries have no expected closing month, so their need shows under "Month not set". Ask sales to set it on each enquiry for a sharper forecast.</Notice></div>
          )}
          <Card>
            <div className="mb-3 flex flex-wrap items-center gap-2">
              <Input className="max-w-xs" placeholder="Search material" value={q} onChange={(e) => setQ(e.target.value)} />
              <Select className="w-auto" value={kind} onChange={(e) => setKind(e.target.value)}>
                <option value="">All kinds</option>
                {[...new Set(f.materials.map((m) => m.kind))].map((k) => <option key={k} value={k}>{KIND[k] || k}</option>)}
              </Select>
              <Select className="w-auto" value={months} onChange={(e) => setMonths(Number(e.target.value))}>
                {[1, 2, 3, 6].map((m) => <option key={m} value={m}>Next {m} month{m > 1 ? 's' : ''}</option>)}
              </Select>
            </div>
            {rows.length === 0 ? <EmptyState title="Nothing to show">No open quotes use products with a cost sheet yet.</EmptyState> : (
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead className="text-left text-xs text-ms-muted">
                    <tr className="border-b border-ms-line">
                      <th className="py-2 pr-3">Material</th>
                      {f.months.map((m) => (
                        <th key={m.month} className="px-2 py-2 text-right">{mon(m.month)}
                          {m.factor != null && <span className={`block text-[10px] font-normal ${m.factor >= 1.2 ? 'text-ms-warn' : ''}`} title={`Last year this month: ${m.last_year} orders; a usual month: ${m.usual}`}>last yr {m.factor}×</span>}
                        </th>
                      ))}
                      <th className="px-2 py-2 text-right">Month not set</th>
                      <th className="px-2 py-2 text-right">Total</th>
                      <th className="px-2 py-2 text-right">Free stock</th>
                      <th className="px-2 py-2 text-right">On order</th>
                      <th className="py-2 pl-2 text-right">Short</th>
                    </tr>
                  </thead>
                  <tbody>
                    {rows.map((m) => (
                      <tr key={m.id} className="border-b border-ms-line/60">
                        <td className="py-2 pr-3"><span className="font-semibold">{m.name}</span><span className="block text-xs text-ms-muted">{KIND[m.kind] || m.kind} · {m.unit}</span></td>
                        {m.months.map((x, i) => <td key={i} className="px-2 py-2 text-right tabular-nums">{n(x)}</td>)}
                        <td className="px-2 py-2 text-right tabular-nums text-ms-muted">{n(m.no_month)}</td>
                        <td className="px-2 py-2 text-right font-semibold tabular-nums">{n(m.total)}</td>
                        <td className="px-2 py-2 text-right tabular-nums">{n(m.free)}</td>
                        <td className="px-2 py-2 text-right tabular-nums">{n(m.on_order)}</td>
                        <td className="py-2 pl-2 text-right">{m.short > 0 ? <Badge tone="warn">{n(m.short)} {m.unit}</Badge> : <Badge tone="ok">Covered</Badge>}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
            <p className="mt-3 text-xs text-ms-muted">Quantities include wastage. Raise what to buy in <Link className="underline" href="/purchase/requests">Items to buy</Link>.</p>
          </Card>
          {f.shades.length > 0 && (
            <Card title="Shades customers are choosing" subtitle="From the material choices on open quotes, weighted the same way: useful for buying the right shade lots." className="mt-4">
              <div className="grid grid-cols-2 gap-2 sm:grid-cols-3 lg:grid-cols-5">
                {f.shades.slice(0, 20).map((s) => (
                  <div key={s.id} className="flex items-center gap-2 rounded-ms border border-ms-line p-2">
                    <span className="h-10 w-10 shrink-0 overflow-hidden rounded-full bg-ms-surface-2">
                      {s.image_path && urls[s.image_path] && <img src={urls[s.image_path]} alt="" className="h-full w-full object-cover" />}
                    </span>
                    <span className="min-w-0">
                      <span className="block truncate text-sm font-semibold">{s.name}</span>
                      <span className="block text-xs text-ms-muted">{s.family} · {n(s.units)} pieces</span>
                    </span>
                  </div>
                ))}
              </div>
            </Card>
          )}
        </>
      )}
    </>
  );
}
