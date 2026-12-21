'use client';

// For one order: each outside-work step (coating, cushions, wood work…) and where it stands: not sent yet,
// at which vendor and due when, back, or rejected. No rates.

import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { shortDate } from '@/lib/purchase';
import { outsideStatusText, type OrderOutsideWork } from '@/lib/outside';

export default function OutsideWorkStatus({ orderId }: { orderId: string }) {
  const [rows, setRows] = useState<OrderOutsideWork[] | null>(null);
  useEffect(() => {
    supabase.from('order_outside_work').select('*').eq('order_id', orderId).neq('status', 'cancelled').order('send_by', { ascending: true, nullsFirst: false })
      .then(({ data }) => setRows((data as OrderOutsideWork[]) || []));
  }, [orderId]);
  if (!rows || rows.length === 0) return null;
  const back = rows.filter((r) => r.status === 'back').length;
  const late = rows.filter((r) => r.late).length;
  return (
    <Card title="Outside work" actions={back === rows.length ? <Badge tone="ok">All back</Badge> : late ? <Badge tone="bad">{late} late</Badge> : <Badge>{back} of {rows.length} back</Badge>}>
      <ul className="divide-y divide-ms-line text-sm">
        {rows.map((r) => {
          const st = outsideStatusText(r, shortDate);
          return (
            <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
              <div className="min-w-0">
                <div className="font-semibold">{r.work_centre_name}</div>
                <div className="text-xs text-ms-muted">{Number(r.qty)} × {r.description}</div>
              </div>
              <Badge tone={st.tone}>{st.text}</Badge>
            </li>
          );
        })}
      </ul>
    </Card>
  );
}
