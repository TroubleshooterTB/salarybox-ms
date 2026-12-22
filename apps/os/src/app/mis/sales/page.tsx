'use client';

// Sales report (replaces the Power BI dashboard and the hand-kept quotation register): bookings, quotes, win rate and
// pipeline for a period, by salesperson, segment, brand and source, with the top reasons deals were lost.
// A Sales Head sees only their own team.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { FileText, Target, TrendingUp, Trophy, Hourglass } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { iso, pct } from '@/lib/mis';
import MonthBars from '@/components/mis/MonthBars';

type Person = { id: string | null; name: string; bookings: number; orders: number; target: number | null; quotes: number; quote_value: number; leads: number; win_pct: number | null };
type Report = {
  totals: { bookings: number; orders: number; quotes: number; quote_value: number; leads: number; won: number; lost: number; win_pct: number | null;
    avg_order: number | null; target: number; open_pipeline: number };
  people: Person[];
  segments: { segment: string; bookings: number; orders: number }[];
  brands: { brand: string; bookings: number; orders: number }[];
  sources: { source: string; leads: number; won: number }[];
  lost_reasons: { reason: string; count: number }[];
  months: { month: string; amount: number }[];
  stages: Record<string, number>;
  all: boolean;
};

const PERIODS = [['month', 'This month'], ['last', 'Last month'], ['quarter', 'This quarter'], ['fy', 'This financial year'], ['custom', 'Choose dates']] as const;

function range(p: string): [string, string] {
  const t = new Date();
  const y = t.getFullYear(), m = t.getMonth();
  if (p === 'last') return [iso(new Date(y, m - 1, 1)), iso(new Date(y, m, 0))];
  if (p === 'quarter') { const q = Math.floor(((m + 9) % 12) / 3); const sm = (q * 3 + 3) % 12; const sy = sm > m ? y - 1 : y; return [iso(new Date(sy, sm, 1)), iso(t)]; }
  if (p === 'fy') return [iso(new Date(m >= 3 ? y : y - 1, 3, 1)), iso(t)];
  return [iso(new Date(y, m, 1)), iso(t)];
}

function Bars({ rows, value, label, fmt }: { rows: { name: string; v: number }[]; value?: string; label: string; fmt: (n: number) => string }) {
  const max = Math.max(1, ...rows.map((r) => r.v));
  return (
    <Card title={label}>
      {rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing in this period.</p> : rows.slice(0, 8).map((r) => (
        <div key={r.name} className="mb-2">
          <div className="flex justify-between text-sm"><span className="truncate pr-2">{r.name}</span><b className="whitespace-nowrap">{fmt(r.v)}</b></div>
          <div className="mt-1 h-2 rounded-[4px] bg-ms-surface-2"><div className="h-2 rounded-[4px] bg-ms-muted" style={{ width: `${(r.v / max) * 100}%` }} /></div>
        </div>
      ))}
      {value && <p className="mt-2 text-xs text-ms-muted">{value}</p>}
    </Card>
  );
}

export default function SalesReport() {
  const [period, setPeriod] = useState<string>('month');
  const [[from, to], setRange] = useState(range('month'));
  const [brand, setBrand] = useState('');
  const [brands, setBrands] = useState<{ id: string; name: string }[]>([]);
  const [r, setR] = useState<Report | null>(null);
  const [err, setErr] = useState<string | null>(null);

  useEffect(() => { supabase.from('brands').select('id,name').order('name').then(({ data }) => setBrands(data || [])); }, []);
  const load = useCallback(async () => {
    setErr(null);
    const { data, error } = await supabase.rpc('os_mis_sales', { p_from: from, p_to: to, p_brand: brand || null });
    if (error) { setErr(rpcError(error)); setR(null); } else setR(data as Report);
  }, [from, to, brand]);
  useEffect(() => { load(); }, [load]);

  const pick = (p: string) => { setPeriod(p); if (p !== 'custom') setRange(range(p)); };
  const t = r?.totals;

  return (
    <>
      <PageHeader title="Sales report" subtitle="Bookings, quotes and win rate for any period, by person, segment, brand and enquiry source. Click a period to change it." />
      <div className="mb-4 flex flex-wrap items-end gap-2">
        {PERIODS.map(([k, l]) => <Button key={k} size="sm" variant={period === k ? 'primary' : 'ghost'} onClick={() => pick(k)}>{l}</Button>)}
        {period === 'custom' && <>
          <Field label="From"><Input type="date" value={from} onChange={(e) => setRange([e.target.value, to])} /></Field>
          <Field label="To"><Input type="date" value={to} onChange={(e) => setRange([from, e.target.value])} /></Field>
        </>}
        <Field label="Brand">
          <Select value={brand} onChange={(e) => setBrand(e.target.value)}>
            <option value="">All brands</option>
            {brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
          </Select>
        </Field>
      </div>
      {err && <Notice tone="bad">{err}</Notice>}
      {!r || !t ? (!err && <p className="text-sm text-ms-muted">Loading…</p>) : (
        <>
          {!r.all && <div className="mb-4"><Notice tone="neutral">You are seeing your own team only.</Notice></div>}
          <div className="mb-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-5">
            <Stat label="Booked" value={moneyShort(t.bookings)} icon={<TrendingUp />} tone="accent" note={`${t.orders} orders · average ${moneyShort(t.avg_order)}`} />
            <Stat label="Against target" icon={<Target />} value={t.target ? `${Math.round((t.bookings / t.target) * 100)}%` : '—'} note={t.target ? `Target ${moneyShort(t.target)}` : 'No person targets set'} />
            <Stat label="Quotes made" value={t.quotes} icon={<FileText />} note={moneyShort(t.quote_value)} />
            <Stat label="Deals won" value={pct(t.win_pct)} icon={<Trophy />} note={`${t.won} won · ${t.lost} lost`} />
            <Stat label="Open quotes" value={moneyShort(t.open_pipeline)} icon={<Hourglass />} note="Still valid, not yet decided" />
          </div>
          <div className="mb-6">
            <Card title="Bookings by month">
              <div className="pt-4"><MonthBars data={r.months} /></div>
            </Card>
          </div>
          <div className="mb-6">
            <Card title="By salesperson">
              {r.people.length === 0 ? <p className="text-sm text-ms-muted">Nothing in this period.</p> : (
                <Table head={['Salesperson', 'Booked', 'Target', 'Orders', 'Quotes', 'Quote value', 'Enquiries', 'Deals won']}>
                  {r.people.map((p) => (
                    <tr key={p.id || 'none'} className="border-t border-ms-line">
                      <td className="py-2 pr-3 font-medium">{p.name}</td>
                      <td className="py-2 pr-3">{money(p.bookings)}</td>
                      <td className="py-2 pr-3">{p.target ? <>{money(p.target)} <span className="text-xs text-ms-muted">({Math.round((p.bookings / p.target) * 100)}%)</span></> : '—'}</td>
                      <td className="py-2 pr-3">{p.orders}</td>
                      <td className="py-2 pr-3">{p.quotes}</td>
                      <td className="py-2 pr-3">{moneyShort(p.quote_value)}</td>
                      <td className="py-2 pr-3">{p.leads}</td>
                      <td className="py-2">{pct(p.win_pct)}</td>
                    </tr>
                  ))}
                </Table>
              )}
            </Card>
          </div>
          <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-4">
            <Bars label="By segment" rows={r.segments.map((s) => ({ name: s.segment, v: Number(s.bookings) }))} fmt={moneyShort} />
            <Bars label="By brand" rows={r.brands.map((s) => ({ name: s.brand, v: Number(s.bookings) }))} fmt={moneyShort} />
            <Bars label="Enquiries by source" rows={r.sources.map((s) => ({ name: `${s.source}${s.won ? ` (${s.won} won)` : ''}`, v: Number(s.leads) }))} fmt={(n) => String(n)} />
            <Bars label="Why deals were lost" rows={r.lost_reasons.map((s) => ({ name: s.reason, v: Number(s.count) }))} fmt={(n) => String(n)} />
          </div>
        </>
      )}
    </>
  );
}
