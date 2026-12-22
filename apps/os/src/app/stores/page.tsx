'use client';

// Stores, deliveries due: approved purchase orders the vendors still have to deliver, today's first.
// Tap one when the truck arrives to record what came in.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Input, Notice, PageHeader } from '@ms/ui/components';
import { ChevronRight, ClipboardCheck, PackageCheck, Truck, ArrowLeftRight } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { dueText, shortDate, type PoRow, type ReceiptLine, type StockCount, type Transfer } from '@/lib/purchase';

export default function DeliveriesDue() {
  const [pos, setPos] = useState<PoRow[]>([]);
  const [qc, setQc] = useState<ReceiptLine[]>([]);
  const [counts, setCounts] = useState<StockCount[]>([]);
  const [coming, setComing] = useState<Transfer[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const [p, r] = await Promise.all([
      supabase.from('purchase_order_list').select('*').in('status', ['approved', 'sent', 'partial']).order('due_date', { ascending: true, nullsFirst: false }).limit(500),
      supabase.from('goods_receipt_line_list').select('*').eq('qc_status', 'pending').limit(500),
    ]);
    const [c, t] = await Promise.all([
      supabase.from('stock_count_list').select('*').eq('status', 'open').limit(20),
      supabase.from('stock_transfer_list').select('*').eq('status', 'sent').limit(50),
    ]);
    setCounts(((c.data as StockCount[]) || []).filter((x) => x.to_count > 0));
    setComing((t.data as Transfer[]) || []);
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
      <PageHeader title="Deliveries due" subtitle="What vendors are bringing in. Tap one when it arrives to record what came." />
      <div className="mb-5 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Tile href="#list" icon={<Truck />} tone={dueToday ? 'bad' : 'neutral'} big={dueToday} label="Due today or late" sub={`${pos.length} expected in all`} />
        <Tile href="/stores/qc" icon={<PackageCheck />} tone={qc.length ? 'warn' : 'neutral'} big={qc.length} label="Waiting for quality check" sub="Check before use" />
        {counts.length > 0 && <Tile href="/stores/count" icon={<ClipboardCheck />} tone="warn" big={counts.reduce((n, c) => n + c.to_count, 0)}
          label="Items to count today" sub={counts.map((c) => c.location_name).join(', ')} />}
        {coming.length > 0 && <Tile href="/stores/transfers" icon={<ArrowLeftRight />} tone="neutral" big={coming.length}
          label={`Transfer${coming.length === 1 ? '' : 's'} on the way`} sub={coming.slice(0, 2).map((t) => `${t.number} to ${t.to_name}`).join(', ')} />}
      </div>
      <div id="list" /><Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search vendor or PO number" className="mb-3 w-full" />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>No deliveries expected.</Notice> : (
        <ul className="space-y-2">
          {shown.map((p) => (
            <li key={p.id}>
              <Link href={`/stores/receive/${p.id}`} className="flex items-center justify-between gap-3 rounded-ms border border-ms-line/70 bg-ms-surface p-4 shadow-ms active:bg-ms-bg">
                <span className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-full ${p.late ? 'bg-ms-bad-soft text-ms-bad' : 'bg-ms-surface-2 text-ms-muted'}`}><Truck className="h-5 w-5" /></span>
                <div className="min-w-0 flex-1">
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

/** A big tappable summary tile for the stores keeper's phone. */
function Tile({ href, icon, label, sub, big, tone }: { href: string; icon: React.ReactNode; label: string; sub: string; big: number; tone: 'bad' | 'warn' | 'neutral' }) {
  const t = tone === 'bad' ? 'bg-ms-bad-soft text-ms-bad' : tone === 'warn' ? 'bg-ms-warn-soft text-ms-warn' : 'bg-ms-surface-2 text-ms-muted';
  return (
    <Link href={href} className="flex items-center gap-3 rounded-ms border border-ms-line/70 bg-ms-surface p-4 shadow-ms transition hover:shadow-ms-lg">
      <span className={`flex h-11 w-11 shrink-0 items-center justify-center rounded-full [&>svg]:h-5 [&>svg]:w-5 ${t}`}>{icon}</span>
      <span className="min-w-0 flex-1">
        <span className="flex items-baseline gap-2"><span className="text-2xl font-extrabold text-ms-ink">{big}</span><span className="truncate text-sm font-bold text-ms-ink">{label}</span></span>
        <span className="block truncate text-xs text-ms-muted">{sub}</span>
      </span>
      <ChevronRight className="h-4 w-4 shrink-0 text-ms-muted" />
    </Link>
  );
}
