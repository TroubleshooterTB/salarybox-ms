'use client';

// "My day" cards from the daily plan: delay messages the salesperson must send, and priority requests for Operations.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { shortDate } from '@/lib/purchase';
import type { DelayNotice, OrderPromise } from '@/lib/plan';

export function DelaysToSend({ me }: { me: string }) {
  const [rows, setRows] = useState<DelayNotice[]>([]);
  useEffect(() => {
    supabase.from('order_delay_notice_list').select('*').eq('status', 'draft').eq('salesperson_id', me).order('created_at')
      .then(({ data }) => setRows((data as DelayNotice[]) || []));
  }, [me]);
  if (rows.length === 0) return null;
  return (
    <Card title={`Tell customers about a later date (${rows.length})`}>
      <p className="mb-2 text-xs text-ms-muted">The factory forecast is now after the date you promised. A message is ready on each order.</p>
      <ul className="divide-y divide-ms-line text-sm">
        {rows.map((n) => (
          <li key={n.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
            <Link href={`/orders/${n.order_id}`} className="font-medium underline">{n.order_number}{n.contact_name ? ` · ${n.contact_name}` : ''}</Link>
            <span className="flex items-center gap-2 text-xs">
              <span>{shortDate(n.promised_date)} → <b className="text-ms-bad">{shortDate(n.forecast_date)}</b></span>
              {n.escalated_at && <Badge tone="bad">Sales Head told</Badge>}
            </span>
          </li>
        ))}
      </ul>
    </Card>
  );
}

export function PriorityRequests() {
  const [rows, setRows] = useState<OrderPromise[]>([]);
  useEffect(() => {
    supabase.from('order_promise_list').select('*').eq('priority', 'requested').eq('can_decide', true).order('priority_requested_at')
      .then(({ data }) => setRows((data as OrderPromise[]) || []));
  }, []);
  if (rows.length === 0) return null;
  return (
    <Card title={`Priority asked for (${rows.length})`}>
      <p className="mb-2 text-xs text-ms-muted">Open the order to see which other orders would be later, then decide.</p>
      <ul className="divide-y divide-ms-line text-sm">
        {rows.map((p) => (
          <li key={p.order_id} className="flex flex-wrap items-center justify-between gap-2 py-2">
            <Link href={`/orders/${p.order_id}`} className="font-medium underline">{p.number}{p.contact_name ? ` · ${p.contact_name}` : ''}</Link>
            <span className="text-xs text-ms-muted">{p.priority_reason} · {p.priority_requested_by_name}</span>
          </li>
        ))}
      </ul>
    </Card>
  );
}
