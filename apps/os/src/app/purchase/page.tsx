'use client';

// The Purchase Manager's day: what to buy, purchase orders to approve, deliveries that are late, stock running low.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader, Stat } from '@ms/ui/components';
import { AlertTriangle, BadgeCheck, ShoppingCart, Truck } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import AutoDraftCard from '@/components/factory/AutoDraftCard';
import { dueText, PO_STATUS, PO_TONE, qty, shortDate, type ItemToBuy, type PoRow, type Rfq, type StockCount, type StockItem } from '@/lib/purchase';
import { CHALLAN_STATUS, CHALLAN_TONE, type Challan, type VendorScore } from '@/lib/outside';

export default function PurchaseDay() {
  const access = useWorkspaceAccess();
  const [reqs, setReqs] = useState<ItemToBuy[]>([]);
  const [pos, setPos] = useState<PoRow[]>([]);
  const [low, setLow] = useState<StockItem[]>([]);
  const [jw, setJw] = useState<Challan[]>([]);
  const [flagged, setFlagged] = useState<VendorScore[]>([]);
  const [counts, setCounts] = useState<StockCount[]>([]);
  const [rfqs, setRfqs] = useState<Rfq[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [r, p, s, j, f] = await Promise.all([
      supabase.from('purchase_request_list').select('*').eq('status', 'open').order('need_by', { ascending: true, nullsFirst: false }).limit(500),
      supabase.from('purchase_order_list').select('*').in('status', ['draft', 'to_approve', 'approved', 'sent', 'partial']).order('due_date', { ascending: true }).limit(500),
      supabase.from('stock_item_list').select('*').eq('below_min', true).limit(200),
      supabase.from('job_work_challan_list').select('*').in('status', ['to_approve', 'sent', 'partial']).limit(500),
      supabase.from('vendor_scorecard').select('*').eq('flagged', true).limit(50),
    ]);
    const [c, q] = await Promise.all([
      supabase.from('stock_count_list').select('*').eq('status', 'to_approve').order('count_date').limit(50),
      supabase.from('rfq_list').select('*').eq('status', 'open').order('created_at', { ascending: false }).limit(50),
    ]);
    setCounts((c.data as StockCount[]) || []);
    setRfqs((q.data as Rfq[]) || []);
    setJw((j.data as Challan[]) || []);
    setFlagged((f.data as VendorScore[]) || []);
    setReqs((r.data as ItemToBuy[]) || []);
    setPos((p.data as PoRow[]) || []);
    setLow((s.data as StockItem[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const plan = async () => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc('os_mrp_run');
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    const d = data as { new: number; updated: number; cancelled: number };
    setMsg({ tone: 'ok', text: d.new + d.updated + d.cancelled === 0 ? 'Nothing changed: the list of items to buy is up to date.'
      : `${d.new} new item${d.new === 1 ? '' : 's'} to buy, ${d.updated} quantit${d.updated === 1 ? 'y' : 'ies'} changed, ${d.cancelled} no longer needed.` });
    load();
  };

  const toApprove = pos.filter((p) => p.status === 'to_approve');
  const drafts = pos.filter((p) => p.status === 'draft');
  const late = pos.filter((p) => p.late);
  const notSent = pos.filter((p) => p.status === 'approved');
  const lateReqs = reqs.filter((r) => r.late);
  const jwApprove = jw.filter((c) => c.status === 'to_approve');
  const jwLate = jw.filter((c) => c.late);
  const datesChanged = pos.filter((p) => p.vendor_proposed_date && ['approved', 'sent', 'partial'].includes(p.status));
  const canEdit = access.can('purchase', 'edit');

  return (
    <>
      <PageHeader title="Purchase day"
        subtitle="What to buy today, purchase orders waiting for you, deliveries that are late and stock that is running low."
        actions={canEdit ? <Button onClick={plan} disabled={busy}>{busy ? 'Working it out…' : 'Work out what to buy now'}</Button> : undefined} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-5 grid grid-cols-2 gap-3 md:grid-cols-4">
        <Stat label="Items to buy" value={reqs.length} icon={<ShoppingCart />} tone={lateReqs.length ? 'bad' : reqs.length ? 'accent' : 'neutral'} note={lateReqs.length ? `${lateReqs.length} needed already` : 'none late'} />
        <Stat label="Waiting for approval" value={toApprove.length + jwApprove.length} icon={<BadgeCheck />} tone={toApprove.length + jwApprove.length ? 'warn' : 'neutral'} note={jwApprove.length ? `${jwApprove.length} job work` : undefined} />
        <Stat label="Late deliveries" value={late.length} icon={<Truck />} tone={late.length ? 'bad' : 'ok'} />
        <Stat label="Below minimum stock" value={low.length} icon={<AlertTriangle />} tone={low.length ? 'warn' : 'ok'} />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <div className="grid gap-4 lg:grid-cols-2">
          <Card title="Purchase orders waiting for approval">
            {toApprove.length === 0 ? <p className="text-sm text-ms-muted">None.</p> : <PoList rows={toApprove} />}
          </Card>
          <Card title="Late deliveries" actions={<Link href="/purchase/orders" className="text-sm font-semibold text-ms-accent">All orders</Link>}>
            {late.length === 0 ? <p className="text-sm text-ms-muted">Nothing late.</p> : <PoList rows={late} />}
          </Card>
          <Card title="Items to buy" actions={<Link href="/purchase/requests" className="text-sm font-semibold text-ms-accent">Make purchase orders</Link>}>
            {reqs.length === 0 ? <p className="text-sm text-ms-muted">Nothing to buy. New items appear when an order&apos;s materials list is locked.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {reqs.slice(0, 8).map((r) => (
                  <li key={r.id} className="flex items-center justify-between gap-3 py-2">
                    <div className="min-w-0">
                      <div className="truncate font-semibold">{r.item_name}{r.shade_code ? <span className="font-normal text-ms-muted"> · {r.shade_code}</span> : null}</div>
                      <div className="text-xs text-ms-muted">{r.order_number ? `For ${r.order_number}` : 'For stock'}{r.vendor_name ? ` · ${r.vendor_name}` : ' · no vendor yet'}</div>
                    </div>
                    <div className="shrink-0 text-right">
                      <div className="font-semibold">{qty(r.qty, r.unit)}</div>
                      <div className={`text-xs ${r.late ? 'text-ms-bad' : 'text-ms-muted'}`}>{r.need_by ? 'needed ' + dueText(r.need_by) : ''}</div>
                    </div>
                  </li>
                ))}
                {reqs.length > 8 && <li className="py-2 text-xs text-ms-muted">and {reqs.length - 8} more</li>}
              </ul>
            )}
          </Card>
          <Card title="Stock below its minimum" actions={<Link href="/purchase/items" className="text-sm font-semibold text-ms-accent">Stock items</Link>}>
            {low.length === 0 ? <p className="text-sm text-ms-muted">Nothing is below its minimum.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {low.map((i) => (
                  <li key={i.id}><Link href={`/purchase/items/${i.id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
                    <span className="truncate font-semibold">{i.name}</span>
                    <span className="shrink-0 text-xs text-ms-muted">{qty(i.store_qty, i.unit)} in store · minimum {qty(i.reorder_min, i.unit)}</span>
                  </Link></li>
                ))}
              </ul>
            )}
          </Card>
          <Card title="Count differences to approve" actions={<Link href="/purchase/counts" className="text-sm font-semibold text-ms-accent">All counts</Link>}>
            {counts.length === 0 ? <p className="text-sm text-ms-muted">No differences waiting. Small ones are posted on their own.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {counts.map((c) => (
                  <li key={c.id}><Link href={`/purchase/counts/${c.id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
                    <div className="min-w-0"><div className="truncate font-semibold">{c.location_name}</div>
                      <div className="text-xs text-ms-muted">{c.number} · {shortDate(c.count_date)}{c.submitted_by_name ? ' · counted by ' + c.submitted_by_name : ''}</div></div>
                    <Badge tone="warn">{c.to_approve} to approve</Badge>
                  </Link></li>
                ))}
              </ul>
            )}
          </Card>
          <Card title="Quote requests" actions={<Link href="/purchase/quotes" className="text-sm font-semibold text-ms-accent">All quote requests</Link>}>
            {rfqs.length === 0 ? <p className="text-sm text-ms-muted">No open quote requests.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {rfqs.map((r) => (
                  <li key={r.id}><Link href={`/purchase/quotes/${r.id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
                    <div className="min-w-0"><div className="truncate font-semibold">{r.item_name}</div>
                      <div className="text-xs text-ms-muted">{r.number} · {qty(r.qty, r.unit || '')}{r.need_by ? ' · needed ' + dueText(r.need_by) : ''}</div></div>
                    <Badge tone={r.quote_count >= 2 ? 'ok' : 'neutral'}>{r.quote_count} of {r.vendor_count} quoted</Badge>
                  </Link></li>
                ))}
              </ul>
            )}
          </Card>
          <AutoDraftCard canRun={canEdit} onDone={load} />
          <Card title="Job work to approve or chase" actions={<Link href="/purchase/outside" className="text-sm font-semibold text-ms-accent">All job work</Link>}>
            {jwApprove.length + jwLate.length === 0 ? <p className="text-sm text-ms-muted">Nothing waiting and nothing late.</p> : (
              <ul className="divide-y divide-ms-line text-sm">
                {[...jwApprove, ...jwLate].map((c) => (
                  <li key={c.id}><Link href={`/purchase/outside/${c.id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
                    <div className="min-w-0">
                      <div className="truncate font-semibold">{c.vendor_name}</div>
                      <div className="text-xs text-ms-muted">{c.number || 'Not numbered'} · {c.work_centre_name} · {Number(c.pieces)} pieces{c.sees_rates && c.flags.length ? ' · ' + c.flags[0] : ''}</div>
                    </div>
                    <Badge tone={c.late ? 'bad' : CHALLAN_TONE[c.status]}>{c.late ? dueText(c.due_back) : CHALLAN_STATUS[c.status]}</Badge>
                  </Link></li>
                ))}
              </ul>
            )}
          </Card>
          {(datesChanged.length > 0 || flagged.length > 0) && (
            <Card title="Vendors to talk to">
              <ul className="divide-y divide-ms-line text-sm">
                {datesChanged.map((p) => (
                  <li key={p.id}><Link href={`/purchase/orders/${p.id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
                    <div className="min-w-0"><div className="truncate font-semibold">{p.vendor_name}</div>
                      <div className="text-xs text-ms-muted">{p.number} · asks for {shortDate(p.vendor_proposed_date)}{p.vendor_note ? ` · “${p.vendor_note}”` : ''}</div></div>
                    <Badge tone="warn">New date</Badge>
                  </Link></li>
                ))}
                {flagged.map((v) => (
                  <li key={v.vendor_id}><Link href={`/purchase/vendors?open=${v.vendor_id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
                    <div className="min-w-0"><div className="truncate font-semibold">{v.vendor_name}</div>
                      <div className="text-xs text-ms-muted">On time {v.on_time_pct == null ? '—' : Math.round(Number(v.on_time_pct)) + '%'}{v.open_late ? ` · ${v.open_late} late now` : ''}</div></div>
                    <Badge tone="bad">Below the mark</Badge>
                  </Link></li>
                ))}
              </ul>
            </Card>
          )}
          {(drafts.length > 0 || notSent.length > 0) && (
            <Card title="Still with you">
              <p className="mb-2 text-xs text-ms-muted">Drafts to finish and approved orders not yet sent to the vendor.</p>
              <PoList rows={[...drafts, ...notSent]} />
            </Card>
          )}
        </div>
      )}
    </>
  );
}

function PoList({ rows }: { rows: PoRow[] }) {
  return (
    <ul className="divide-y divide-ms-line text-sm">
      {rows.map((p) => (
        <li key={p.id}><Link href={`/purchase/orders/${p.id}`} className="flex items-center justify-between gap-3 py-2 hover:text-ms-accent">
          <div className="min-w-0">
            <div className="truncate font-semibold">{p.vendor_name}</div>
            <div className="text-xs text-ms-muted">{p.number || 'Draft'} · {p.line_count} line{p.line_count === 1 ? '' : 's'}
              {p.due_date ? ` · due ${shortDate(p.due_date)}` : ''}{p.flags.length ? ` · ${p.flags.length} to look at` : ''}</div>
          </div>
          <Badge tone={p.late ? 'bad' : PO_TONE[p.status]}>{p.late ? dueText(p.due_date) : PO_STATUS[p.status]}</Badge>
        </Link></li>
      ))}
    </ul>
  );
}
