'use client';

// Kickoff board: booked orders waiting at the gate, ready ones first. The OM releases from the order page.

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import GateChips from '@/components/orders/GateChips';
import { PriorityRequests } from '@/components/production/PlanCards';
import { type OrderRow, orderRef } from '@/lib/orders';
import { ago, money, moneyShort } from '@/lib/sales';

const ready = (o: OrderRow) => o.advance_ok && o.po_ok && o.materials_ok && !!o.site_ok;

export default function Kickoff() {
  const { session } = useStore();
  const me = session?.user?.id;
  const access = useWorkspaceAccess();
  const [who, setWho] = useState<'mine' | 'all'>('mine');
  const [rows, setRows] = useState<OrderRow[] | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    const s = access.permissions.get('sales.orders:view');
    if (access.isSuperAdmin || (s && s !== 'own')) setWho('all');
  }, [access.permissions, access.isSuperAdmin]);

  useEffect(() => {
    (async () => {
      let q = supabase.from('sales_order_list').select('*').eq('status', 'booked');
      if (who === 'mine' && me) q = q.eq('salesperson_id', me);
      const { data, error: e } = await q.order('order_date').limit(300);
      if (e) setError(e.message);
      setRows((data as OrderRow[]) || []);
    })();
  }, [who, me]);

  const readyRows = (rows || []).filter(ready);
  const waiting = (rows || []).filter((o) => !ready(o));
  const advanceShort = (rows || []).reduce((a, o) => a + Math.max(Number(o.advance_due) - Number(o.paid_verified), 0), 0);

  return (
    <>
      <PageHeader title="Order start-up" subtitle="Booked orders wait here until the advance, client PO, materials and site details are all done."
        actions={
          <Select value={who} onChange={(e) => setWho(e.target.value as 'mine' | 'all')} className="w-auto">
            <option value="mine">My orders</option><option value="all">Everyone I can see</option>
          </Select>} />
      <div className="mb-4"><PriorityRequests /></div>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="space-y-5">
          <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
            <Stat label="Ready to release" value={readyRows.length} />
            <Stat label="Waiting" value={waiting.length} />
            <Stat label="Booked value" value={moneyShort(rows.reduce((a, o) => a + Number(o.amount_total), 0))} />
            <Stat label="Advance still to come" value={moneyShort(advanceShort)} />
          </div>
          <div className="grid gap-5 lg:grid-cols-2">
            <Card title={`Ready to release (${readyRows.length})`}>
              {readyRows.length === 0 ? <Empty text="No order has all four checks done yet." /> : <List rows={readyRows} />}
            </Card>
            <Card title={`Waiting on checks (${waiting.length})`}>
              {waiting.length === 0 ? <Empty text="Nothing waiting." /> : <List rows={waiting} />}
            </Card>
          </div>
        </div>
      )}
    </>
  );
}

function List({ rows }: { rows: OrderRow[] }) {
  return (
    <ul className="divide-y divide-ms-line">
      {rows.map((o) => (
        <li key={o.id} className="py-2.5">
          <Link href={`/orders/${o.id}`} className="block">
            <div className="flex items-start justify-between gap-3">
              <div className="min-w-0">
                <div className="truncate text-sm font-semibold">{orderRef(o)} · {o.contact_name || o.lead_title || '—'}</div>
                <div className="truncate text-xs text-ms-muted">
                  {[o.salesperson_name, o.site_city, `booked ${ago(o.created_at)}`].filter(Boolean).join(' · ')}
                </div>
              </div>
              <div className="shrink-0 text-right">
                <div className="text-sm font-semibold">{money(o.amount_total)}</div>
                {o.brand_code && <Badge>{o.brand_code}</Badge>}
              </div>
            </div>
            <div className="mt-1.5"><GateChips order={o} /></div>
          </Link>
        </li>
      ))}
    </ul>
  );
}

function Empty({ text }: { text: string }) {
  return <p className="py-4 text-center text-sm text-ms-muted">{text}</p>;
}
