'use client';

// Stores, deliveries due: approved purchase orders the vendors still have to deliver, today's first.
// Tap one when the truck arrives to record what came in.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { dueText, shortDate, type PoRow, type ReceiptLine } from '@/lib/purchase';

export default function DeliveriesDue() {
  const [pos, setPos] = useState<PoRow[]>([]);
  const [qc, setQc] = useState<ReceiptLine[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const [p, r] = await Promise.all([
      supabase.from('purchase_order_list').select('*').in('status', ['approved', 'sent', 'partial']).order('due_date', { ascending: true, nullsFirst: false }).limit(500),
      supabase.from('goods_receipt_line_list').select('*').eq('qc_status', 'pending').limit(500),
    ]);
    setPos((p.data as PoRow[]) || []);
    setQc((r.data as ReceiptLine[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const today = new Date().toISOString().slice(0, 10);
  const s = q.trim().toLowerCase();
  const shown = pos.filter((p) => !s || [p.number, p.vendor_name].some((x) => x?.toLowerCase().includes(s)));
  const dueToday = pos.filter((p) => p.due_date && p.due_date <= today).length;

  return (
    <>
      <PageHeader title="Deliveries due" subtitle="Purchase orders the vendors still have to deliver. When goods arrive, open the order and record what came in: it waits for a quality check before it can be used." />
      <div className="mb-4 grid grid-cols-3 gap-3">
        <Stat label="Due today or late" value={dueToday} />
        <Stat label="Expected" value={pos.length} />
        <Stat label="Waiting for quality check" value={<Link href="/stores/qc" className="hover:text-ms-accent">{qc.length}</Link>} />
      </div>
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search vendor or PO number" className="mb-3 w-full" />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>No deliveries expected.</Notice> : (
        <ul className="space-y-2">
          {shown.map((p) => (
            <li key={p.id}>
              <Link href={`/stores/receive/${p.id}`} className="flex items-center justify-between gap-3 rounded-ms border border-ms-line bg-ms-surface p-4 active:bg-ms-bg">
                <div className="min-w-0">
                  <div className="truncate text-base font-bold">{p.vendor_name}</div>
                  <div className="text-xs text-ms-muted">{p.number} · {p.line_count} item{p.line_count === 1 ? '' : 's'}{p.status === 'partial' ? ' · partly delivered' : ''}</div>
                </div>
                <div className="shrink-0 text-right">
                  {p.due_date ? <Badge tone={p.late ? 'bad' : p.due_date === today ? 'warn' : 'neutral'}>{p.due_date === today ? 'Today' : p.late ? dueText(p.due_date) : shortDate(p.due_date)}</Badge> : <Badge>No date</Badge>}
                  <div className="mt-1 text-xs font-semibold text-ms-accent">Receive →</div>
                </div>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
