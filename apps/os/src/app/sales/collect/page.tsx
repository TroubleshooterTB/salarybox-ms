'use client';

// Payments to collect: advances and balances still to come on my orders (or everyone's, for managers and Accounts),
// with a ready WhatsApp reminder. The orders that are due a reminder come first, biggest amount first.
import { useState } from 'react';
import { Card, EmptyState, Notice, PageHeader, Stat } from '@ms/ui/components';
import { CheckCircle2 } from 'lucide-react';
import { ChaseItem, useChaseList } from '@/components/sales/PaymentChase';
import { moneyShort } from '@/lib/sales';

export default function CollectPage() {
  const [all, setAll] = useState(false);
  const [show, setShow] = useState<'due' | 'advance' | 'balance' | 'all'>('due');
  const { rows, error, load } = useChaseList(all);
  const list = (rows || []).filter((r) => show === 'all' || (show === 'due' ? r.due_now : r.kind === show));
  const sum = (k?: 'advance' | 'balance') => (rows || []).filter((r) => !k || r.kind === k).reduce((a, r) => a + r.amount, 0);
  const chip = (k: typeof show, label: string) => (
    <button key={k} type="button" onClick={() => setShow(k)}
      className={`rounded-full px-3 py-1 text-sm font-semibold ${show === k ? 'bg-ms-ink text-ms-surface' : 'border border-ms-line text-ms-muted hover:text-ms-ink'}`}>{label}</button>
  );
  return (
    <>
      <PageHeader title="Payments to collect" subtitle="Advances and balances still to come, with a ready WhatsApp reminder in the customer's language. Each reminder is noted on the order." />
      <div className="mb-4 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="To collect" value={moneyShort(sum())} />
        <Stat label="Advances" value={moneyShort(sum('advance'))} />
        <Stat label="Balances" value={moneyShort(sum('balance'))} />
        <Stat label="Reminders due today" value={String((rows || []).filter((r) => r.due_now).length)} />
      </div>
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {chip('due', 'Due a reminder')}{chip('advance', 'Advances')}{chip('balance', 'Balances')}{chip('all', 'All')}
        <label className="ml-auto flex items-center gap-2 text-sm">
          <input type="checkbox" className="h-5 w-5" checked={all} onChange={(e) => setAll(e.target.checked)} />
          Everyone&apos;s orders I can see
        </label>
      </div>
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <Card>
        {rows === null ? <p className="text-sm text-ms-muted">Loading…</p>
          : list.length === 0 ? <EmptyState icon={<CheckCircle2 />} title={show === 'due' ? 'No reminders due' : 'Nothing to collect here'}>
              {show === 'due' && rows.length ? 'Every customer has had a reminder in the last few days.' : 'No orders owe money in this list.'}</EmptyState>
          : list.map((r) => <ChaseItem key={r.order_id + r.kind} r={r} showOwner={all} onDone={load} />)}
      </Card>
      <p className="mt-3 text-xs text-ms-muted">A reminder comes back on the list 3 days after the last one, until the money is paid. Orders brought over from Odoo are left out.</p>
    </>
  );
}
