'use client';

// Money to collect: invoiced balances by age (0-30, 31-60, 61-90, over 90 days), advances not yet received on booked
// orders, collections by month and what we owe vendors. For management and Accounts.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Card, Notice, PageHeader, Stat, Table } from '@ms/ui/components';
import { IndianRupee } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import MonthBars from '@/components/mis/MonthBars';

type Money = {
  ageing: { d0_30: number; d31_60: number; d61_90: number; d90: number; total: number; count: number };
  rows: { order_id: string; order_number: string; customer: string | null; salesperson: string | null; invoice: string; invoice_date: string; balance: number; days: number }[];
  advances_due: { order_id: string; order_number: string; customer: string | null; due: number; days: number }[];
  collections: { month: string; amount: number }[];
  payables: { due_week: number; overdue: number; total: number };
};

export default function MoneyPage() {
  const [d, setD] = useState<Money | null>(null);
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => { supabase.rpc('os_mis_money').then(({ data, error }) => (error ? setErr(rpcError(error)) : setD(data as Money))); }, []);
  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!d) return <p className="text-sm text-ms-muted">Loading…</p>;
  const a = d.ageing;
  const buckets = [['Up to 30 days', a.d0_30], ['31 to 60 days', a.d31_60], ['61 to 90 days', a.d61_90], ['Over 90 days', a.d90]] as const;

  return (
    <>
      <PageHeader title="Money to collect" subtitle="Balances customers still owe on invoices, by how long ago we invoiced, and advances not yet received." />
      <div className="mb-6 grid gap-4 sm:grid-cols-2 lg:grid-cols-5">
        <Stat label="To collect" value={moneyShort(a.total)} icon={<IndianRupee />} tone="accent" note={`${a.count} invoices`} />
        {buckets.map(([l, v], i) => (
          <Stat key={l} label={l} value={<span className={i >= 2 && v > 0 ? 'text-ms-bad' : ''}>{moneyShort(v)}</span>}
            note={a.total ? `${Math.round((v / a.total) * 100)}% of the total` : undefined} />
        ))}
      </div>
      <div className="mb-6 grid gap-4 lg:grid-cols-3">
        <Card title="Collected, last 6 months" className="lg:col-span-2"><div className="pt-4"><MonthBars data={d.collections} height={120} label="Collected by month" /></div></Card>
        <Card title="What we owe vendors">
          <dl className="grid grid-cols-2 gap-y-1 text-sm">
            <dt className="text-ms-muted">Due this week</dt><dd className="text-right">{money(d.payables.due_week)}</dd>
            <dt className="text-ms-muted">Past the due date</dt><dd className={`text-right ${d.payables.overdue > 0 ? 'text-ms-bad' : ''}`}>{money(d.payables.overdue)}</dd>
            <dt className="text-ms-muted">All approved bills</dt><dd className="text-right font-semibold">{money(d.payables.total)}</dd>
          </dl>
          <Link className="mt-3 inline-block text-sm underline" href="/accounts/payables">Open payments to make</Link>
        </Card>
      </div>
      <div className="mb-6">
        <Card title="Invoiced balances, oldest first">
          {d.rows.length === 0 ? <p className="text-sm text-ms-muted">Every invoice is paid.</p> : (
            <Table head={['Order', 'Customer', 'Salesperson', 'Invoice', 'Balance', 'Age']}>
              {d.rows.map((r) => (
                <tr key={r.order_id} className="border-t border-ms-line">
                  <td className="py-2 pr-3"><Link className="font-medium underline" href={`/orders/${r.order_id}`}>{r.order_number}</Link></td>
                  <td className="py-2 pr-3">{r.customer || '—'}</td>
                  <td className="py-2 pr-3">{r.salesperson || '—'}</td>
                  <td className="py-2 pr-3 whitespace-nowrap">{r.invoice} <span className="text-xs text-ms-muted">{shortDate(r.invoice_date)}</span></td>
                  <td className="py-2 pr-3 font-semibold">{money(r.balance)}</td>
                  <td className={`py-2 whitespace-nowrap ${r.days > 60 ? 'text-ms-bad' : r.days > 30 ? 'text-ms-warn' : ''}`}>{r.days} days</td>
                </tr>
              ))}
            </Table>
          )}
        </Card>
      </div>
      <Card title="Advances not yet received">
        {d.advances_due.length === 0 ? <p className="text-sm text-ms-muted">No booked order is waiting for its advance.</p> : (
          <Table head={['Order', 'Customer', 'Advance still due', 'Booked']}>
            {d.advances_due.map((r) => (
              <tr key={r.order_id} className="border-t border-ms-line">
                <td className="py-2 pr-3"><Link className="font-medium underline" href={`/orders/${r.order_id}`}>{r.order_number}</Link></td>
                <td className="py-2 pr-3">{r.customer || '—'}</td>
                <td className="py-2 pr-3">{money(r.due)}</td>
                <td className="py-2">{r.days} days ago</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
