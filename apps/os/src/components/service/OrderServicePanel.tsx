'use client';

// "After-sales" on the order page: the service tickets of this order and a way to open a new one once it has left.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { when } from '@/lib/sales';
import { STATUS, type TicketRow } from '@/lib/service';

export default function OrderServicePanel({ orderId }: { orderId: string }) {
  const [rows, setRows] = useState<TicketRow[] | null>(null);
  useEffect(() => {
    supabase.from('service_ticket_list').select('*').eq('order_id', orderId).order('created_at', { ascending: false })
      .then(({ data, error }) => setRows(error ? [] : (data as TicketRow[]) || []));
  }, [orderId]);
  if (rows === null) return null;
  return (
    <Card title="After-sales" actions={<Link href={`/service?order=${orderId}`}><Button size="sm" variant="ghost">Open a ticket</Button></Link>}>
      {rows.length === 0 ? <p className="text-sm text-ms-muted">No service tickets on this order.</p> : (
        <ul className="divide-y divide-ms-line text-sm">
          {rows.map((t) => (
            <li key={t.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
              <span><Link className="font-medium underline" href={`/service/${t.id}`}>{t.number}</Link> · {t.title}</span>
              <span className="flex items-center gap-2"><Badge tone={STATUS[t.status].tone}>{STATUS[t.status].label}</Badge>
                <span className="text-xs text-ms-muted">{when(t.created_at)}</span></span>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}
