'use client';

// One purchase order: its lines, approval, sending it to the vendor, what has been delivered, and its files.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps } from '@ms/ui/components';
import SignoffPanel from '@/components/os/SignoffPanel';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allRows } from '@/lib/allRows';
import { money, rpcError, waHref, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import VendorLinkCard from '@/components/purchase/VendorLinkCard';
import AdvanceCard from '@/components/factory/AdvanceCard';
import MoForOrders from '@/components/factory/MoForOrders';
import type { LinkEvent } from '@/lib/outside';
import { dueText, PO_STATUS, PO_TONE, qty, rate, shadeText, shortDate, type PoLine, type PoRow, type ReceiptLine, type StockItem } from '@/lib/purchase';
import AdminDelete from '@/components/os/AdminDelete';

interface EditLine { id?: string; item_id: string | null; description: string; qty: string; unit: string; rate: string; due_date: string; vendor_code: string; label: string }

export default function PurchaseOrderPage() {
  const { id } = useParams<{ id: string }>();
  const [po, setPo] = useState<PoRow | null>(null);
  const [canDecide, setCanDecide] = useState(false);
  const [signoffPending, setSignoffPending] = useState(false);
  useEffect(() => { if (po?.status === 'to_approve') supabase.rpc('os_po_can_decide', { p_po: po.id }).then(({ data }) => setCanDecide(!!data)); }, [po?.id, po?.status]);
  const [lines, setLines] = useState<PoLine[]>([]);
  const [receipts, setReceipts] = useState<ReceiptLine[]>([]);
  const [events, setEvents] = useState<LinkEvent[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [editing, setEditing] = useState(false);
  const [note, setNote] = useState('');

  const load = useCallback(async () => {
    const [p, l, r, ev] = await Promise.all([
      supabase.from('purchase_order_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('purchase_order_line_list').select('*').eq('po_id', id).order('sort'),
      supabase.from('goods_receipt_line_list').select('*').eq('po_id', id).order('received_at', { ascending: false }),
      supabase.from('vendor_link_event_list').select('*').eq('ref_type', 'purchase_order').eq('ref_id', id).order('created_at', { ascending: false }),
    ]);
    setEvents((ev.data as LinkEvent[]) || []);
    setPo(p.data as PoRow | null);
    setLines((l.data as PoLine[]) || []);
    setReceipts((r.data as ReceiptLine[]) || []);
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, after?: () => void) => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return false; }
    after?.(); load(); return true;
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!po) return <Notice>This purchase order was not found, or you cannot see it.</Notice>;

  const draft = po.status === 'draft';
  const shareText = `Purchase order ${po.number} from Minimal Stroke Studio\n`
    + lines.map((l) => `• ${l.description}${l.vendor_code ? ' [' + l.vendor_code + ']' : ''}: ${qty(l.qty, l.unit)}`).join('\n')
    + (po.due_date ? `\nPlease deliver by ${shortDate(po.due_date)}.` : '') + '\nThe PO copy (PDF) is attached. Please confirm the delivery date.';
  const send = async (via: 'whatsapp' | 'email') => {
    if (via === 'whatsapp') window.open(waHref(po.vendor_phone, shareText), '_blank');
    else window.open(`mailto:${po.vendor_email || ''}?subject=${encodeURIComponent('Purchase order ' + po.number)}&body=${encodeURIComponent(shareText)}`, '_blank');
    await run('os_po_mark_sent', { p_po: po.id, p_via: via });
  };
  const byGrn = receipts.reduce<Record<string, ReceiptLine[]>>((m, r) => { (m[r.grn_id] ||= []).push(r); return m; }, {});

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/purchase/orders" className="text-ms-muted hover:text-ms-ink">← Purchase orders</Link></div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-3">{po.vendor_name}<Badge tone={po.late ? 'bad' : PO_TONE[po.status]}>{PO_STATUS[po.status]}</Badge></span>}
        subtitle={[po.number || 'Draft: gets its number when sent for approval', 'made ' + when(po.created_at, false) + (po.created_by_name ? ' by ' + po.created_by_name : ''),
          po.due_date ? 'due ' + shortDate(po.due_date) + (po.late ? ' (' + dueText(po.due_date) + ')' : '') : null].filter(Boolean).join(' · ')}
        actions={
          <div className="flex flex-wrap gap-2">
            <AdminDelete kind="purchase_order" id={id} after="/purchase/orders" />
            {po.number && <Link href={`/purchase/orders/${po.id}/print`} target="_blank"><Button variant="ghost">Print or save as PDF</Button></Link>}
            {po.can_receive && ['approved', 'sent', 'partial'].includes(po.status) && <Link href={`/stores/receive/${po.id}`}><Button variant="ghost">Receive a delivery</Button></Link>}
            {po.can_edit && draft && !editing && <Button variant="ghost" onClick={() => setEditing(true)}>Edit</Button>}
            {po.can_edit && draft && !editing && <Button onClick={() => run('os_po_submit', { p_po: po.id })} disabled={busy || lines.length === 0}>Send for approval</Button>}
          </div>
        } />
      <div className="mb-3"><MoForOrders orderIds={lines.map((l) => l.order_id)} /></div>
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {po.status !== 'cancelled' && (() => {
        const st = po.status;
        const confirmed = !!po.vendor_confirmed_date;
        const at = st === 'draft' ? 0 : st === 'to_approve' ? 1 : st === 'approved' ? 2 : st === 'received' ? 5 : st === 'partial' || confirmed ? 4 : 3;
        const by = po.due_date ? ` by ${shortDate(po.due_date)}` : '';
        const next = st === 'draft' ? 'Check the items and rates, then send it for approval.'
          : st === 'to_approve' ? (signoffPending ? 'Checked. Waiting for the GM or MD to sign it off.' : canDecide ? 'Approve it, or send it back with a note, below.' : 'Waiting for approval. Nothing to do yet.')
          : st === 'approved' ? 'Send it to the vendor on WhatsApp or email, below.'
          : st === 'received' ? 'Everything is delivered. The bill is entered by Accounts.'
          : st !== 'partial' && !confirmed ? `Ask the vendor to confirm the delivery date: share the vendor link on the right.`
          : st === 'partial' ? `Part delivered. The rest is due${by}. Stores receives it when it comes.`
          : `Due${by}. Stores receives it when it arrives.`;
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Drafted', 'Approved', 'Sent to vendor', 'Date confirmed', 'Delivered']} current={at} />
            <div className="mt-4 flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
              <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
            </div>
          </div>
        );
      })()}
      {po.sees_rates && po.flags.length > 0 && !['received', 'cancelled'].includes(po.status) && (
        <div className="mb-4"><Notice tone="warn"><b>For the approver to look at:</b><ul className="ml-4 list-disc">{po.flags.map((f) => <li key={f}>{f}</li>)}</ul></Notice></div>
      )}
      {po.status === 'draft' && po.approval_note && <div className="mb-4"><Notice tone="warn">Sent back by the approver: {po.approval_note}</Notice></div>}
      {po.vendor_proposed_date && ['approved', 'sent', 'partial'].includes(po.status) && (
        <div className="mb-4"><Notice tone="warn">The vendor proposes a new date: {shortDate(po.vendor_proposed_date)}{po.vendor_note ? ` · “${po.vendor_note}”` : ''}. Change the due date if you accept it, or call them.</Notice></div>
      )}
      {po.vendor_confirmed_date && !po.vendor_proposed_date && ['approved', 'sent', 'partial'].includes(po.status) && (
        <div className="mb-4"><Notice tone="ok">The vendor confirmed delivery by {shortDate(po.vendor_confirmed_date)}{po.vendor_note ? ` · “${po.vendor_note}”` : ''}.</Notice></div>
      )}

      {po.sees_rates && <SignoffPanel docType="purchase_order" docId={po.id} status={po.status} onChange={load} onPending={setSignoffPending} />}
      {po.status === 'to_approve' && canDecide && (
        <Card title="Approve this purchase order" className="mb-4">
          <Field label="Note" hint={po.flags.length ? 'Needed to approve with the points above, or to send it back' : 'Needed only to send it back'}>
            <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Rate agreed on call" />
          </Field>
          <div className="mt-3 flex gap-2">
            <Button onClick={() => run('os_po_decide', { p_po: po.id, p_approve: true, p_note: note || null }, () => setNote(''))} disabled={busy}>Approve</Button>
            <Button variant="ghost" onClick={() => run('os_po_decide', { p_po: po.id, p_approve: false, p_note: note || null }, () => setNote(''))} disabled={busy}>Send back to change</Button>
          </div>
        </Card>
      )}
      {po.status === 'to_approve' && !canDecide && !signoffPending && <div className="mb-4"><Notice>Waiting for the {(po.notes || '').includes('Drafted automatically') ? 'Operations Manager (drafted automatically)' : 'Purchase Manager'} to approve it.</Notice></div>}

      {['approved', 'sent'].includes(po.status) && po.can_edit && (
        <Card title={po.status === 'approved' ? 'Send it to the vendor' : 'Sent to the vendor'} className="mb-4">
          <p className="mb-3 text-sm text-ms-muted">
            {po.status === 'sent' ? `Sent ${when(po.sent_at)} by ${po.sent_via === 'email' ? 'email' : 'WhatsApp'}. You can send it again.`
              : 'First open "Print or save as PDF" and save the PDF. Then send it: the message lists the lines and asks the vendor to confirm the date; attach the PDF to it.'}
          </p>
          <div className="flex flex-wrap gap-2">
            <Button onClick={() => send('whatsapp')} disabled={busy || !po.vendor_phone}>WhatsApp {po.vendor_phone ? '' : '(no phone saved)'}</Button>
            <Button variant="ghost" onClick={() => send('email')} disabled={busy}>Email</Button>
          </div>
        </Card>
      )}

      <div className="grid gap-4 lg:grid-cols-3">
        <div className="lg:col-span-2">
          {editing ? <LineEditor po={po} lines={lines} onDone={() => { setEditing(false); load(); }} />
            : <LinesTable po={po} lines={lines} />}
        </div>
        <div className="space-y-4">
          <Card title="Vendor">
            <div className="space-y-1 text-sm">
              <div className="font-semibold"><Link href={`/purchase/vendors?open=${po.vendor_id}`} className="hover:text-ms-accent">{po.vendor_name}</Link></div>
              {po.vendor_address && <div className="text-ms-muted">{po.vendor_address}</div>}
              {po.vendor_gstin && <div>GSTIN {po.vendor_gstin}</div>}
              {po.vendor_phone && <div>{po.vendor_phone}</div>}
              {po.vendor_email && <div>{po.vendor_email}</div>}
            </div>
          </Card>
          {po.can_edit && ['approved', 'sent', 'partial'].includes(po.status) && (
            <VendorLinkCard refType="purchase_order" refId={po.id} vendorPhone={po.vendor_phone} vendorEmail={po.vendor_email}
              docLabel={`Purchase order ${po.number}`} createdAt={po.link_created_at} seenAt={po.link_seen_at} onMade={load} />
          )}
          {events.length > 0 && (
            <Card title="What the vendor said">
              <ul className="space-y-1 text-sm">{events.map((e) => <li key={e.id}>{e.body} <span className="text-xs text-ms-muted">· {when(e.created_at)}</span></li>)}</ul>
            </Card>
          )}
          <AdvanceCard poId={po.id} />
          <Card title="Deliver to">
            <div className="text-sm">{po.plant_name || 'Factory'}{po.plant_address && <div className="text-ms-muted">{po.plant_address}</div>}</div>
          </Card>
          <details className="rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms">
            <summary className="flex cursor-pointer items-center gap-2 font-bold"><MoreHorizontal className="h-4 w-4 text-ms-muted" />History and cancelling</summary>
            <div className="mt-3 space-y-4 [&>section]:border-0 [&>section]:p-0 [&>section]:shadow-none">
          <Card title="History">
            <ul className="space-y-1 text-sm">
              <li>Made {when(po.created_at)}{po.created_by_name ? ' by ' + po.created_by_name : ''}</li>
              {po.submitted_at && <li>Sent for approval {when(po.submitted_at)}{po.submitted_by_name ? ' by ' + po.submitted_by_name : ''}</li>}
              {po.approved_at && <li>Approved {when(po.approved_at)} by {po.approved_by_name}{po.approval_note ? ': ' + po.approval_note : ''}</li>}
              {po.sent_at && <li>Sent to vendor {when(po.sent_at)} by {po.sent_via === 'email' ? 'email' : 'WhatsApp'}</li>}
              {po.cancelled_at && <li className="text-ms-bad">Cancelled {when(po.cancelled_at)}: {po.cancel_reason}</li>}
            </ul>
          </Card>
          {po.can_edit && !['received', 'cancelled'].includes(po.status) && receipts.length === 0 && (
            <CancelBox onCancel={(reason) => run('os_po_cancel', { p_po: po.id, p_reason: reason })} busy={busy} />
          )}
            </div>
          </details>
        </div>
      </div>

      {Object.keys(byGrn).length > 0 && (
        <Card title="Deliveries received" className="mt-4">
          <div className="space-y-4">
            {Object.values(byGrn).map((g) => (
              <div key={g[0].grn_id}>
                <div className="mb-1 text-sm font-semibold">{g[0].grn_number} · {when(g[0].received_at)}{g[0].received_by_name ? ' · ' + g[0].received_by_name : ''}
                  {g[0].challan_ref && <span className="font-normal text-ms-muted"> · vendor challan {g[0].challan_ref}</span>}</div>
                <ul className="divide-y divide-ms-line text-sm">
                  {g.map((r) => (
                    <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-1.5">
                      <span>{r.description}{r.lot_no ? <span className="text-ms-muted"> · batch {r.lot_no}</span> : null}</span>
                      <span className="text-xs">
                        {qty(r.qty, r.unit)} delivered · {r.qc_status === 'pending' ? <Badge tone="warn">Waiting for quality check</Badge>
                          : <>{qty(r.passed_qty, r.unit)} passed{Number(r.rejected_qty) > 0 && <span className="text-ms-bad"> · {qty(r.rejected_qty, r.unit)} rejected ({r.qc_note})</span>}</>}
                      </span>
                    </li>
                  ))}
                </ul>
                <div className="mt-2"><Attachments entityType="goods_receipt" entityId={g[0].grn_id} canAdd={false} canRemove={false} title="Delivery photos and challan" emptyText="No photos." /></div>
              </div>
            ))}
          </div>
        </Card>
      )}
      <div className="mt-4"><Attachments entityType="purchase_order" entityId={po.id} canAdd={po.can_edit} canRemove={po.can_edit} title="Files" emptyText="No files yet. Add the vendor's quote or invoice." /></div>
    </>
  );
}

function LinesTable({ po, lines }: { po: PoRow; lines: PoLine[] }) {
  const r = po.sees_rates;
  return (
    <Card title="Lines">
      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead className="border-b border-ms-line text-left text-xs uppercase tracking-wide text-ms-muted">
            <tr><th className="py-2 pr-3">Item</th><th className="py-2 pr-3 text-right">Quantity</th>
              {r && <><th className="py-2 pr-3 text-right">Rate</th><th className="py-2 pr-3 text-right">Amount</th></>}
              <th className="py-2 pr-3">Due</th><th className="py-2 text-right">Delivered</th></tr>
          </thead>
          <tbody className="divide-y divide-ms-line">
            {lines.map((l) => (
              <tr key={l.id}>
                <td className="py-2 pr-3">
                  <div className="font-semibold">{l.description}</div>
                  <div className="text-xs text-ms-muted">{[l.vendor_code ? 'vendor code ' + l.vendor_code : null, l.shade_code && !l.description?.includes(l.shade_code) ? shadeText(l.shade_code, l.shade_name) : null,
                    l.order_number ? 'for ' + l.order_number : null].filter(Boolean).join(' · ')}</div>
                </td>
                <td className="py-2 pr-3 text-right">{qty(l.qty, l.unit)}</td>
                {r && <>
                  <td className="py-2 pr-3 text-right">{rate(l.rate)}{l.agreed_rate != null && Number(l.rate) > Number(l.agreed_rate) && <div className="text-xs text-ms-warn">agreed {rate(l.agreed_rate)}</div>}</td>
                  <td className="py-2 pr-3 text-right">{money(l.amount)}<div className="text-xs text-ms-muted">+{Number(l.gst_pct)}% GST</div></td>
                </>}
                <td className="whitespace-nowrap py-2 pr-3">{shortDate(l.due_date)}</td>
                <td className="py-2 text-right">{Number(l.received_qty) === 0 ? '—' : <>{qty(l.accepted_qty, l.unit)} passed
                  {Number(l.rejected_qty) > 0 && <div className="text-xs text-ms-bad">{qty(l.rejected_qty, l.unit)} rejected</div>}
                  {Number(l.received_qty) - Number(l.accepted_qty) - Number(l.rejected_qty) > 0 && <div className="text-xs text-ms-warn">{qty(Number(l.received_qty) - Number(l.accepted_qty) - Number(l.rejected_qty), l.unit)} in quality check</div>}</>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {r && <div className="mt-3 space-y-0.5 border-t border-ms-line pt-3 text-right text-sm">
        <div>Before GST <b>{money(po.subtotal)}</b></div>
        <div>GST <b>{money(po.gst_amount)}</b></div>
        <div className="text-base">Total <b>{money(po.total)}</b></div>
      </div>}
      {po.notes && <p className="mt-3 text-sm"><b>Note to vendor:</b> {po.notes}</p>}
    </Card>
  );
}

function LineEditor({ po, lines, onDone }: { po: PoRow; lines: PoLine[]; onDone: () => void }) {
  const [rows, setRows] = useState<EditLine[]>(lines.map((l) => ({
    id: l.id, item_id: l.item_id, description: l.description || '', qty: String(l.qty), unit: l.unit || 'nos', rate: String(l.rate ?? ''),
    due_date: l.due_date || '', vendor_code: l.vendor_code || '', label: l.description || '',
  })));
  const [notes, setNotes] = useState(po.notes || '');
  const [items, setItems] = useState<StockItem[]>([]);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  useEffect(() => {
    allRows<StockItem>('stock_item_list', '*', { is_active: true, is_stocked: true }, ['name', 'id']).then(setItems);
  }, []);
  const set = (i: number, k: keyof EditLine, v: string) => setRows((r) => r.map((x, j) => (j === i ? { ...x, [k]: v } : x)));
  const save = async () => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_po_save', { p_po: po.id, p: {
      notes, lines: rows.map((r) => ({ id: r.id || null, item_id: r.item_id, description: r.description, qty: r.qty, unit: r.unit, rate: r.rate,
        due_date: r.due_date || null, vendor_code: r.vendor_code })),
    } });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title="Edit lines">
      <div className="space-y-3">
        {rows.map((r, i) => (
          <div key={r.id || 'new' + i} className="rounded-ms border border-ms-line p-3">
            <div className="mb-2 flex items-center justify-between gap-2">
              {r.id ? <div className="font-semibold">{r.label}</div> : (
                <Select value={r.item_id || ''} onChange={(e) => {
                  const it = items.find((x) => x.id === e.target.value);
                  setRows((rs) => rs.map((x, j) => (j === i ? { ...x, item_id: it?.id || null, unit: it?.unit || x.unit, description: it ? it.name : x.description } : x)));
                }}>
                  <option value="">One-off part (describe it)</option>
                  {items.map((it) => <option key={it.id} value={it.id}>{it.name} ({it.unit})</option>)}
                </Select>
              )}
              <button className="text-xs font-semibold text-ms-muted hover:text-ms-bad" onClick={() => setRows((rs) => rs.filter((_, j) => j !== i))}>Remove</button>
            </div>
            <div className="grid gap-2 sm:grid-cols-5">
              <Field label="Description"><Input value={r.description} onChange={(e) => set(i, 'description', e.target.value)} /></Field>
              <Field label={`Quantity (${r.unit})`}><Input type="number" min="0" step="any" value={r.qty} onChange={(e) => set(i, 'qty', e.target.value)} /></Field>
              <Field label="Rate before GST"><Input type="number" min="0" step="any" value={r.rate} onChange={(e) => set(i, 'rate', e.target.value)} /></Field>
              <Field label="Due"><Input type="date" value={r.due_date} onChange={(e) => set(i, 'due_date', e.target.value)} /></Field>
              <Field label="Vendor's code"><Input value={r.vendor_code} onChange={(e) => set(i, 'vendor_code', e.target.value)} /></Field>
            </div>
          </div>
        ))}
        <Button variant="ghost" size="sm" onClick={() => setRows((r) => [...r, { item_id: null, description: '', qty: '', unit: 'nos', rate: '', due_date: '', vendor_code: '', label: '' }])}>Add a line</Button>
        <Field label="Note to the vendor (printed)"><Input value={notes} onChange={(e) => setNotes(e.target.value)} /></Field>
        {error && <Notice tone="bad">{error}</Notice>}
        <div className="flex gap-2">
          <Button onClick={save} disabled={busy}>{busy ? 'Saving…' : 'Save'}</Button>
          <Button variant="ghost" onClick={onDone}>Cancel</Button>
        </div>
        <p className="text-xs text-ms-muted">Lines you remove go back to the list of items to buy.</p>
      </div>
    </Card>
  );
}

function CancelBox({ onCancel, busy }: { onCancel: (reason: string) => void; busy: boolean }) {
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState('');
  if (!open) return <button className="text-sm font-semibold text-ms-muted hover:text-ms-bad" onClick={() => setOpen(true)}>Cancel this purchase order</button>;
  return (
    <Card title="Cancel this purchase order">
      <Field label="Why?"><Input value={reason} onChange={(e) => setReason(e.target.value)} /></Field>
      <p className="mt-2 text-xs text-ms-muted">Its items go back to the list of items to buy.</p>
      <div className="mt-3 flex gap-2"><Button variant="danger" disabled={busy || !reason.trim()} onClick={() => onCancel(reason)}>Cancel it</Button>
        <Button variant="ghost" onClick={() => setOpen(false)}>Keep it</Button></div>
    </Card>
  );
}
