'use client';

// Architect and designer fees: each order referred by an architect, the agreed fee, and whether it is due.
// A fee falls due once the client has paid in full; Accounts records the payment on the architect's account.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, PageHeader, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, moneyShort } from '@/lib/sales';

interface Fee {
  order_id: string; number: string | null; customer: string | null; architect: string; architect_contact_id: string;
  amount_untaxed: number; architect_fee_pct: number | null; fee: number; customer_paid: boolean; fee_due: boolean;
}

export default function FeesPage() {
  const [rows, setRows] = useState<Fee[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<'due' | 'waiting' | 'all'>('due');
  useEffect(() => {
    supabase.from('architect_fee_list').select('*').order('number', { ascending: false }).limit(500)
      .then(({ data }) => { setRows((data as Fee[]) || []); setLoaded(true); });
  }, []);
  const shown = useMemo(() => rows.filter((r) => tab === 'all' || (tab === 'due' ? r.fee_due : !r.fee_due)), [rows, tab]);
  return (
    <>
      <PageHeader title="Collaborations" subtitle="What we pass on to architects, designers and other collaborators for the orders they bring. It is due once the client has paid in full." />
      <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-3">
        <Stat label="Due to collaborators" value={moneyShort(rows.filter((r) => r.fee_due).reduce((s, r) => s + Number(r.fee), 0))} />
        <Stat label="Waiting for the client to pay" value={moneyShort(rows.filter((r) => !r.fee_due).reduce((s, r) => s + Number(r.fee), 0))} />
        <Stat label="Referred orders" value={rows.length} />
      </div>
      <div className="mb-4 flex gap-2">
        {(['due', 'waiting', 'all'] as const).map((t) => (
          <Button key={t} size="sm" variant={tab === t ? 'primary' : 'ghost'} onClick={() => setTab(t)}>
            {t === 'due' ? 'Due' : t === 'waiting' ? 'Client still paying' : 'All'}
          </Button>
        ))}
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Card><p className="text-sm text-ms-muted">Nothing here.</p></Card> : (
        <Table head={['Order', 'Client', 'Collaborator', 'Order before GST', 'Collaboration', '']}>
          {shown.map((r) => (
            <tr key={r.order_id} className="border-t border-ms-line">
              <td className="py-2 pr-3"><Link className="underline" href={`/orders/${r.order_id}`}>{r.number}</Link></td>
              <td className="py-2 pr-3">{r.customer || '—'}</td>
              <td className="py-2 pr-3"><Link className="underline" href={`/network/${r.architect_contact_id}`}>{r.architect}</Link></td>
              <td className="py-2 pr-3">{money(r.amount_untaxed)}</td>
              <td className="py-2 pr-3">{money(r.fee)}{r.architect_fee_pct != null && <span className="text-xs text-ms-muted"> ({r.architect_fee_pct}%)</span>}</td>
              <td className="py-2 pr-3">{r.fee_due ? <Badge tone="warn">Due</Badge> : <Badge tone="neutral">{r.customer_paid ? 'Due tonight' : 'Client paying'}</Badge>}</td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
