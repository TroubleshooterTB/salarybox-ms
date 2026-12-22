'use client';

// Factory and delivery: job cards on time, the load per work centre, pieces passing the check first time and why
// they failed, deliveries on time, installations, stock value, items below minimum, purchase orders, vendors to
// watch and after-sales.
import { Fragment, useCallback, useEffect, useState } from 'react';
import { Button, Card, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { CheckCircle2, Clock, Headphones, Truck } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { iso, pct } from '@/lib/mis';

type Ops = {
  cards: { finished: number; on_time: number; pct: number | null };
  work_centres: { name: string; open: number; late: number }[];
  quality: { checked: number; passed: number; fpy_pct: number | null };
  rework: { cause: string; count: number; qty: number }[];
  delivery: { delivered: number; on_time: number; pct: number | null };
  installations: { done: number; to_plan: number };
  stock: { value: number; by_place: Record<string, number> };
  below_min: number;
  purchase: { open: number; late: number; to_approve: number; value_month: number };
  vendors_flagged: { vendor: string; on_time_pct: number | null; rejected_pct: number | null }[];
  service: { open: number; late: number; resolved: number; on_time_pct: number | null; transit_damage: number };
};

const PLACE: Record<string, string> = { store: 'Store', wip: 'On the factory floor', fg: 'Finished goods', showroom: 'Showrooms', transit: 'On the way',
  job_work: 'At vendors', qc: 'Waiting for quality check', partner: 'At partners', on_site: 'At sites', scrap: 'Scrap', return: 'To return', vendor: 'Vendor', adjust: 'Adjustments' };

export default function OperationsPage() {
  const [days, setDays] = useState(30);
  const [d, setD] = useState<Ops | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const load = useCallback(async () => {
    const t = new Date(); const f = new Date(); f.setDate(t.getDate() - days);
    const { data, error } = await supabase.rpc('os_mis_operations', { p_from: iso(f), p_to: iso(t) });
    if (error) setErr(rpcError(error)); else setD(data as Ops);
  }, [days]);
  useEffect(() => { load(); }, [load]);
  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!d) return <p className="text-sm text-ms-muted">Loading…</p>;
  const places = Object.entries(d.stock.by_place).filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]);

  return (
    <>
      <PageHeader title="Factory and delivery" subtitle="Is work finishing on time, passing its checks and reaching customers when promised? Stock, buying and after-sales too." />
      <div className="mb-4 flex gap-2">
        {[7, 30, 90].map((n) => <Button key={n} size="sm" variant={days === n ? 'primary' : 'ghost'} onClick={() => setDays(n)}>Last {n} days</Button>)}
      </div>
      <div className="mb-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Stat label="Job cards finished on time" value={pct(d.cards.pct)} icon={<Clock />} note={`${d.cards.on_time} of ${d.cards.finished} finished`} />
        <Stat label="Pass the check first time" value={pct(d.quality.fpy_pct)} icon={<CheckCircle2 />} note={`${Number(d.quality.passed)} of ${Number(d.quality.checked)} pieces`} />
        <Stat label="Delivered on time" value={pct(d.delivery.pct)} icon={<Truck />} note={`${d.delivery.on_time} of ${d.delivery.delivered} orders`} />
        <Stat label="After-sales fixed in time" value={pct(d.service.on_time_pct)} icon={<Headphones />}
          note={<>{d.service.open} open{d.service.late > 0 && <span className="text-ms-bad"> · {d.service.late} late</span>}{d.service.transit_damage > 0 && ` · ${d.service.transit_damage} damaged on the way`}</>} />
      </div>
      <div className="mb-6 grid gap-4 lg:grid-cols-2">
        <Card title="Work waiting at each work centre">
          {d.work_centres.length === 0 ? <p className="text-sm text-ms-muted">No open job cards.</p> : (
            <Table head={['Work centre', 'Open job cards', 'Past their date']}>
              {d.work_centres.map((w) => (
                <tr key={w.name} className="border-t border-ms-line">
                  <td className="py-2 pr-3">{w.name}</td><td className="py-2 pr-3">{w.open}</td>
                  <td className={`py-2 ${w.late > 0 ? 'font-semibold text-ms-bad' : ''}`}>{w.late}</td>
                </tr>
              ))}
            </Table>
          )}
        </Card>
        <Card title="Why pieces failed the check">
          {d.rework.length === 0 ? <p className="text-sm text-ms-muted">No failed checks in this period.</p> : (
            <Table head={['Cause', 'Times', 'Pieces']}>
              {d.rework.map((r) => <tr key={r.cause} className="border-t border-ms-line"><td className="py-2 pr-3">{r.cause}</td><td className="py-2 pr-3">{r.count}</td><td className="py-2">{Number(r.qty)}</td></tr>)}
            </Table>
          )}
        </Card>
      </div>
      <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
        <Card title="Stock">
          <p className="mb-2 text-2xl font-bold">{moneyShort(d.stock.value)}</p>
          <dl className="grid grid-cols-2 gap-y-1 text-sm">
            {places.map(([k, v]) => <Fragment key={k}><dt className="text-ms-muted">{PLACE[k] || k}</dt><dd className="text-right">{money(v)}</dd></Fragment>)}
          </dl>
          <p className={`mt-2 text-sm ${d.below_min > 0 ? 'text-ms-bad' : 'text-ms-muted'}`}>{d.below_min} items below their minimum</p>
        </Card>
        <Card title="Buying">
          <dl className="grid grid-cols-2 gap-y-1 text-sm">
            <dt className="text-ms-muted">Purchase orders open</dt><dd className="text-right">{d.purchase.open}</dd>
            <dt className="text-ms-muted">Late from vendors</dt><dd className={`text-right ${d.purchase.late > 0 ? 'text-ms-bad' : ''}`}>{d.purchase.late}</dd>
            <dt className="text-ms-muted">Waiting for approval</dt><dd className="text-right">{d.purchase.to_approve}</dd>
            <dt className="text-ms-muted">Approved in this period</dt><dd className="text-right">{money(d.purchase.value_month)}</dd>
          </dl>
          {d.vendors_flagged.length > 0 && <>
            <p className="mt-3 text-xs font-semibold text-ms-muted">Vendors to watch</p>
            <ul className="text-sm">{d.vendors_flagged.map((v) => <li key={v.vendor}>{v.vendor} <span className="text-xs text-ms-muted">· on time {pct(v.on_time_pct)} · rejected {pct(v.rejected_pct)}</span></li>)}</ul>
          </>}
        </Card>
        <Card title="Installations">
          <dl className="grid grid-cols-2 gap-y-1 text-sm">
            <dt className="text-ms-muted">Done in this period</dt><dd className="text-right">{d.installations.done}</dd>
            <dt className="text-ms-muted">Still to plan</dt><dd className="text-right">{d.installations.to_plan}</dd>
            <dt className="text-ms-muted">After-sales fixed in period</dt><dd className="text-right">{d.service.resolved}</dd>
          </dl>
        </Card>
      </div>
    </>
  );
}
