'use client';

// One order: the four kickoff checks with their actions (payments, client PO, material approval, site details),
// release (OM; GM/MD may override with a reason), cancel (GM/MD exception), items, timeline and files.
// Every action is checked again on the server.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { Steps } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type Attachment, openAttachment } from '@/lib/files';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import Attachments from '@/components/os/Attachments';
import FileButton from '@/components/orders/FileButton';
import OrderKickoff from '@/components/orders/OrderKickoff';
import MoForOrders from '@/components/factory/MoForOrders';
import OrderFactoryProgress from '@/components/factory/OrderFactoryProgress';
import MaterialStatus from '@/components/purchase/MaterialStatus';
import OutsideWorkStatus from '@/components/purchase/OutsideWorkStatus';
import OrderProgress from '@/components/production/OrderProgress';
import OrderRealCost from '@/components/production/OrderRealCost';
import OrderPlanPanel from '@/components/production/OrderPlanPanel';
import OrderDispatchPanel from '@/components/dispatch/OrderDispatchPanel';
import OrderCustomerPanel from '@/components/dispatch/OrderCustomerPanel';
import OrderServicePanel from '@/components/service/OrderServicePanel';
import OrderExportPanel from '@/components/exports/OrderExportPanel';
import OrderArchitectPanel from '@/components/network/OrderArchitectPanel';
import AskHelp from '@/components/sales/AskHelp';
import ApprovalLinkPanel from '@/components/orders/ApprovalLinkPanel';
import PayLinkPanel from '@/components/orders/PayLinkPanel';
import {
  type Gate, type OrderRow, type PaymentRow, HANGING, MAT_METHOD, ORDER_STATUS, PAY_KIND, PAY_MODE, PO_STATUS,
  STATUS_TONE, orderRef } from '@/lib/orders';
import { money, rpcError, useSalesSettings, when } from '@/lib/sales';
import { BOM_STATUS, BOM_TONE } from '@/lib/production';

interface Line { id: string; quote_line_id: string | null; sort: number; line_kind: string; description: string | null; qty: number; unit_mrp: number | null; discount_pct: number; amount: number | null; customisation_note: string | null }
interface MatSet { id: string; line_id: string; qty: number; approved_at: string | null; choices: { slot_key: string; finish: { name: string; code: string | null } | null }[] }
interface Event { id: number; kind: string; body: string | null; created_by_name: string | null; created_at: string }

const today = () => new Date().toISOString().slice(0, 10);

export default function OrderPage() {
  const { id } = useParams<{ id: string }>();
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [o, setO] = useState<OrderRow | null>(null);
  const [gate, setGate] = useState<Gate | null>(null);
  const [lines, setLines] = useState<Line[]>([]);
  const [sets, setSets] = useState<MatSet[]>([]);
  const [slotNames, setSlotNames] = useState<Record<string, string>>({});
  const [payments, setPayments] = useState<PaymentRow[]>([]);
  const [events, setEvents] = useState<Event[]>([]);
  const [files, setFiles] = useState<Record<string, Attachment>>({});
  const [topExec, setTopExec] = useState(false);
  const [notFound, setNotFound] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [tick, setTick] = useState(0);

  const load = useCallback(async () => {
    const { data } = await supabase.from('sales_order_list').select('*').eq('id', id).maybeSingle();
    if (!data) { setNotFound(true); return; }
    const row = data as OrderRow;
    setO(row);
    const [g, ln, pay, ev, te, sl] = await Promise.all([
      supabase.rpc('os_order_gate', { p_order: id }),
      supabase.from('order_lines').select('*').eq('order_id', id).order('sort'),
      supabase.from('sales_order_payment_list').select('*').eq('order_id', id).order('created_at'),
      supabase.from('order_event_list').select('*').eq('order_id', id).order('created_at', { ascending: false }).limit(100),
      supabase.rpc('os_is_top_exec'),
      supabase.from('material_slots').select('key, name'),
    ]);
    setGate((g.data as Gate) || null);
    const ls = (ln.data as Line[]) || [];
    setLines(ls);
    setPayments((pay.data as PaymentRow[]) || []);
    setEvents((ev.data as Event[]) || []);
    setTopExec(te.data === true);
    setSlotNames(Object.fromEntries(((sl.data as { key: string; name: string }[]) || []).map((s) => [s.key, s.name])));
    const qlIds = ls.map((l) => l.quote_line_id).filter(Boolean) as string[];
    if (qlIds.length) {
      const { data: s } = await supabase.from('quote_line_material_sets')
        .select('id, line_id, qty, approved_at, choices:quote_material_choices(slot_key, finish:finish_options(name, code))')
        .in('line_id', qlIds).order('sort');
      setSets((s as unknown as MatSet[]) || []);
    } else setSets([]);
    const fileIds = [row.po_attachment_id, row.materials_proof_id, ...((pay.data as PaymentRow[]) || []).map((p) => p.attachment_id)].filter(Boolean) as string[];
    if (fileIds.length) {
      const { data: a } = await supabase.from('attachments').select('*').in('id', fileIds);
      setFiles(Object.fromEntries(((a as Attachment[]) || []).map((x) => [x.id, x])));
    }
    setTick((t) => t + 1);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const rpc = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return false; }
    setInfo(ok);
    await load();
    return true;
  };

  if (notFound) return <Notice>This order doesn&apos;t exist or you can&apos;t see it.</Notice>;
  if (!o) return <p className="text-sm text-ms-muted">Loading…</p>;

  const salesSide = access.can('sales.quotes', 'edit') || access.can('sales.orders', 'edit');
  const verifier = access.can('accounts', 'create') || access.permissions.get('sales.orders:edit') === 'all' || access.isSuperAdmin;
  const payApprover = access.can('accounts', 'approve');
  const booked = o.status === 'booked';
  const live = !o.imported && o.status !== 'cancelled';
  const open = (fid: string | null) => fid && files[fid] && (
    <button className="text-xs font-semibold text-ms-accent hover:underline" onClick={() => openAttachment(files[fid])}>Open file</button>
  );

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted">
        <Link href={booked ? '/orders' : '/orders/all'} className="hover:underline">{booked ? 'Order start-up' : 'All orders'}</Link>
        {o.lead_id && <> / <Link href={`/sales/leads/${o.lead_id}`} className="hover:underline">{o.contact_name || o.lead_title}</Link></>}
      </div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{orderRef(o)}
          <Badge tone={STATUS_TONE[o.status]}>{ORDER_STATUS[o.status] || o.status}</Badge>
          {o.release_override && <Badge tone="warn">Started before all checks were done</Badge>}
          {o.brand_code && <Badge>{o.brand_code}</Badge>}
          {o.order_kind === 'prototype' && <Badge tone="accent">Prototype</Badge>}
          {o.bom_status && o.bom_status !== 'none' && <Badge tone={BOM_TONE[o.bom_status]}>Materials list: {BOM_STATUS[o.bom_status]}</Badge>}</span>}
        subtitle={[o.contact_name, o.site_city, settings.segmentName(o.segment_code), o.salesperson_name,
          `Booked ${when(o.order_date, false)}`].filter(Boolean).join(' · ')}
        actions={<div className="flex flex-wrap gap-2">
          {o.bom_status && o.bom_status !== 'none' && access.can('production', 'view') && <Link href={`/production/orders/${o.id}`}><Button variant="ghost">Materials and making steps</Button></Link>}
          {o.quote_id && <Link href={`/sales/quotes/${o.quote_id}`}><Button variant="ghost">Quote {o.quote_ref}</Button></Link>}
          {o.status !== 'cancelled' && access.can('sales.quotes', 'create') && <Link href={`/sales/costing/new?order=${o.id}`}><Button variant="ghost">Request costing</Button></Link>}
        </div>} />
      {live && <Journey o={o} gate={gate} />}
      <div className="mb-3"><MoForOrders orderIds={[o.id]} label="In the factory as" /></div>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {o.imported && <div className="mb-3"><Notice>Imported from Odoo ({o.legacy_number}){o.legacy_stage ? `, last Odoo stage: ${o.legacy_stage}` : ''}. Payments and documents are added at cutover.</Notice></div>}
      {o.status === 'cancelled' && <div className="mb-3"><Notice tone="bad">Cancelled {when(o.cancelled_at)}: {o.cancel_reason}</Notice></div>}

      <div className="grid gap-5 xl:grid-cols-[1fr_340px]">
        <div className="space-y-4">
          {live && !booked && (
            <OrderKickoff orderId={o.id} lines={lines} canRaise={salesSide || access.can('sales.orders', 'view')}
              canOpenDesign={access.can('design', 'view')} onChanged={load} />
          )}

          {live && gate && (() => { const first = [gate.advance.ok, gate.po.ok, gate.materials.ok, gate.site.ok].findIndex((x: boolean) => !x) + 1 || undefined; return (
            <Fold folded={!booked} title={`Start-up checks${gate.all_ok ? ' · all done' : ` · ${gate.open} open`} (advance, customer's purchase order, materials, site)`}>
              <Check first={first} n={1} title="Advance" ok={gate.advance.ok}
                status={gate.advance.ok ? `Received ${money(gate.advance.verified)} of ${money(gate.advance.due)} due`
                  : `${money(gate.advance.verified)} verified of ${money(gate.advance.due)} due${gate.advance.pending ? ` · ${money(gate.advance.pending)} waiting for Accounts` : ''}`}>
                <PaymentList rows={payments} files={files} approver={payApprover} busy={busy}
                  onDecide={(p, ok, note) => rpc('os_order_payment_verify', { p_payment: p.id, p_approve: ok, p_note: note || null },
                    ok ? 'Payment verified.' : 'Payment declined. The salesperson was told.')} />
                {(salesSide || access.can('accounts', 'create')) && (
                  <PaymentForm key={`pay${tick}`} order={o} busy={busy} suggest={Math.max(o.advance_due - o.paid_verified - o.paid_pending, 0)}
                    onSave={(p) => rpc('os_order_payment_add', p,
                      payApprover ? 'Payment recorded and verified.' : 'Payment recorded. Accounts will verify it.')} />
                )}
              </Check>

              <Check first={first} n={2} title="Client PO or signed quote" ok={gate.po.ok}
                status={`${PO_STATUS[o.po_status]}${o.po_kind ? ` · ${o.po_kind === 'client_po' ? `PO ${o.po_ref || ''}` : 'signed quote'}` : ''}`}>
                {o.po_attachment_id && <div className="mb-2 flex items-center gap-3">{open(o.po_attachment_id)}
                  {o.po_note && <span className="text-xs text-ms-muted">“{o.po_note}”</span>}</div>}
                {o.po_status === 'submitted' && verifier && (
                  <Decide busy={busy} label="Verify document"
                    onDecide={(ok, note) => rpc('os_order_verify_po', { p_order: o.id, p_approve: ok, p_note: note || null },
                      ok ? 'Client PO verified.' : 'Declined. The salesperson was told.')} />
                )}
                {booked && o.po_status !== 'verified' && o.po_status !== 'submitted' && (salesSide || verifier) && (
                  <PoForm key={`po${tick}`} orderId={o.id} busy={busy}
                    onSave={(kind, att, ref) => rpc('os_order_submit_po', { p_order: o.id, p_kind: kind, p_attachment: att, p_ref: ref || null },
                      'Uploaded. Admin or Accounts will verify it.')} />
                )}
              </Check>

              <Check first={first} n={3} title="Materials approved by the customer" ok={gate.materials.ok}
                status={o.materials_status === 'approved'
                  ? `Approved ${when(o.materials_approved_at)} · ${MAT_METHOD[o.materials_method || ''] || ''}`
                  : gate.materials.gaps.length ? `${gate.materials.gaps.length} item(s) still need a finish choice for every piece` : 'Finish choices complete · customer approval not recorded yet'}>
                <MaterialSummary lines={lines} sets={sets} slotNames={slotNames} gaps={gate.materials.gaps} />
                {o.materials_proof_id && <div className="mt-2">{open(o.materials_proof_id)}</div>}
                {booked && salesSide && o.materials_status === 'open' && (
                  <div className="mt-3 space-y-3 border-t border-ms-line pt-3">
                    {o.quote_id && <Link href={`/sales/quotes/${o.quote_id}`} className="text-sm font-semibold text-ms-accent hover:underline">Choose or change materials on the quote →</Link>}
                    <MaterialApprove key={`mat${tick}`} orderId={o.id} busy={busy} disabled={gate.materials.gaps.length > 0}
                      onSave={(method, proof, note) => rpc('os_order_materials_approve', { p_order: o.id, p_method: method, p_proof: proof, p_note: note || null },
                        'Customer approval recorded. Materials are locked.')} />
                  </div>
                )}
                {booked && salesSide && o.materials_status === 'approved' && (
                  <Reason busy={busy} button="Reopen materials" placeholder="Why the customer wants a change"
                    onSave={(r) => rpc('os_order_materials_reopen', { p_order: o.id, p_reason: r }, 'Materials reopened for changes.')} />
                )}
              </Check>

              <Check first={first} n={4} title="Site details" ok={gate.site.ok}
                status={gate.site.ok ? 'All captured' : `Missing: ${gate.site.missing.join(', ')}`}>
                <SiteForm key={`site${tick}`} order={o} busy={busy}
                  editable={(booked && salesSide) || (!booked && access.can('sales.orders', 'edit'))}
                  onSave={(p) => rpc('os_order_set_site', { p_order: o.id, p }, 'Site details saved.')} />
              </Check>
            </Fold>
          ); })()}

          <OrderFactoryProgress orderId={o.id} />
          <Card title={`Items (${lines.filter((l) => l.line_kind === 'product').length})`}>
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead><tr className="border-b border-ms-line text-left text-[11px] uppercase tracking-wider text-ms-muted">
                  <th className="py-1.5 pr-3">Item</th><th className="py-1.5 pl-4 text-right">Qty</th><th className="py-1.5 pl-4 text-right">MRP</th>
                  <th className="py-1.5 pl-4 text-right">Disc.</th><th className="py-1.5 pl-4 text-right">Amount</th></tr></thead>
                <tbody>
                  {lines.map((l) => l.line_kind !== 'product' ? (
                    <tr key={l.id}><td colSpan={5} className={`pt-3 ${l.line_kind === 'section' ? 'text-xs font-bold uppercase tracking-wide' : 'text-xs italic text-ms-muted'}`}>{l.description}</td></tr>
                  ) : (
                    <tr key={l.id} className="border-b border-ms-line last:border-0">
                      <td className="py-2 pr-3"><div className="font-semibold">{l.description}</div>
                        {l.customisation_note && <div className="text-xs text-ms-muted">{l.customisation_note}</div>}</td>
                      <td className="whitespace-nowrap py-2 pl-4 text-right">{Number(l.qty)}</td>
                      <td className="whitespace-nowrap py-2 pl-4 text-right">{money(l.unit_mrp)}</td>
                      <td className="whitespace-nowrap py-2 pl-4 text-right">{Number(l.discount_pct)}%</td>
                      <td className="whitespace-nowrap py-2 pl-4 text-right font-semibold">{money(l.amount)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </Card>

          {o.bom_status === 'locked' && <OrderProgress orderId={o.id} />}
          {o.bom_status === 'locked' && <MaterialStatus orderId={o.id} locked />}
          {o.bom_status === 'locked' && <OutsideWorkStatus orderId={o.id} />}

          <Card title="Timeline">
            {events.length === 0 ? <p className="text-sm text-ms-muted">Nothing yet.</p> : (
              <ul className="space-y-2">
                {events.map((e) => (
                  <li key={e.id} className="flex gap-3 text-sm">
                    <span className="mt-1.5 h-2 w-2 shrink-0 rounded-full bg-ms-line" />
                    <div className="min-w-0">
                      <div>{e.body || e.kind.replace(/_/g, ' ')}</div>
                      <div className="text-xs text-ms-muted">{e.created_by_name || 'System'} · {when(e.created_at)}</div>
                    </div>
                  </li>
                ))}
              </ul>
            )}
            {live && (salesSide || verifier) && (
              <Reason busy={busy} button="Add note" placeholder="Note for the team (visible on the timeline)"
                onSave={(t) => rpc('os_order_note', { p_order: o.id, p_body: t }, 'Note added.')} />
            )}
          </Card>
        </div>

        <div className="space-y-4">
          {live && ['in_production', 'ready', 'dispatched', 'delivered'].includes(o.status) && (
            <OrderDispatchPanel orderId={o.id} customerPhone={o.phone_visible ? o.site_contact_phone : null} />)}
          {live && (salesSide || access.can('accounts', 'edit')) && !o.imported && o.balance_due > 0 && !['cancelled'].includes(o.status) && (
            <PayLinkPanel orderId={o.id} number={o.number} customer={o.contact_name} phone={o.phone_visible ? o.site_contact_phone : null} />)}
          {live && !['booked', 'cancelled'].includes(o.status) && (
            <OrderCustomerPanel orderId={o.id} status={o.status} number={o.number} contactName={o.contact_name}
              phone={o.phone_visible ? o.site_contact_phone : null} />)}
          {(o.imported || ['dispatched', 'delivered', 'closed'].includes(o.status)) && o.status !== 'cancelled' && <OrderServicePanel orderId={o.id} />}
          <Card title="Money">
            {!o.imported && o.amount_total > 0 && (
              <div className="mb-3">
                <div className="flex items-baseline justify-between text-xs text-ms-muted"><span>Paid</span>
                  <span className="font-bold text-ms-ink">{Math.round((o.paid_verified / o.amount_total) * 100)}%</span></div>
                <div className="mt-1 h-2 overflow-hidden rounded-full bg-ms-surface-2">
                  <div className="h-full rounded-full bg-ms-ok" style={{ width: `${Math.min(100, (o.paid_verified / o.amount_total) * 100)}%` }} />
                </div>
              </div>
            )}
            <dl className="space-y-1.5 text-sm">
              <Row k="Order value" v={<span className="font-bold">{money(o.amount_total)}</span>} />
              <Row k="GST" v={o.price_includes_gst ? 'Included' : 'Extra'} />
              <Row k={`Advance (${Number(o.advance_pct)}%)`} v={money(o.advance_due)} />
              {!o.imported && <>
                <Row k="Received (verified)" v={<span className="text-ms-ok">{money(o.paid_verified)}</span>} />
                {o.paid_pending > 0 && <Row k="Waiting for Accounts" v={<span className="text-ms-warn">{money(o.paid_pending)}</span>} />}
                <Row k="Left of the order value" v={money(o.balance_due)} />
              </>}
            </dl>
          </Card>

          {booked && gate && (
            <Card title="Release to design & production">
              {gate.all_ok ? (
                <p className="mb-3 text-sm text-ms-ok">All four checks are done.</p>
              ) : (
                <p className="mb-3 text-sm text-ms-muted">{gate.open} check{gate.open === 1 ? ' is' : 's are'} still open. The Operations Manager starts the order once all are done.</p>
              )}
              {access.can('sales.orders', 'approve') && gate.all_ok && (
                <Button className="w-full" variant="accent" disabled={busy}
                  onClick={() => confirm('Release this order to design and production?') && rpc('os_order_release', { p_order: o.id }, 'Released. Design and production can start.')}>
                  Release order
                </Button>
              )}
              {topExec && !gate.all_ok && (
                <Reason busy={busy} button="Release with checks open" placeholder="Reason (GM/MD override, recorded)" danger
                  onSave={(r) => rpc('os_order_release', { p_order: o.id, p_override_reason: r }, 'Started before all checks were done. The reason is on the timeline.')} />
              )}
            </Card>
          )}

          {o.released_at && !o.imported && (
            <Card title="Started">
              <p className="text-sm">{when(o.released_at)}</p>
              {o.release_reason && <p className="mt-1 text-sm text-ms-warn">Started before all checks were done: {o.release_reason}</p>}
            </Card>
          )}

          <Attachments entityType="order" entityId={o.id} canAdd={live && (salesSide || verifier)} canRemove={payApprover} title="Files on this order" />
          {live && salesSide && <AskHelp orderId={o.id} compact />}

          <details className="group rounded-ms border border-ms-line/70 bg-ms-surface shadow-ms">
            <summary className="flex cursor-pointer list-none items-center gap-2 px-5 py-4 text-[15px] font-bold">
              <MoreHorizontal className="h-4 w-4 text-ms-muted" /> More for this order
                          </summary>
            <div className="space-y-4 px-3 pb-3">
              {live && <OrderPlanPanel orderId={o.id} />}
              {live && salesSide && !['delivered', 'closed', 'cancelled'].includes(o.status) && (
                <ApprovalLinkPanel orderId={o.id} customer={o.contact_name} phone={o.phone_visible ? o.site_contact_phone : null} approved={o.materials_status === 'approved'} />)}
              {o.status !== 'cancelled' && <OrderArchitectPanel orderId={o.id} />}
              {live && <OrderExportPanel orderId={o.id} />}
              {o.bom_status === 'locked' && <OrderRealCost orderId={o.id} />}
            </div>
          </details>

          {topExec && live && !['dispatched', 'delivered', 'closed'].includes(o.status) && (
            <Card title="Cancel order">
              <p className="mb-2 text-xs text-ms-muted">Confirmed orders are non-cancellable. Only the GM or MD can make an exception. Refunds are handled by Accounts.</p>
              <Reason busy={busy} button="Cancel this order" placeholder="Reason (required)" danger
                onSave={(r) => confirm('Cancel this order? This cannot be undone.') && rpc('os_order_cancel', { p_order: o.id, p_reason: r }, 'Order cancelled.')} />
            </Card>
          )}
        </div>
      </div>
    </>
  );
}

function Fold({ folded, title, children }: { folded: boolean; title: string; children: React.ReactNode }) {
  if (!folded) return <>{children}</>;
  return (
    <details className="group rounded-ms border border-ms-line bg-ms-surface">
      <summary className="cursor-pointer list-none px-4 py-3 text-sm font-bold">
        <span className="mr-2 inline-block transition group-open:rotate-90">›</span>{title}
      </summary>
      <div className="space-y-4 p-4 pt-0">{children}</div>
    </details>
  );
}

function Row({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="text-ms-muted">{k}</dt><dd className="text-right">{v}</dd></div>;
}

function Check({ n, title, ok, status, children, first }: { n: number; title: string; ok: boolean; status: string; children: React.ReactNode; first?: number }) {
  return (
    <details open={!ok && (first === undefined || first === n)} className={`group rounded-ms border bg-ms-surface shadow-ms ${ok ? 'border-ms-ok/30' : 'border-ms-line/70'}`}>
      <summary className="flex cursor-pointer list-none items-start gap-3 px-5 py-4">
        <span className={`flex h-7 w-7 shrink-0 items-center justify-center rounded-full text-xs font-bold ${ok ? 'bg-ms-ok text-white' : 'bg-ms-accent-soft text-ms-accent'}`}>{ok ? '✓' : n}</span>
        <div className="min-w-0 flex-1">
          <h2 className="text-[15px] font-bold">{title}</h2>
          <p className={`text-xs ${ok ? 'text-ms-ok' : 'text-ms-muted'}`}>{status}</p>
        </div>
        <span className="text-xs font-semibold text-ms-muted group-open:hidden">{ok ? 'Done · show' : 'Show'}</span>
      </summary>
      <div className="border-t border-ms-line/70 px-5 py-4">{children}</div>
    </details>
  );
}

const JOURNEY = ['Booked', 'Start-up checks', 'Design', 'Making', 'Ready', 'On the way', 'Delivered', 'Installed'];
// eslint-disable-next-line @typescript-eslint/no-explicit-any
function Journey({ o, gate }: { o: any; gate: any }) {
  const st: string = o.status;
  const at = st === 'booked' ? 1 : st === 'in_design' ? 2 : st === 'in_production' ? 3 : st === 'ready' ? 4
    : st === 'dispatched' ? 5 : st === 'delivered' ? (o.installation_needed ? 7 : 8) : 8;
  let next = '';
  if (st === 'booked' && gate) {
    if (!gate.advance.ok) next = gate.advance.pending ? 'Accounts to verify the advance payment' : 'Record the advance payment from the customer';
    else if (!gate.po.ok) next = o.po_status === 'submitted' ? "Admin or Accounts to check the customer's PO or signed quote" : "Upload the customer's PO or signed quote";
    else if (!gate.materials.ok) next = gate.materials.gaps.length ? 'Choose a finish for every piece on the quote' : "Record the customer's approval of the materials";
    else if (!gate.site.ok) next = 'Fill in the site details';
    else next = 'Operations to release the order to design and production';
  } else if (st === 'in_design') next = 'Design team is preparing the drawings for approval';
  else if (st === 'in_production') next = 'Being made in the factory';
  else if (st === 'ready') next = o.balance_due > 1 ? 'Collect the balance, then pack and ship' : 'Pack, raise the invoice and ship';
  else if (st === 'dispatched') next = 'On the way to the customer';
  else if (st === 'delivered') next = o.installation_needed ? 'Installation by the team, then customer sign-off' : 'Delivered. Share the customer link for the warranty card';
  return (
    <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
      <Steps steps={JOURNEY} current={Math.min(at, JOURNEY.length)} />
      {next && (
        <div className="mt-4 flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
          <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
          <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
        </div>
      )}
    </div>
  );
}

function Decide({ busy, label, onDecide }: { busy: boolean; label: string; onDecide: (ok: boolean, note: string) => void }) {
  const [note, setNote] = useState('');
  return (
    <div className="mb-2 flex flex-wrap items-center gap-2">
      <Input placeholder="Note (needed to decline)" value={note} onChange={(e) => setNote(e.target.value)} className="h-8 w-full sm:w-64" />
      <Button size="sm" disabled={busy} onClick={() => onDecide(true, note)}>{label}</Button>
      <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => onDecide(false, note)}>Decline</Button>
    </div>
  );
}

function Reason({ busy, button, placeholder, danger, onSave }:
  { busy: boolean; button: string; placeholder: string; danger?: boolean; onSave: (r: string) => unknown }) {
  const [r, setR] = useState('');
  return (
    <div className="mt-3 flex flex-col gap-2 sm:flex-row">
      <Input value={r} onChange={(e) => setR(e.target.value)} placeholder={placeholder} />
      <Button size="sm" variant={danger ? 'danger' : 'ghost'} disabled={busy || !r.trim()}
        onClick={async () => { if (await onSave(r.trim())) setR(''); }} className="shrink-0">{button}</Button>
    </div>
  );
}

function PaymentList({ rows, files, approver, busy, onDecide }: {
  rows: PaymentRow[]; files: Record<string, Attachment>; approver: boolean; busy: boolean;
  onDecide: (p: PaymentRow, ok: boolean, note: string) => void;
}) {
  const [notes, setNotes] = useState<Record<string, string>>({});
  if (!rows.length) return <p className="text-sm text-ms-muted">No payments recorded yet.</p>;
  return (
    <ul className="divide-y divide-ms-line">
      {rows.map((p) => (
        <li key={p.id} className="py-2 text-sm">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <span className="font-semibold">{money(p.amount)}</span>
              <span className="text-ms-muted"> · {PAY_MODE[p.mode]} · {PAY_KIND[p.kind]} · {when(p.received_on, false)}</span>
              {p.reference && <span className="ml-1 font-mono text-xs">{p.reference}</span>}
              {p.attachment_id && files[p.attachment_id] && (
                <button className="ml-2 text-xs font-semibold text-ms-accent hover:underline" onClick={() => openAttachment(files[p.attachment_id!])}>Proof</button>
              )}
            </div>
            <div className="text-right text-xs">
              <Badge tone={p.status === 'verified' ? 'ok' : p.status === 'rejected' ? 'bad' : 'warn'}>
                {p.status === 'verified' ? 'Verified' : p.status === 'rejected' ? 'Declined' : 'Waiting for Accounts'}</Badge>
              {p.voucher_number && <div className="mt-0.5 font-mono text-ms-muted">{p.voucher_number}</div>}
            </div>
          </div>
          {p.decision_note && <div className="text-xs text-ms-muted">“{p.decision_note}”</div>}
          {p.status === 'pending' && approver && (
            <div className="mt-1.5 flex flex-wrap gap-2">
              <Input placeholder="Note (needed to decline)" value={notes[p.id] || ''} className="h-8 w-full sm:w-56"
                onChange={(e) => setNotes({ ...notes, [p.id]: e.target.value })} />
              <Button size="sm" disabled={busy} onClick={() => onDecide(p, true, notes[p.id] || '')}>Verify</Button>
              <Button size="sm" variant="ghost" disabled={busy || !(notes[p.id] || '').trim()} onClick={() => onDecide(p, false, notes[p.id])}>Decline</Button>
            </div>
          )}
        </li>
      ))}
    </ul>
  );
}

function PaymentForm({ order, busy, suggest, onSave }: {
  order: OrderRow; busy: boolean; suggest: number; onSave: (p: Record<string, unknown>) => Promise<boolean>;
}) {
  const [show, setShow] = useState(false);
  const [mode, setMode] = useState('upi');
  const [kind, setKind] = useState(order.paid_verified >= order.advance_due ? 'balance' : 'advance');
  const [amount, setAmount] = useState(suggest ? String(Math.round(suggest)) : '');
  const [date, setDate] = useState(today());
  const [ref, setRef] = useState('');
  const [note, setNote] = useState('');
  const [file, setFile] = useState<Attachment | null>(null);
  const needsFile = mode === 'cash' || mode === 'cheque';
  const ok = Number(amount) > 0 && date && (needsFile ? !!file : !!ref.trim());
  if (!show) return <Button size="sm" variant="ghost" className="mt-3" onClick={() => setShow(true)}>+ Record a payment</Button>;
  return (
    <div className="mt-3 space-y-3 rounded-ms bg-ms-surface-2 p-3">
      <div className="grid gap-3 sm:grid-cols-3">
        <Field label="Mode">
          <Select value={mode} onChange={(e) => setMode(e.target.value)}>
            {['upi', 'bank', 'card', 'cash', 'cheque'].map((m) => <option key={m} value={m}>{PAY_MODE[m]}</option>)}
          </Select>
        </Field>
        <Field label="Amount (₹)">
          <Input value={amount} inputMode="decimal" onChange={(e) => setAmount(e.target.value.replace(/[^\d.]/g, ''))} />
        </Field>
        <Field label="Received on">
          <Input type="date" value={date} max={today()} onChange={(e) => setDate(e.target.value)} />
        </Field>
        <Field label="For">
          <Select value={kind} onChange={(e) => setKind(e.target.value)}>
            {Object.entries(PAY_KIND).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </Select>
        </Field>
        <Field label={mode === 'cheque' ? 'Cheque number' : needsFile ? 'Receipt number (optional)' : 'UTR / UPI reference'}>
          <Input value={ref} onChange={(e) => setRef(e.target.value)} />
        </Field>
        <Field label={needsFile ? 'Photo of receipt or cheque' : 'Screenshot (optional)'}>
          <FileButton orderId={order.id} label={needsFile ? (mode === 'cash' ? 'Receipt photo' : 'Cheque photo') : 'Payment screenshot'}
            file={file} onFile={setFile} capture={needsFile} />
        </Field>
      </div>
      <Input placeholder="Note (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
      <div className="flex gap-2">
        <Button size="sm" disabled={busy || !ok} onClick={async () => {
          if (await onSave({ p_order: order.id, p_mode: mode, p_amount: Number(amount), p_received_on: date, p_reference: ref || null,
            p_attachment: file?.id || null, p_kind: kind, p_note: note || null })) setShow(false);
        }}>Save payment</Button>
        <Button size="sm" variant="ghost" onClick={() => setShow(false)}>Cancel</Button>
      </div>
      <p className="text-xs text-ms-muted">{needsFile ? 'Cash and cheque need a photo.' : 'Bank, UPI and card need the transaction reference.'} Accounts verifies every payment before it counts.</p>
    </div>
  );
}

function PoForm({ orderId, busy, onSave }: { orderId: string; busy: boolean; onSave: (kind: string, att: string, ref: string) => void }) {
  const [kind, setKind] = useState('client_po');
  const [ref, setRef] = useState('');
  const [file, setFile] = useState<Attachment | null>(null);
  return (
    <div className="space-y-3">
      <div className="flex flex-wrap gap-4 text-sm">
        {[['client_po', 'Client PO'], ['signed_quote', 'Signed quote']].map(([k, v]) => (
          <label key={k} className="flex items-center gap-1.5"><input type="radio" checked={kind === k} onChange={() => setKind(k)} />{v}</label>
        ))}
      </div>
      <div className="grid gap-3 sm:grid-cols-2">
        {kind === 'client_po' && <Field label="PO number"><Input value={ref} onChange={(e) => setRef(e.target.value)} /></Field>}
        <Field label={kind === 'client_po' ? 'PO file' : 'Signed quote (scan or photo)'}>
          <FileButton orderId={orderId} label={kind === 'client_po' ? 'Client PO' : 'Signed quote'} file={file} onFile={setFile} />
        </Field>
      </div>
      <Button size="sm" disabled={busy || !file || (kind === 'client_po' && !ref.trim())} onClick={() => file && onSave(kind, file.id, ref)}>Send for verification</Button>
    </div>
  );
}

function MaterialSummary({ lines, sets, slotNames, gaps }: {
  lines: Line[]; sets: MatSet[]; slotNames: Record<string, string>; gaps: Gate['materials']['gaps'];
}) {
  const products = lines.filter((l) => l.line_kind === 'product');
  const gapIds = new Set(gaps.map((g) => g.id));
  return (
    <ul className="space-y-2 text-sm">
      {products.map((l) => {
        const ls = sets.filter((s) => s.line_id === l.quote_line_id);
        const covered = ls.reduce((a, s) => a + Number(s.qty), 0);
        return (
          <li key={l.id}>
            <div className="flex items-center justify-between gap-2">
              <span className="font-semibold">{l.description}</span>
              <span className={`shrink-0 text-xs ${gapIds.has(l.id) ? 'font-semibold text-ms-warn' : 'text-ms-muted'}`}>
                {ls.length ? `${covered} of ${Number(l.qty)} pieces in ${ls.length} finish choice${ls.length > 1 ? 's' : ''}` : gapIds.has(l.id) ? 'No materials yet' : 'No materials needed'}
              </span>
            </div>
            {ls.map((s, i) => (
              <div key={s.id} className="text-xs text-ms-muted">
                Finish choice {i + 1} — {Number(s.qty)} piece{Number(s.qty) === 1 ? '' : 's'}: {s.choices.length
                  ? s.choices.map((c) => `${slotNames[c.slot_key] || c.slot_key} ${c.finish?.name || ''}${c.finish?.code ? ` (${c.finish.code})` : ''}`).join(' · ')
                  : <span className="text-ms-warn">nothing chosen</span>}
              </div>
            ))}
          </li>
        );
      })}
    </ul>
  );
}

function MaterialApprove({ orderId, busy, disabled, onSave }: {
  orderId: string; busy: boolean; disabled: boolean; onSave: (method: string, proof: string, note: string) => void;
}) {
  const [method, setMethod] = useState('whatsapp');
  const [file, setFile] = useState<Attachment | null>(null);
  const [note, setNote] = useState('');
  return (
    <div className="space-y-3">
      <p className="text-xs text-ms-muted">Send the material-selection pages to the customer. When they approve, record it here with proof. Materials are then locked.</p>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="How did the customer approve?">
          <Select value={method} onChange={(e) => setMethod(e.target.value)}>
            {Object.entries(MAT_METHOD).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </Select>
        </Field>
        <Field label="Proof">
          <FileButton orderId={orderId} label="Approval proof" file={file} onFile={setFile} />
        </Field>
      </div>
      <Input placeholder="Note (optional)" value={note} onChange={(e) => setNote(e.target.value)} />
      <Button size="sm" disabled={busy || disabled || !file} onClick={() => file && onSave(method, file.id, note)}>Record customer approval</Button>
      {disabled && <p className="text-xs text-ms-warn">Finish the finish choices on the quote first.</p>}
    </div>
  );
}

function SiteForm({ order: o, busy, editable, onSave }: {
  order: OrderRow; busy: boolean; editable: boolean; onSave: (p: Record<string, unknown>) => void;
}) {
  const [f, setF] = useState({
    site_address: o.site_address || '', site_city: o.site_city || '', site_pincode: o.site_pincode || '',
    site_contact_name: o.site_contact_name || '', site_contact_phone: o.site_contact_phone || '',
    site_ready_date: o.site_ready_date || '', site_access: o.site_access || '',
    installation_needed: o.installation_needed == null ? '' : String(o.installation_needed),
    swing_hanging: o.swing_hanging || '', site_notes: o.site_notes || '',
  });
  const [dirty, setDirty] = useState(false);
  const set = (k: keyof typeof f, v: string) => { setF({ ...f, [k]: v }); setDirty(true); };
  const masked = !o.phone_visible;
  return (
    <div className="space-y-3">
      <div className="grid gap-3 sm:grid-cols-2">
        <div className="sm:col-span-2">
          <Field label="Site address"><Input value={f.site_address} disabled={!editable} onChange={(e) => set('site_address', e.target.value)} /></Field>
        </div>
        <Field label="City"><Input value={f.site_city} disabled={!editable} onChange={(e) => set('site_city', e.target.value)} /></Field>
        <Field label="Pincode"><Input value={f.site_pincode} disabled={!editable} inputMode="numeric" maxLength={6}
          onChange={(e) => set('site_pincode', e.target.value.replace(/\D/g, ''))} /></Field>
        <Field label="Site contact"><Input value={f.site_contact_name} disabled={!editable} onChange={(e) => set('site_contact_name', e.target.value)} /></Field>
        <Field label="Contact phone" hint={masked ? 'Hidden for privacy. Type a new number to replace it.' : undefined}>
          <Input value={f.site_contact_phone} disabled={!editable} inputMode="tel"
            onFocus={() => { if (masked && f.site_contact_phone.includes('•')) set('site_contact_phone', ''); }}
            onChange={(e) => set('site_contact_phone', e.target.value)} /></Field>
        <Field label="Site ready by"><Input type="date" value={f.site_ready_date} disabled={!editable} onChange={(e) => set('site_ready_date', e.target.value)} /></Field>
        <Field label="Installation by us?">
          <Select value={f.installation_needed} disabled={!editable} onChange={(e) => set('installation_needed', e.target.value)}>
            <option value="">Choose…</option><option value="true">Yes, we install</option><option value="false">No, delivery only</option>
          </Select>
        </Field>
        <div className="sm:col-span-2">
          <Field label="Access" hint="Floor, lift size, stairs, parking, working hours">
            <Input value={f.site_access} disabled={!editable} onChange={(e) => set('site_access', e.target.value)} /></Field>
        </div>
        {(o.has_uj || f.swing_hanging) && (
          <Field label="Swing hanging" hint="Ceiling hanging needs a site check before installation">
            <Select value={f.swing_hanging} disabled={!editable} onChange={(e) => set('swing_hanging', e.target.value)}>
              <option value="">Choose…</option>
              {Object.entries(HANGING).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
            </Select>
          </Field>
        )}
        <div className="sm:col-span-2">
          <Field label="Notes for delivery team"><Input value={f.site_notes} disabled={!editable} onChange={(e) => set('site_notes', e.target.value)} /></Field>
        </div>
      </div>
      {editable && (
        <Button size="sm" disabled={busy || !dirty} onClick={() => {
          const p: Record<string, unknown> = { ...f };
          if (masked && f.site_contact_phone.includes('•')) delete p.site_contact_phone;
          onSave(p);
          setDirty(false);
        }}>Save site details</Button>
      )}
    </div>
  );
}
