'use client';

// The saved morning brief (daily) or weekly pack (Monday), as sent to the GM and MD. Earlier ones stay readable.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { KIND_LABEL, change, pct, sevTone, type Attention, type Overview } from '@/lib/mis';

type Brief = {
  id: string; kind: 'daily' | 'weekly'; period_start: string; period_end: string; created_at: string; money: boolean;
  data: Record<string, any>; // eslint-disable-line @typescript-eslint/no-explicit-any
  others: { id: string; kind: string; period_start: string }[];
};

function AttentionList({ items }: { items: Attention[] }) {
  if (!items?.length) return <p className="text-sm text-ms-muted">Nothing is stuck.</p>;
  return (
    <ul className="divide-y divide-ms-line">
      {items.map((a, i) => (
        <li key={i} className="flex items-start gap-3 py-2">
          <Badge tone={sevTone(a.severity)}>{KIND_LABEL[a.kind] || a.kind}</Badge>
          <div><Link className="font-medium underline" href={a.link}>{a.title}</Link><div className="text-sm text-ms-muted">{a.cause}</div></div>
        </li>
      ))}
    </ul>
  );
}

export default function BriefView({ kind, id }: { kind: 'daily' | 'weekly'; id?: string }) {
  const [b, setB] = useState<Brief | null | undefined>(undefined);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async (pick?: string) => {
    setErr(null);
    let target = pick || id || null;
    if (!target && kind === 'weekly') {
      const r = await supabase.rpc('os_mis_latest', { p_kind: 'weekly' });
      if (r.error) { setErr(rpcError(r.error)); return; }
      target = r.data as string | null;
      if (!target) { setB(null); return; }
    }
    const { data, error } = await supabase.rpc('os_mis_brief', { p_id: target });
    if (error) setErr(rpcError(error)); else setB((data as Brief) || null);
  }, [id, kind]);
  useEffect(() => { load(); }, [load]);

  const refresh = async () => {
    setBusy(true);
    const { data, error } = await supabase.rpc('os_mis_brief_refresh', { p_kind: kind });
    setBusy(false);
    if (error) setErr(rpcError(error)); else load(data as string);
  };

  const title = kind === 'daily' ? 'Morning brief' : 'Weekly pack';
  const sub = kind === 'daily'
    ? 'Sent to the GM and MD every morning: yesterday, cash, pipeline, factory and what needs attention.'
    : 'Sent every Monday: last week against target, flags, and the action points from the review meeting.';
  const head = <PageHeader title={title} subtitle={sub} actions={<Button size="sm" variant="ghost" onClick={refresh} disabled={busy}>{busy ? 'Making…' : 'Make it again now'}</Button>} />;
  if (err) return <>{head}<Notice tone="bad">{err}</Notice></>;
  if (b === undefined) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (b === null) return <>{head}<Notice tone="neutral">None yet. The first one is made by the morning alert run{kind === 'weekly' ? ' on Monday' : ''}, or press “Make it again now”.</Notice></>;
  const d = b.data;

  return (
    <>
      {head}
      <div className="mb-4 flex flex-wrap items-center gap-2 text-sm">
        <b>{kind === 'daily' ? new Date(b.period_start + 'T00:00:00').toLocaleDateString('en-IN', { weekday: 'long', day: 'numeric', month: 'long' })
          : `Week of ${shortDate(b.period_start)} to ${shortDate(b.period_end)}`}</b>
        <span className="text-ms-muted">· made {when(b.created_at)}</span>
        {b.others.length > 1 && <span className="ml-auto flex flex-wrap gap-1">{b.others.slice(0, 7).map((o) => (
          <Button key={o.id} size="sm" variant={o.id === b.id ? 'primary' : 'ghost'} onClick={() => load(o.id)}>{shortDate(o.period_start)}</Button>
        ))}</span>}
      </div>

      {kind === 'daily' ? <Daily d={d as Overview & { yesterday: Record<string, number> }} /> : <Weekly d={d} money={b.money} />}
    </>
  );
}

function Daily({ d }: { d: Overview & { yesterday: Record<string, number> } }) {
  const y = d.yesterday || {};
  return (
    <>
      <div className="mb-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-5">
        <Stat label="Booked yesterday" value={moneyShort(y.bookings)} note={`${y.orders} orders`} />
        {d.cash && <Stat label="Collected yesterday" value={moneyShort(y.collected)} />}
        <Stat label="New enquiries" value={y.leads} note={`${y.quotes_sent} quotes sent`} />
        <Stat label="Delivered" value={y.delivered} />
        <Stat label="Month so far" value={moneyShort(d.bookings.this_month)}
          note={d.bookings.target ? `${Math.round((d.bookings.this_month / d.bookings.target) * 100)}% of ${moneyShort(d.bookings.target)}` : 'No target set'} />
      </div>
      <div className="grid gap-4 lg:grid-cols-3">
        <Card title={`Needs attention (${d.attention.length})`} className="lg:col-span-2"><AttentionList items={d.attention} /></Card>
        <div className="grid content-start gap-4">
          {d.cash && <Card title="Cash">
            <dl className="grid grid-cols-2 gap-y-1 text-sm">
              <dt className="text-ms-muted">Collected this month</dt><dd className="text-right">{money(d.cash.collected_month)}</dd>
              <dt className="text-ms-muted">To collect</dt><dd className="text-right">{money(d.cash.to_collect)}</dd>
              <dt className="text-ms-muted">Over 60 days</dt><dd className="text-right">{money(d.cash.over_60)}</dd>
              <dt className="text-ms-muted">To pay this week</dt><dd className="text-right">{money(d.cash.to_pay_week)}</dd>
            </dl>
          </Card>}
          <Card title="Today">
            <dl className="grid grid-cols-2 gap-y-1 text-sm">
              <dt className="text-ms-muted">Discounts to approve</dt><dd className="text-right">{d.today.approvals}</dd>
              <dt className="text-ms-muted">Dispatches</dt><dd className="text-right">{d.today.dispatches}</dd>
              <dt className="text-ms-muted">Installations</dt><dd className="text-right">{d.today.installations}</dd>
              <dt className="text-ms-muted">Enquiries not called back</dt><dd className="text-right">{d.pipeline.leads_waiting}</dd>
              <dt className="text-ms-muted">Job cards past their date</dt><dd className="text-right">{d.factory.cards_late}</dd>
              <dt className="text-ms-muted">Delivered on time, 90 days</dt><dd className="text-right">{pct(d.on_time.pct)}</dd>
            </dl>
          </Card>
        </div>
      </div>
    </>
  );
}

// eslint-disable-next-line @typescript-eslint/no-explicit-any
function Weekly({ d, money: showMoney }: { d: Record<string, any>; money: boolean }) {
  const s = d.sales, o = d.operations, m = d.money;
  return (
    <>
      <div className="mb-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        <Stat label="Booked last week" value={moneyShort(s.bookings)} note={`${s.orders} orders · ${change(s.bookings, s.prev_bookings, 'the week before')}`} />
        <Stat label="Month so far" value={moneyShort(s.month_to_date)}
          note={s.month_target ? `${Math.round((s.month_to_date / s.month_target) * 100)}% of ${moneyShort(s.month_target)}` : 'No target set'} />
        <Stat label="Enquiries and quotes" value={`${s.leads} · ${s.quotes}`} note="new enquiries · quotes made" />
        {showMoney && m ? <Stat label="Collected last week" value={moneyShort(m.collected)} note={`${moneyShort(m.to_collect)} still to collect`} />
          : <Stat label="Delivered" value={o.delivered} />}
      </div>
      <div className="mb-6 grid gap-4 lg:grid-cols-3">
        <Card title="Factory and delivery">
          <dl className="grid grid-cols-2 gap-y-1 text-sm">
            <dt className="text-ms-muted">Job cards finished</dt><dd className="text-right">{o.cards_done}</dd>
            <dt className="text-ms-muted">Job cards past their date</dt><dd className={`text-right ${o.cards_late > 0 ? 'text-ms-bad' : ''}`}>{o.cards_late}</dd>
            <dt className="text-ms-muted">Delivered (on time)</dt><dd className="text-right">{o.delivered} ({o.delivered_on_time})</dd>
            <dt className="text-ms-muted">Pass the check first time</dt><dd className="text-right">{pct(o.fpy_pct)}</dd>
            <dt className="text-ms-muted">After-sales open</dt><dd className="text-right">{o.service_open}</dd>
            <dt className="text-ms-muted">Late purchase orders</dt><dd className="text-right">{o.late_pos}</dd>
          </dl>
        </Card>
        <Card title="Flags" className="lg:col-span-2"><AttentionList items={d.attention} /></Card>
      </div>
      <Card title="Action points from the meeting" actions={<Link className="text-sm underline" href="/mis/actions">Add or change</Link>}>
        {!d.actions?.length ? <p className="text-sm text-ms-muted">No action points. Add them in the meeting from “Action points”.</p> : (
          <ul className="divide-y divide-ms-line">
            {d.actions.map((a: { id: string; title: string; owner: string | null; due_on: string | null; status: string; late: boolean }) => (
              <li key={a.id} className="flex items-center gap-3 py-2 text-sm">
                <Badge tone={a.status === 'done' ? 'ok' : a.late ? 'bad' : 'neutral'}>{a.status === 'done' ? 'Done' : a.late ? 'Late' : 'Open'}</Badge>
                <span className="flex-1">{a.title}</span>
                <span className="text-ms-muted">{a.owner || 'No owner'}{a.due_on && ` · by ${shortDate(a.due_on)}`}</span>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </>
  );
}
