'use client';

// On the order page: what the factory has done for this order, per manufacturing order (MO), from the factory's
// step ticks. Shown only to people who can see MOs.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { type MoItem, type MoRow, WORK_STATUS, WORK_TONE, moProgress, moTitle, plural } from '@/lib/factory';

export default function OrderFactoryProgress({ orderId }: { orderId: string }) {
  const [mos, setMos] = useState<MoRow[]>([]);
  const [items, setItems] = useState<MoItem[]>([]);
  useEffect(() => {
    (async () => {
      const { data } = await supabase.from('mo_list').select('*').eq('order_id', orderId).order('part_no');
      const m = (data as MoRow[]) || [];
      setMos(m);
      if (m.length) {
        const it = await supabase.from('mo_item_list').select('id, mo_id, item_name, steps').in('mo_id', m.map((x) => x.id));
        setItems((it.data as MoItem[]) || []);
      }
    })();
  }, [orderId]);
  if (!mos.length) return null;
  return (
    <Card title="In the factory">
      <div className="space-y-3 text-sm">
        {mos.map((m) => {
          const p = moProgress(items.filter((i) => i.mo_id === m.id));
          return (
            <div key={m.id} className="rounded-ms border border-ms-line p-3">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <Link href={`/production/mo/${m.id}`} className="font-semibold hover:underline">{moTitle(m)}</Link>
                {m.work_status && <Badge tone={WORK_TONE[m.work_status]}>{WORK_STATUS[m.work_status]}</Badge>}
              </div>
              {p.total > 0 ? (
                <div className="mt-1 space-y-0.5">
                  <div><b>{p.ready} of {plural(p.total, 'item')}</b> ready</div>
                  {p.moving.length > 0 && <div>In progress: {p.moving.map((x) => x.name).join(', ')}</div>}
                  {p.held.length > 0 && <div className="text-ms-bad">Waiting: {p.held.map((x) => x.name).join(', ')}</div>}
                  {p.slowest && <div className="text-xs text-ms-muted">Slowest: {p.slowest.name}{p.slowest.lastDone ? `, done up to ${p.slowest.lastDone}` : ', not started'}</div>}
                </div>
              ) : m.cards ? <div className="mt-1">{m.cards_done} of {m.cards} making steps done</div> : <div className="mt-1 text-ms-muted">Not started</div>}
              {m.work_status_note && <div className="mt-1 text-xs text-ms-muted">{m.work_status_note}</div>}
            </div>
          );
        })}
      </div>
    </Card>
  );
}
