'use client';

// On the order page: what the factory has done for this order, per manufacturing order (MO), item by item with photos.
// Reads order_factory_items, which anyone who can see the order may read (no costs in it).
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge } from '@ms/ui/components';
import { Factory } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type ItemOutside, type MoItem, TRACKER_STEPS, WORK_STATUS, WORK_TONE, type WorkStatus, moProgress, plural } from '@/lib/factory';
import { when } from '@/lib/sales';
import ProductPhoto from '@/components/products/ProductPhoto';

interface Row extends MoItem {
  order_id: string; mo_number: string | null; part_no: number; mo_status: string; work_status: WorkStatus | null;
  work_status_note: string | null; deliver_by: string | null; sheet_synced_at: string | null; outside: ItemOutside | null;
}

const MARK: Record<string, [string, string]> = {
  done: ['✓', 'bg-ms-ok text-white'], in_progress: ['◐', 'bg-ms-warn/20 text-ms-warn'], hold: ['‖', 'bg-ms-bad/15 text-ms-bad'],
  pending: ['○', 'bg-ms-surface-2 text-ms-muted'],
};

export default function OrderFactoryProgress({ orderId, canOpenMo, photoFor }: {
  orderId: string; canOpenMo?: boolean; photoFor?: (itemName: string) => { own?: string | null; catalogue?: string | null } | null;
}) {
  const [rows, setRows] = useState<Row[] | null>(null);
  useEffect(() => {
    supabase.from('order_factory_items').select('*').eq('order_id', orderId).order('part_no').order('sort')
      .then(({ data }) => setRows((data as Row[]) || []));
  }, [orderId]);
  if (rows === null) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!rows.length) return (
    <div className="flex items-center gap-3 rounded-ms border border-dashed border-ms-line p-5 text-sm text-ms-muted">
      <Factory className="h-5 w-5" /> The factory has no item-by-item record for this order yet.
    </div>
  );
  const mos = [...new Map(rows.map((r) => [r.mo_id, r])).values()];
  return (
    <div className="space-y-5">
      {mos.map((m) => {
        const its = rows.filter((r) => r.mo_id === m.mo_id);
        const p = moProgress(its);
        const used = TRACKER_STEPS.filter(([k]) => its.some((i) => i.steps?.[k] && i.steps[k] !== 'na'));
        return (
          <section key={m.mo_id} className="rounded-ms border border-ms-line/70 bg-ms-surface shadow-ms">
            <header className="flex flex-wrap items-center justify-between gap-3 border-b border-ms-line/70 px-5 py-4">
              <div>
                <div className="flex items-center gap-2">
                  {canOpenMo ? <Link href={`/production/mo/${m.mo_id}`} className="text-[15px] font-bold hover:underline">{m.mo_number}</Link>
                    : <span className="text-[15px] font-bold">{m.mo_number}</span>}
                  {m.mo_status === 'done' ? <Badge tone="ok">Done</Badge> : m.work_status && <Badge tone={WORK_TONE[m.work_status]}>{WORK_STATUS[m.work_status]}</Badge>}
                </div>
                <p className="mt-0.5 text-xs text-ms-muted">
                  {p.ready} of {plural(p.total, 'item')} ready{m.deliver_by ? ` · deliver by ${when(m.deliver_by, false)}` : ''}
                  {m.sheet_synced_at ? ` · factory sheet ${when(m.sheet_synced_at, false)}` : ''}
                </p>
              </div>
              <div className="w-40">
                <div className="h-2 overflow-hidden rounded-full bg-ms-surface-2">
                  <div className="h-full rounded-full bg-ms-ok" style={{ width: `${p.total ? (p.ready / p.total) * 100 : 0}%` }} />
                </div>
              </div>
            </header>
            {(p.moving.length > 0 || p.held.length > 0 || m.work_status_note) && (
              <div className="space-y-1 border-b border-ms-line/70 bg-ms-surface-2/50 px-5 py-3 text-sm">
                {p.moving.length > 0 && <div>Being worked on: <b>{p.moving.map((x) => `${x.name} (${x.n})`).join(', ')}</b></div>}
                {p.held.length > 0 && <div className="text-ms-bad">Waiting: {p.held.map((x) => `${x.name} (${x.n})`).join(', ')}</div>}
                {m.work_status_note && <div className="text-xs text-ms-muted">{m.work_status_note}</div>}
              </div>
            )}
            <ul className="divide-y divide-ms-line/70">
              {its.map((i) => {
                const ph = photoFor?.(i.item_name);
                const ready = i.steps?.ready === 'done';
                return (
                  <li key={i.id} className="flex gap-4 px-5 py-3">
                    <ProductPhoto own={ph?.own} catalogue={ph?.catalogue} name={i.item_name} size="md" />
                    <div className="min-w-0 flex-1">
                      <div className="flex flex-wrap items-center gap-2">
                        <span className="font-semibold">{i.item_name}</span>
                        {i.qty != null && <span className="text-xs text-ms-muted">× {Number(i.qty)}</span>}
                        {ready && <Badge tone="ok">Ready</Badge>}
                      </div>
                      <div className="mt-2 flex flex-wrap gap-1">
                        {used.map(([k, label]) => {
                          const v = i.steps?.[k];
                          if (!v || v === 'na') return null;
                          const [sym, tone] = MARK[v] || ['•', 'bg-ms-surface-2 text-ms-muted'];
                          return <span key={k} className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold ${tone}`}>{sym} {label}</span>;
                        })}
                      </div>
                      {i.outside && Object.keys(i.outside).length > 0 && (
                        <div className="mt-1.5 text-xs text-ms-muted">
                          {[i.outside.cushion_maker && `Cushion by ${i.outside.cushion_maker}${i.outside.cushion === 'done' ? ' ✓' : ''}`,
                            i.outside.glass === 'needed' && `Glass${i.outside.glass_type ? `: ${i.outside.glass_type.toLowerCase()}` : ''}`,
                            i.outside.stone === 'needed' && `Stone${i.outside.stone_type ? `: ${i.outside.stone_type.toLowerCase()}` : ''}`,
                            i.outside.remark].filter(Boolean).join(' · ')}
                        </div>
                      )}
                    </div>
                  </li>
                );
              })}
            </ul>
          </section>
        );
      })}
    </div>
  );
}
