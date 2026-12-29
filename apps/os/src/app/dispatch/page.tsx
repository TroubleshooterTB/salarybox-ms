'use client';

// Dispatch home: ready orders to pack, packed orders waiting for the invoice or payment, and orders cleared to leave.
import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Card, PageHeader, Stat } from '@ms/ui/components';
import { ChevronRight, Factory, Hourglass, Package, PackageOpen, Truck } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { count, type DispatchOrder } from '@/lib/dispatch';
import ProductStrip from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';

export default function DispatchHome() {
  const [rows, setRows] = useState<DispatchOrder[]>([]);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    allPages(() => supabase.from('dispatch_order_list').select('*').in('status', ['ready', 'in_production']).order('ready_at', { ascending: true, nullsFirst: false }).order('order_id'))
      .then(({ data }) => { setRows((data as DispatchOrder[]) || []); setLoaded(true); });
  }, []);

  const photos = useLinePhotos('orders', rows.map((r) => r.order_id));
  const ready = rows.filter((r) => r.status === 'ready');
  const toPack = ready.filter((r) => r.boxes === 0);
  const waiting = ready.filter((r) => r.boxes > 0 && !r.gate.ok);
  const cleared = ready.filter((r) => r.boxes > 0 && r.gate.ok);
  const soon = useMemo(() => rows.filter((r) => r.status === 'in_production' && r.open_cards > 0 && r.open_cards <= 2), [rows]);

  const list = (items: DispatchOrder[], empty: string, icon: React.ReactNode, tone: string, next: (r: DispatchOrder) => React.ReactNode) => items.length === 0
    ? <p className="text-sm text-ms-muted">{empty}</p>
    : (
      <ul className="divide-y divide-ms-line/70">
        {items.map((r) => (
          <li key={r.order_id}>
            <Link href={`/dispatch/${r.order_id}`} className="-mx-2 flex items-center gap-3 rounded-[12px] px-2 py-3 hover:bg-ms-surface-2">
              <span className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-full [&>svg]:h-5 [&>svg]:w-5 ${tone}`}>{icon}</span>
              <span className="min-w-0 flex-1">
                <span className="block truncate font-bold text-ms-ink">{r.contact_name}<span className="ml-2 text-xs font-normal text-ms-muted">{r.number}</span></span>
                <span className="block truncate text-xs text-ms-muted">{r.site_city || 'No site yet'}{r.installation_needed ? ' · with installation' : ''}
                  {r.ready_at ? ` · ready ${when(r.ready_at, false)}` : ''} · {r.salesperson_name}</span>
                <ProductStrip lines={photos[r.order_id]} />
              </span>
              <span className="hidden shrink-0 text-right sm:block">{next(r)}</span>
              <ChevronRight className="h-4 w-4 shrink-0 text-ms-muted" />
            </Link>
          </li>
        ))}
      </ul>
    );

  return (
    <>
      <PageHeader title="To pack and ship" subtitle="Pack what is ready, wait for the invoice and payment, then book the vehicle." />
      <div className="mb-6 grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="To pack" value={String(toPack.length)} icon={<PackageOpen />} tone={toPack.length ? 'accent' : 'neutral'} />
        <Stat label="Waiting for invoice or payment" value={String(waiting.length)} icon={<Hourglass />} tone={waiting.length ? 'warn' : 'neutral'} />
        <Stat label="Cleared to leave" value={String(cleared.length)} icon={<Truck />} tone={cleared.length ? 'ok' : 'neutral'} />
        <Stat label="Almost made" value={String(soon.length)} icon={<Factory />} note="Two or fewer job cards left" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="grid gap-6">
          <Card title={`To pack (${toPack.length})`} subtitle="Made and checked. Open one to add its boxes and print the labels.">
            {list(toPack, 'Nothing to pack.', <PackageOpen />, 'bg-ms-accent-soft text-ms-accent', () => <span className="text-sm font-bold text-ms-accent">Pack it →</span>)}
          </Card>
          <Card title={`Packed, waiting (${waiting.length})`} subtitle="Packed. These can leave once the invoice is issued and the payment is in.">
            {list(waiting, 'Nothing waiting.', <Hourglass />, 'bg-ms-warn-soft text-ms-warn', (r) => (
              <div className="flex flex-wrap justify-end gap-1">
                {r.gate.reasons.map((x) => <Badge key={x} tone="warn">{x}</Badge>)}
                {r.due && r.due.balance > 0 && <span className="text-xs text-ms-muted">{money(r.due.balance)} due</span>}
              </div>
            ))}
          </Card>
          <Card title={`Cleared to leave (${cleared.length})`} subtitle="Everything is in order. Book the vehicle and scan the boxes as they load.">
            {list(cleared, 'Nothing cleared yet.', <Truck />, 'bg-ms-ok-soft text-ms-ok', (r) => (
              <span className="text-xs text-ms-muted"><span className="block text-sm font-bold text-ms-ok">Book vehicle →</span>{r.boxes_out > 0 ? `${r.boxes_out} of ${r.boxes} boxes out` : count(r.boxes, 'box', 'boxes')}
                {r.gate.released && ' · let go by GM'}</span>
            ))}
          </Card>
          {soon.length > 0 && (
            <Card title={`Almost made (${soon.length})`}>
              {list(soon, '', <Package />, 'bg-ms-surface-2 text-ms-muted', (r) => <span className="text-xs text-ms-muted">{count(r.open_cards, 'job card', 'job cards')} left
                {r.forecast_date && ` · forecast ${shortDate(r.forecast_date)}`}</span>)}
            </Card>
          )}
        </div>
      )}
    </>
  );
}
