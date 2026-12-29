'use client';

// Balances to collect: made orders that still owe money, oldest first, with storage charges once the free days are over.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, when } from '@/lib/sales';
import { count, type DispatchOrder } from '@/lib/dispatch';

export default function Balances() {
  const [rows, setRows] = useState<DispatchOrder[]>([]);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    allPages(() => supabase.from('dispatch_order_list').select('*').in('status', ['ready', 'dispatched', 'delivered']).order('ready_at').order('order_id'))
      .then(({ data }) => { setRows(((data as DispatchOrder[]) || []).filter((r) => r.due && r.due.balance > 1)); setLoaded(true); });
  }, []);
  const total = rows.reduce((a, r) => a + (r.due?.balance || 0), 0);
  const storage = rows.reduce((a, r) => a + (r.due?.storage.total || 0), 0);
  const days = (iso: string | null) => (iso ? Math.floor((Date.now() - new Date(iso).getTime()) / 864e5) : 0);

  return (
    <>
      <PageHeader title="Balances to collect" subtitle="Orders that are made but not fully paid. Pay-first customers cannot get their goods until this is zero." />
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-3">
        <Stat label="Orders" value={String(rows.length)} />
        <Stat label="To collect" value={money(total)} />
        <Stat label="Of which storage charges" value={money(storage)} />
      </div>
      <Card>
        {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing to collect.</p> : (
          <Table head={['Order', 'Customer', 'Ready for', 'Paid', 'Storage', 'Balance', '']}>
            {rows.map((r) => (
              <tr key={r.order_id} className="border-t border-ms-line">
                <td className="py-2 pr-3"><Link className="font-medium hover:underline" href={`/orders/${r.order_id}`}>{r.number}</Link>
                  <div className="text-xs text-ms-muted">{r.salesperson_name}</div></td>
                <td className="py-2 pr-3">{r.contact_name}<div className="text-xs text-ms-muted">{r.site_city}</div></td>
                <td className="py-2 pr-3 whitespace-nowrap">{count(days(r.ready_at), 'day', 'days')}<div className="text-xs text-ms-muted">since {when(r.ready_at, false)}</div></td>
                <td className="py-2 pr-3">{money(r.due?.paid)}{r.due && r.due.pending > 0 && <div className="text-xs text-ms-warn">{money(r.due.pending)} to check</div>}</td>
                <td className="py-2 pr-3">{r.due && r.due.storage.total > 0 ? <span className="text-ms-warn">{money(r.due.storage.total)}<div className="text-xs">{count(r.due.storage.days, 'day', 'days')}</div></span> : '—'}</td>
                <td className="py-2 pr-3 font-semibold">{money(r.due?.balance)}</td>
                <td className="py-2 text-right">{r.status !== 'ready' ? <Badge tone="bad">{r.status === 'dispatched' ? 'Left unpaid' : 'Delivered unpaid'}</Badge>
                  : r.gate.pay_first ? <Badge tone="warn">Pay first</Badge> : <Badge tone="neutral">As per terms</Badge>}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
    </>
  );
}
