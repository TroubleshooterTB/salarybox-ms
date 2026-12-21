'use client';

// Dispatch home: ready orders to pack, packed orders waiting for the invoice or payment, and orders cleared to leave.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Card, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { count, type DispatchOrder } from '@/lib/dispatch';

export default function DispatchHome() {
  const [rows, setRows] = useState<DispatchOrder[]>([]);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    supabase.from('dispatch_order_list').select('*').in('status', ['ready', 'in_production']).order('ready_at', { ascending: true, nullsFirst: false })
      .then(({ data }) => { setRows((data as DispatchOrder[]) || []); setLoaded(true); });
  }, []);

  const ready = rows.filter((r) => r.status === 'ready');
  const toPack = ready.filter((r) => r.boxes === 0);
  const waiting = ready.filter((r) => r.boxes > 0 && !r.gate.ok);
  const cleared = ready.filter((r) => r.boxes > 0 && r.gate.ok);
  const soon = useMemo(() => rows.filter((r) => r.status === 'in_production' && r.open_cards > 0 && r.open_cards <= 2), [rows]);

  const list = (items: DispatchOrder[], empty: string, extra: (r: DispatchOrder) => React.ReactNode) => items.length === 0
    ? <p className="text-sm text-ms-muted">{empty}</p>
    : (
      <Table head={['Order', 'Customer', 'Site', 'Ready', '']}>
        {items.map((r) => (
          <tr key={r.order_id} className="border-t border-ms-line">
            <td className="py-2 pr-3"><Link className="font-medium underline-offset-2 hover:underline" href={`/dispatch/${r.order_id}`}>{r.number}</Link>
              <div className="text-xs text-ms-muted">{r.salesperson_name}</div></td>
            <td className="py-2 pr-3">{r.contact_name}</td>
            <td className="py-2 pr-3">{r.site_city || '—'}{r.installation_needed && <span className="ml-2"><Badge tone="neutral">Install</Badge></span>}</td>
            <td className="py-2 pr-3 whitespace-nowrap">{r.ready_at ? when(r.ready_at, false) : '—'}</td>
            <td className="py-2 text-right">{extra(r)}</td>
          </tr>
        ))}
      </Table>
    );

  return (
    <>
      <PageHeader title="To pack and ship" subtitle="Orders made and checked: pack them, wait for the invoice and payment, then book the vehicle." />
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="To pack" value={String(toPack.length)} />
        <Stat label="Waiting for invoice or payment" value={String(waiting.length)} />
        <Stat label="Cleared to leave" value={String(cleared.length)} />
        <Stat label="Almost made" value={String(soon.length)} note="Two or fewer job cards left" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="grid gap-6">
          <Card title={`To pack (${toPack.length})`}>
            {list(toPack, 'Nothing to pack.', () => <Badge tone="accent">Pack</Badge>)}
          </Card>
          <Card title={`Packed, waiting (${waiting.length})`}>
            {list(waiting, 'Nothing waiting.', (r) => (
              <div className="flex flex-wrap justify-end gap-1">
                {r.gate.reasons.map((x) => <Badge key={x} tone="warn">{x}</Badge>)}
                {r.due && r.due.balance > 0 && <span className="text-xs text-ms-muted">{money(r.due.balance)} due</span>}
              </div>
            ))}
          </Card>
          <Card title={`Cleared to leave (${cleared.length})`}>
            {list(cleared, 'Nothing cleared yet.', (r) => (
              <span className="text-xs text-ms-muted">{r.boxes_out > 0 ? `${r.boxes_out} of ${r.boxes} boxes out` : count(r.boxes, 'box', 'boxes')}
                {r.gate.released && ' · let go by GM'}</span>
            ))}
          </Card>
          {soon.length > 0 && (
            <Card title={`Almost made (${soon.length})`}>
              {list(soon, '', (r) => <span className="text-xs text-ms-muted">{count(r.open_cards, 'job card', 'job cards')} left
                {r.forecast_date && ` · forecast ${shortDate(r.forecast_date)}`}</span>)}
            </Card>
          )}
        </div>
      )}
    </>
  );
}
