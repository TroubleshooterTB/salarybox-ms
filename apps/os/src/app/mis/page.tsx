'use client';

// The company at a glance for the MD and GM: bookings against target, the order book, delivery on time, cash, the
// pipeline and the factory, and the list of what needs attention with its cause in plain words.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, Notice, PageHeader, Stat } from '@ms/ui/components';
import { Target, TrendingUp, Truck, Wallet } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { KIND_LABEL, MODE_LABEL, change, pct, sevTone, type Overview } from '@/lib/mis';
import MonthBars from '@/components/mis/MonthBars';

export default function MisOverview() {
  const [d, setD] = useState<Overview | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    supabase.rpc('os_mis_overview').then(({ data, error }) => (error ? setErr(rpcError(error)) : setD(data as Overview)));
  }, []);
  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!d) return <p className="text-sm text-ms-muted">Loading…</p>;
  const b = d.bookings;
  const ofTarget = b.target ? Math.round((b.this_month / b.target) * 100) : null;
  const day = new Date(d.on + 'T00:00:00');
  const daysIn = new Date(day.getFullYear(), day.getMonth() + 1, 0).getDate();
  const runRate = b.this_month / day.getDate() * daysIn;

  return (
    <>
      <PageHeader title="Overview" subtitle="How the company is doing today. Every figure comes from what the teams record in the system; nobody types it." />
      <div className="mb-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Stat label="Booked this month" value={moneyShort(b.this_month)} icon={<TrendingUp />} tone="accent"
          note={<>{b.this_month_count} orders · {change(b.this_month, b.last_month_same_day, 'last month to this day')}</>} />
        <Stat label="Against target" value={ofTarget == null ? '—' : `${ofTarget}%`} icon={<Target />}
          note={b.target ? <>Target {moneyShort(b.target)} · heading for {moneyShort(runRate)}</> : <Link className="underline" href="/mis/targets">Set this month's target</Link>} />
        <Stat label="Orders in hand" value={moneyShort(d.order_book.amount)} icon={<Wallet />} note={`${d.order_book.count} orders not yet delivered`} />
        <Stat label="Delivered on time" value={pct(d.on_time.pct)} icon={<Truck />} tone={d.on_time.pct != null && d.on_time.pct < d.on_time.target ? 'bad' : 'ok'}
          note={<span className={d.on_time.pct != null && d.on_time.pct < d.on_time.target ? 'text-ms-bad' : ''}>
            {d.on_time.on_time} of {d.on_time.delivered} in the last 90 days · aim {d.on_time.target}%</span>} />
      </div>

      <div className="mb-6 grid gap-4 lg:grid-cols-3">
        <Card title="Bookings, last 12 months" className="lg:col-span-2">
          <div className="pt-4"><MonthBars data={b.by_month} /></div>
          {b.by_brand.length > 0 && (
            <div className="mt-4 flex flex-wrap gap-x-6 gap-y-1 text-sm">
              <span className="text-ms-muted">This month by brand:</span>
              {b.by_brand.map((x) => <span key={x.brand || '-'}>{x.brand || 'Not set'} <b>{moneyShort(x.amount)}</b></span>)}
            </div>
          )}
        </Card>
        <Card title="Orders in hand by stage">
          {([['Waiting to start', d.order_book.by_stage.booked], ['In design', d.order_book.by_stage.design],
            ['Being made', d.order_book.by_stage.production], ['Ready to send', d.order_book.by_stage.ready]] as const).map(([l, n]) => (
            <div key={l} className="mb-3">
              <div className="flex justify-between text-sm"><span>{l}</span><b>{n}</b></div>
              <div className="mt-1 h-2 rounded-[4px] bg-ms-surface-2">
                <div className="h-2 rounded-[4px] bg-ms-muted" style={{ width: `${d.order_book.count ? (n / d.order_book.count) * 100 : 0}%` }} />
              </div>
            </div>
          ))}
          <Link className="text-sm underline" href="/orders/all">Open the orders</Link>
        </Card>
      </div>

      <div className="mb-6 grid gap-4 lg:grid-cols-3">
        <Card title={`Needs attention (${d.attention.length})`} className="lg:col-span-2">
          {d.attention.length === 0 ? <p className="text-sm text-ms-muted">Nothing is stuck. Good day.</p> : (
            <ul className="divide-y divide-ms-line">
              {d.attention.map((a, i) => (
                <li key={i} className="flex items-start gap-3 py-2">
                  <Badge tone={sevTone(a.severity)}>{KIND_LABEL[a.kind] || a.kind}</Badge>
                  <div className="min-w-0 flex-1">
                    <Link className="font-medium underline" href={a.link}>{a.title}</Link>
                    <div className="text-sm text-ms-muted">{a.cause}</div>
                  </div>
                  {a.days > 0 && <span className="whitespace-nowrap text-xs text-ms-muted">{a.days} {a.days === 1 ? 'day' : 'days'}</span>}
                </li>
              ))}
            </ul>
          )}
        </Card>
        <div className="grid content-start gap-4">
          {d.cash && (
            <Card title="Cash">
              <dl className="grid grid-cols-2 gap-y-1 text-sm">
                <dt className="text-ms-muted">Collected this month</dt><dd className="text-right font-semibold">{money(d.cash.collected_month)}</dd>
                <dt className="text-ms-muted">Collected today</dt><dd className="text-right">{money(d.cash.collected_today)}</dd>
                <dt className="text-ms-muted">To collect</dt><dd className="text-right">{money(d.cash.to_collect)}</dd>
                <dt className="text-ms-muted">Over 60 days</dt><dd className={`text-right ${d.cash.over_60 > 0 ? 'text-ms-bad' : ''}`}>{money(d.cash.over_60)}</dd>
                <dt className="text-ms-muted">To pay vendors this week</dt><dd className="text-right">{money(d.cash.to_pay_week)}</dd>
              </dl>
              {Object.keys(d.cash.by_mode).length > 0 && (
                <p className="mt-2 text-xs text-ms-muted">This month: {Object.entries(d.cash.by_mode).map(([m, v]) => `${MODE_LABEL[m] || m} ${moneyShort(v)}`).join(' · ')}</p>
              )}
            </Card>
          )}
          <Card title="Today">
            <dl className="grid grid-cols-2 gap-y-1 text-sm">
              <dt className="text-ms-muted">Dispatches</dt><dd className="text-right">{d.today.dispatches}</dd>
              <dt className="text-ms-muted">Installations</dt><dd className="text-right">{d.today.installations}</dd>
              <dt className="text-ms-muted">Discounts to approve</dt><dd className="text-right">{d.today.approvals}</dd>
            </dl>
          </Card>
          <Card title="Sales pipeline">
            <dl className="grid grid-cols-2 gap-y-1 text-sm">
              <dt className="text-ms-muted">Open quotes</dt><dd className="text-right">{d.pipeline.open_quotes} · {moneyShort(d.pipeline.open_value)}</dd>
              <dt className="text-ms-muted">New enquiries, 7 days</dt><dd className="text-right">{d.pipeline.new_leads_week}</dd>
              <dt className="text-ms-muted">Not called back yet</dt><dd className={`text-right ${d.pipeline.leads_waiting > 0 ? 'text-ms-bad' : ''}`}>{d.pipeline.leads_waiting}</dd>
            </dl>
          </Card>
          <Card title="Factory">
            <dl className="grid grid-cols-2 gap-y-1 text-sm">
              <dt className="text-ms-muted">Job cards open</dt><dd className="text-right">{d.factory.cards_open}</dd>
              <dt className="text-ms-muted">Past their date</dt><dd className={`text-right ${d.factory.cards_late > 0 ? 'text-ms-bad' : ''}`}>{d.factory.cards_late}</dd>
              <dt className="text-ms-muted">Pass first time, 30 days</dt><dd className="text-right">{pct(d.factory.fpy_pct)}</dd>
            </dl>
          </Card>
        </div>
      </div>
    </>
  );
}
