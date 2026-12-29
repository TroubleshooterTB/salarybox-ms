'use client';

// One outside-work challan, shared by Stores and Purchase: lines, material we supply, approval, sending it, the
// vendor's link and what they said, and counting the work back in.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money, rpcError, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import VendorLinkCard from '@/components/purchase/VendorLinkCard';
import JobWorkExtra from '@/components/factory/JobWorkExtra';
import AdvanceCard from '@/components/factory/AdvanceCard';
import { dueText, qty, rate, shadeText, shortDate, type OnHand, type Vendor } from '@/lib/purchase';
import { CHALLAN_STATUS, CHALLAN_TONE, VENDOR_STATUS, type Challan, type ChallanLine, type ChallanReturn, type LinkEvent, type VendorProcess } from '@/lib/outside';

export default function ChallanView({ id, backHref, backLabel }: { id: string; backHref: string; backLabel: string }) {
  const [c, setC] = useState<Challan | null>(null);
  const [lines, setLines] = useState<ChallanLine[]>([]);
  const [returns, setReturns] = useState<ChallanReturn[]>([]);
  const [events, setEvents] = useState<LinkEvent[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState('');

  const load = useCallback(async () => {
    const [h, l, r, e] = await Promise.all([
      supabase.from('job_work_challan_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('job_work_challan_line_list').select('*').eq('challan_id', id).order('sort'),
      supabase.from('job_work_return_list').select('*').eq('challan_id', id).order('received_at', { ascending: false }),
      supabase.from('vendor_link_event_list').select('*').eq('ref_type', 'job_work_challan').eq('ref_id', id).order('created_at', { ascending: false }),
    ]);
    setC(h.data as Challan | null);
    setLines((l.data as ChallanLine[]) || []);
    setReturns((r.data as ChallanReturn[]) || []);
    setEvents((e.data as LinkEvent[]) || []);
    setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>) => {
    setBusy(true); setError(''); setInfo('');
    const { data, error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return null; }
    load(); return data ?? true;
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!c) return <Notice>This job work order was not found, or you cannot see it.</Notice>;

  const beforeSend = ['draft', 'to_approve', 'approved'].includes(c.status);
  const out = ['sent', 'partial'].includes(c.status);
  const send = async () => {
    const r = await run('os_jobwork_send', { p_challan: c.id });
    if (r === 'to_approve') setInfo('Sent to the Purchase Manager first: it has no agreed rate or is above it. You will be told when it is approved.');
    else if (r === 'sent') setInfo('Job work order numbered and marked as gone. Print it for the driver, and share the vendor link below.');
  };
  const pieces = lines.filter((l) => l.kind === 'pieces');
  const material = lines.filter((l) => l.kind === 'material');

  return (
    <>
      <div className="mb-2 text-sm"><Link href={backHref} className="text-ms-muted hover:text-ms-ink">← {backLabel}</Link></div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-3">{c.vendor_name}<Badge tone={c.late ? 'bad' : CHALLAN_TONE[c.status]}>{CHALLAN_STATUS[c.status]}</Badge></span>}
        subtitle={[c.number || 'Not numbered yet: gets its number when it goes', c.work_centre_name,
          c.due_back ? 'back by ' + shortDate(c.due_back) + (c.late ? ' (' + dueText(c.due_back) + ')' : '') : null].filter(Boolean).join(' · ')}
        actions={
          <div className="flex flex-wrap gap-2">
            <Link href={`/stores/outside/${c.id}/print`} target="_blank"><Button variant="ghost">{c.number ? 'Print' : 'Preview the printout'}</Button></Link>
            {c.can_edit && beforeSend && c.status !== 'to_approve' && <Button onClick={send} disabled={busy || lines.length === 0}>{c.status === 'approved' ? 'Mark as gone' : 'Send to vendor'}</Button>}
          </div>
        } />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-4"><Notice tone="ok">{info}</Notice></div>}
      {c.sees_rates && c.flags.length > 0 && beforeSend && (
        <div className="mb-4"><Notice tone="warn"><b>For the Purchase Manager to look at:</b><ul className="ml-4 list-disc">{c.flags.map((f) => <li key={f}>{f}</li>)}</ul></Notice></div>
      )}
      {c.status === 'draft' && c.approval_note && !c.approved_at && <div className="mb-4"><Notice tone="warn">Sent back by the Purchase Manager: {c.approval_note}</Notice></div>}
      {c.status === 'to_approve' && !c.can_approve && <div className="mb-4"><Notice>Waiting for the Purchase Manager to approve it before it goes.</Notice></div>}
      {c.status === 'to_approve' && c.can_approve && (
        <Card title="Approve this job work" className="mb-4">
          <Field label="Note" hint="Needed for either choice: say why it is fine, or what to change">
            <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Rate agreed on the phone" />
          </Field>
          <div className="mt-3 flex gap-2">
            <Button onClick={async () => { if (await run('os_jobwork_decide', { p_challan: c.id, p_approve: true, p_note: note || null })) setNote(''); }} disabled={busy}>Approve</Button>
            <Button variant="ghost" onClick={async () => { if (await run('os_jobwork_decide', { p_challan: c.id, p_approve: false, p_note: note || null })) setNote(''); }} disabled={busy}>Send back to change</Button>
          </div>
        </Card>
      )}

      {out && c.vendor_proposed_date && c.vendor_proposed_date !== c.due_back && (
        <div className="mb-4"><Notice tone="warn">The vendor says it will be ready on {shortDate(c.vendor_proposed_date)}{c.vendor_note ? `: “${c.vendor_note}”` : ''}.</Notice></div>
      )}

      <div className="grid gap-4 lg:grid-cols-3">
        <div className="space-y-4 lg:col-span-2">
          {beforeSend && c.can_edit
            ? <EditChallan c={c} pieces={pieces} material={material} onSaved={load} />
            : <LinesCard c={c} pieces={pieces} material={material} />}
          {out && c.can_receive && <ReceiveCard c={c} pieces={pieces} material={material} onDone={(msg) => { setInfo(msg); load(); }} />}
          {returns.length > 0 && (
            <Card title="Counted back">
              <ul className="divide-y divide-ms-line text-sm">
                {returns.map((r) => (
                  <li key={r.id} className="py-2">
                    <div><b>{r.description}</b>: {[r.qty_ok > 0 ? `${Number(r.qty_ok)} passed` : null, r.qty_rejected > 0 ? `${Number(r.qty_rejected)} rejected` : null,
                      r.qty_returned > 0 ? `${qty(r.qty_returned, r.unit)} returned unused` : null].filter(Boolean).join(', ')}</div>
                    <div className="text-xs text-ms-muted">{when(r.received_at)}{r.received_by_name ? ' · ' + r.received_by_name : ''}{r.vendor_challan_ref ? ' · vendor challan ' + r.vendor_challan_ref : ''}</div>
                    {r.reason && <div className="text-xs text-ms-bad">Rejected because: {r.reason}</div>}
                  </li>
                ))}
              </ul>
            </Card>
          )}
          <Card title="Files">
            <Attachments entityType="job_work_challan" entityId={c.id} canAdd={c.can_edit || c.can_receive} canRemove={c.can_edit}
              title="Challan copies, vendor invoice and photos" emptyText="No files yet. The vendor's invoice and photos from their link appear here too." />
          </Card>
        </div>
        <div className="space-y-4">
          <JobWorkExtra challanId={c.id} />
          <AdvanceCard challanId={c.id} />
          {out && (c.can_edit || c.can_receive) && (
            <VendorLinkCard refType="job_work_challan" refId={c.id} vendorPhone={c.vendor_phone} vendorEmail={c.vendor_email}
              docLabel={`Job work order ${c.number}`} createdAt={c.link_created_at} seenAt={c.link_seen_at} />
          )}
          <Card title="What the vendor said">
            {c.vendor_status ? <p className="mb-2 text-sm"><Badge tone={c.vendor_status === 'ready' ? 'ok' : 'neutral'}>{VENDOR_STATUS[c.vendor_status]}</Badge> <span className="text-ms-muted">{when(c.vendor_status_at)}</span></p> : null}
            {events.length === 0 ? <p className="text-sm text-ms-muted">Nothing yet.{out ? ' Share the vendor link so they can update you.' : ''}</p> : (
              <ul className="space-y-1 text-sm">{events.map((e) => <li key={e.id}>{e.body} <span className="text-xs text-ms-muted">· {when(e.created_at)}</span></li>)}</ul>
            )}
          </Card>
          <Card title="Vendor">
            <div className="space-y-1 text-sm">
              <div className="font-semibold"><Link href={`/purchase/vendors?open=${c.vendor_id}`} className="hover:text-ms-accent">{c.vendor_name}</Link></div>
              {c.vendor_address && <div className="text-ms-muted">{c.vendor_address}</div>}
              {c.vendor_gstin && <div>GSTIN {c.vendor_gstin}</div>}
              {c.vendor_phone && <div>{c.vendor_phone}</div>}
            </div>
          </Card>
          <Card title="History">
            <ul className="space-y-1 text-sm">
              <li>Made {when(c.created_at)}{c.created_by_name ? ' by ' + c.created_by_name : ''}</li>
              {c.submitted_at && <li>Sent for approval {when(c.submitted_at)}</li>}
              {c.approved_at && <li>Approved {when(c.approved_at)} by {c.approved_by_name}{c.approval_note ? ': ' + c.approval_note : ''}</li>}
              {c.sent_at && <li>Gone to the vendor {when(c.sent_at)}{c.sent_by_name ? ' · ' + c.sent_by_name : ''}</li>}
              {c.closed_at && <li>All back {when(c.closed_at)}</li>}
              {c.cancelled_at && <li className="text-ms-bad">Cancelled {when(c.cancelled_at)}: {c.cancel_reason}</li>}
            </ul>
          </Card>
          {c.can_edit && beforeSend && <CancelBox busy={busy} onCancel={(reason) => run('os_jobwork_cancel', { p_challan: c.id, p_reason: reason })} />}
        </div>
      </div>
    </>
  );
}

function lineMeta(l: ChallanLine) {
  return [l.order_number ? l.order_number + (l.contact_name ? ' · ' + l.contact_name : '') : null,
    l.kind === 'material' && l.shade_code ? shadeText(l.shade_code, l.shade_name) : null, l.note].filter(Boolean).join(' · ');
}

function LinesCard({ c, pieces, material }: { c: Challan; pieces: ChallanLine[]; material: ChallanLine[] }) {
  return (
    <>
      <Card title="Pieces going out">
        <ul className="divide-y divide-ms-line">
          {pieces.map((l) => (
            <li key={l.id} className="flex items-start justify-between gap-3 py-2">
              <div className="min-w-0">
                <div className="font-semibold">{Number(l.qty)} × {l.description}</div>
                <div className="text-xs text-ms-muted">{lineMeta(l)}</div>
              </div>
              <div className="shrink-0 text-right text-sm">
                {c.sees_rates && l.rate != null && <div>{rate(l.rate)} each</div>}
                {['sent', 'partial', 'back'].includes(c.status) && <div className="text-xs text-ms-muted">{Number(l.qty_back)} back{l.qty_rejected > 0 ? ` · ${Number(l.qty_rejected)} rejected` : ''}</div>}
              </div>
            </li>
          ))}
          {pieces.length === 0 && <li className="py-2 text-sm text-ms-muted">No pieces.</li>}
        </ul>
      </Card>
      {material.length > 0 && (
        <Card title="Material we supply">
          <ul className="divide-y divide-ms-line">
            {material.map((l) => (
              <li key={l.id} className="flex items-start justify-between gap-3 py-2">
                <div className="min-w-0"><div className="font-semibold">{qty(l.qty, l.unit)} · {l.description}</div><div className="text-xs text-ms-muted">{lineMeta(l)}</div></div>
                <div className="shrink-0 text-right text-xs text-ms-muted">
                  {l.qty_returned > 0 && <div>{qty(l.qty_returned, l.unit)} returned</div>}
                  {l.qty_used > 0 && <div>{qty(l.qty_used, l.unit)} used</div>}
                </div>
              </li>
            ))}
          </ul>
        </Card>
      )}
      {c.sees_rates && c.total_value != null && <p className="text-right text-sm text-ms-muted">Value on the challan (for GST): {money(c.total_value)}</p>}
    </>
  );
}

interface EditRow { id: string; qty: string; note: string; rate: string; value: string; remove: boolean }

function EditChallan({ c, pieces, material, onSaved }: { c: Challan; pieces: ChallanLine[]; material: ChallanLine[]; onSaved: () => void }) {
  const all = [...pieces, ...material];
  const [rows, setRows] = useState<Record<string, EditRow>>(() => Object.fromEntries(all.map((l) => [l.id,
    { id: l.id, qty: String(Number(l.qty)), note: l.note || '', rate: l.rate == null ? '' : String(Number(l.rate)), value: l.value == null ? '' : String(Number(l.value)), remove: false }])));
  const [head, setHead] = useState({ due_back: c.due_back || '', transport: c.transport || '', notes: c.notes || '', vendor_id: c.vendor_id });
  const [vendors, setVendors] = useState<{ id: string; name: string; does: boolean }[]>([]);
  const [stock, setStock] = useState<OnHand[]>([]);
  const [add, setAdd] = useState({ key: '', qty: '', order_id: pieces.find((p) => p.order_id)?.order_id || '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [saved, setSaved] = useState(false);

  useEffect(() => {
    (async () => {
      const [p, s] = await Promise.all([
        supabase.from('vendor_process_list').select('*').eq('work_centre_id', c.work_centre_id),
        allPages(() => supabase.from('stock_on_hand').select('*').eq('location_kind', 'store').gt('qty', 0).order('item_name').order('item_id').order('location_id').order('lot_id')),
      ]);
      const doers = (p.data as VendorProcess[]) || [];
      let list = doers.map((d) => ({ id: d.vendor_id, name: d.vendor_name + (d.rate != null && c.sees_rates ? ` · ${rate(d.rate)}` : '') + (d.preferred ? ' (usual)' : ''), does: true }));
      if (c.can_change_vendor) {
        const { data } = await allPages(() => supabase.from('vendor_list').select('id, name, is_active').eq('is_active', true).order('name').order('id'));
        const others = ((data as Pick<Vendor, 'id' | 'name'>[]) || []).filter((v) => !doers.some((d) => d.vendor_id === v.id)).map((v) => ({ id: v.id, name: v.name + ' (no agreed rate)', does: false }));
        list = [...list, ...others];
      }
      setVendors(list);
      setStock((s.data as OnHand[]) || []);
    })();
  }, [c.work_centre_id, c.can_change_vendor, c.sees_rates]);

  const set = (id: string, k: keyof EditRow, v: string | boolean) => setRows((r) => ({ ...r, [id]: { ...r[id], [k]: v } }));
  const orders = [...new Map(pieces.filter((p) => p.order_id).map((p) => [p.order_id!, p.order_number || ''])).entries()];

  const save = async (extra?: Record<string, unknown>) => {
    setBusy(true); setError(''); setSaved(false);
    const payload: Record<string, unknown> = {
      due_back: head.due_back, transport: head.transport, notes: head.notes,
      lines: Object.values(rows).map((r) => (r.remove ? { id: r.id, remove: true }
        : { id: r.id, qty: r.qty, note: r.note, ...(c.sees_rates ? { rate: r.rate, value: r.value } : {}) })),
      ...extra,
    };
    if (c.can_change_vendor && head.vendor_id !== c.vendor_id) payload.vendor_id = head.vendor_id;
    const { error: e } = await supabase.rpc('os_jobwork_challan_save', { p_challan: c.id, p: payload });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    setSaved(true); onSaved();
  };
  const addMaterial = () => {
    const s = stock.find((x) => `${x.item_id}|${x.lot_id || ''}` === add.key);
    if (!s) return;
    save({ lines: [...Object.values(rows).map((r) => (r.remove ? { id: r.id, remove: true } : { id: r.id, qty: r.qty, note: r.note })),
      { item_id: s.item_id, lot_id: s.lot_id, qty: add.qty, order_id: add.order_id || null }] });
  };

  return (
    <Card title="Lines on this job work order">
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {saved && <div className="mb-3"><Notice tone="ok">Saved.</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Field label="Vendor" hint={c.can_change_vendor ? undefined : 'Only purchase can move work to another vendor'}>
          <Select value={head.vendor_id} disabled={!c.can_change_vendor} onChange={(e) => setHead({ ...head, vendor_id: e.target.value })}>
            {!vendors.some((v) => v.id === c.vendor_id) && <option value={c.vendor_id}>{c.vendor_name}</option>}
            {vendors.map((v) => <option key={v.id} value={v.id}>{v.name}</option>)}
          </Select>
        </Field>
        <Field label="Back by"><Input type="date" value={head.due_back} onChange={(e) => setHead({ ...head, due_back: e.target.value })} /></Field>
        <Field label="Vehicle or transport" hint="Printed on the challan"><Input value={head.transport} onChange={(e) => setHead({ ...head, transport: e.target.value })} placeholder="e.g. MH12 AB 1234 · tempo" /></Field>
      </div>
      <h3 className="mb-1 text-xs font-semibold uppercase tracking-wider text-ms-muted">Pieces going out</h3>
      <ul className="mb-4 divide-y divide-ms-line">
        {[...pieces, ...material].map((l) => {
          const r = rows[l.id]; if (!r) return null;
          return (
            <li key={l.id} className={`py-2 ${r.remove ? 'opacity-40' : ''}`}>
              {l.kind === 'material' && l === material[0] && <h3 className="mb-1 mt-2 text-xs font-semibold uppercase tracking-wider text-ms-muted">Material we supply</h3>}
              <div className="flex items-start justify-between gap-2">
                <div className="min-w-0"><div className="font-semibold">{l.description}</div><div className="text-xs text-ms-muted">{lineMeta(l)}</div></div>
                <button className="shrink-0 text-xs text-ms-muted hover:text-ms-bad" onClick={() => set(l.id, 'remove', !r.remove)}>{r.remove ? 'Keep' : 'Take off'}</button>
              </div>
              {!r.remove && (
                <div className={`mt-1 grid gap-2 ${c.sees_rates ? 'grid-cols-2 sm:grid-cols-4' : 'grid-cols-2'}`}>
                  <Field label={l.kind === 'material' ? `How much (${l.unit})` : 'Pieces'}><Input type="number" min="0" step="any" value={r.qty} onChange={(e) => set(l.id, 'qty', e.target.value)} /></Field>
                  {l.kind === 'pieces' && <Field label="Shade or note"><Input value={r.note} onChange={(e) => set(l.id, 'note', e.target.value)} /></Field>}
                  {c.sees_rates && l.kind === 'pieces' && <Field label="Rate each (₹)" hint={l.agreed_rate != null ? 'Agreed ' + rate(l.agreed_rate) : 'No agreed rate'}><Input type="number" min="0" step="any" value={r.rate} onChange={(e) => set(l.id, 'rate', e.target.value)} /></Field>}
                  {c.sees_rates && <Field label="Value for GST (₹)"><Input type="number" min="0" step="any" value={r.value} onChange={(e) => set(l.id, 'value', e.target.value)} /></Field>}
                </div>
              )}
            </li>
          );
        })}
      </ul>
      <div className="rounded-ms border border-dashed border-ms-line p-3">
        <div className="mb-2 text-sm font-semibold">Add material we supply</div>
        <p className="mb-2 text-xs text-ms-muted">For example fabric for the cushion maker. It moves from the store to the vendor&apos;s place when the challan goes; what does not come back counts as used on the order.</p>
        <div className="grid gap-2 sm:grid-cols-4">
          <div className="sm:col-span-2"><Field label="Item and batch">
            <Select value={add.key} onChange={(e) => setAdd({ ...add, key: e.target.value })}>
              <option value="">Pick from the store…</option>
              {stock.map((s) => <option key={`${s.item_id}|${s.lot_id || ''}`} value={`${s.item_id}|${s.lot_id || ''}`}>
                {s.item_name}{s.shade_code ? ' · ' + shadeText(s.shade_code, s.shade_name) : s.lot_no ? ' · ' + s.lot_no : ''} · {qty(s.qty, s.unit)} in store</option>)}
            </Select>
          </Field></div>
          <Field label="How much"><Input type="number" min="0" step="any" value={add.qty} onChange={(e) => setAdd({ ...add, qty: e.target.value })} /></Field>
          <Field label="For order">
            <Select value={add.order_id} onChange={(e) => setAdd({ ...add, order_id: e.target.value })}>
              <option value="">None</option>
              {orders.map(([oid, num]) => <option key={oid} value={oid}>{num}</option>)}
            </Select>
          </Field>
        </div>
        <Button variant="ghost" className="mt-2" onClick={addMaterial} disabled={busy || !add.key || !(Number(add.qty) > 0)}>Add material</Button>
      </div>
      <div className="mt-4"><Field label="Note on the job work order"><Input value={head.notes} onChange={(e) => setHead({ ...head, notes: e.target.value })} placeholder="e.g. Handle with care, frames already primed" /></Field></div>
      <div className="mt-3 flex items-center justify-between gap-2">
        {c.sees_rates && c.total_value != null ? <span className="text-sm text-ms-muted">Value on the challan: {money(c.total_value)}</span> : <span />}
        <Button variant="ghost" onClick={() => save()} disabled={busy}>{busy ? 'Saving…' : 'Save changes'}</Button>
      </div>
    </Card>
  );
}

function ReceiveCard({ c, pieces, material, onDone }: { c: Challan; pieces: ChallanLine[]; material: ChallanLine[]; onDone: (msg: string) => void }) {
  const openPieces = pieces.filter((l) => Number(l.qty) - Number(l.qty_back) > 0);
  const openMat = material.filter((l) => Number(l.qty) - Number(l.qty_returned) - Number(l.qty_used) > 0);
  const [f, setF] = useState<Record<string, { ok: string; rejected: string; reason: string; returned: string }>>({});
  const [ref, setRef] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const get = (id: string) => f[id] || { ok: '', rejected: '', reason: '', returned: '' };
  const set = (id: string, k: 'ok' | 'rejected' | 'reason' | 'returned', v: string) => setF({ ...f, [id]: { ...get(id), [k]: v } });
  const allBack = () => setF(Object.fromEntries(openPieces.map((l) => [l.id, { ...get(l.id), ok: String(Number(l.qty) - Number(l.qty_back)) }])));

  const save = async () => {
    setBusy(true); setError('');
    const linesOut = [
      ...openPieces.map((l) => ({ line_id: l.id, ok: get(l.id).ok || 0, rejected: get(l.id).rejected || 0, reason: get(l.id).reason })),
      ...openMat.map((l) => ({ line_id: l.id, returned: get(l.id).returned || 0 })),
    ].filter((x) => Number((x as { ok?: string | number }).ok || 0) + Number((x as { rejected?: string | number }).rejected || 0) + Number((x as { returned?: string | number }).returned || 0) > 0);
    const { data, error: e } = await supabase.rpc('os_jobwork_receive', { p_challan: c.id, p: { vendor_challan_ref: ref, lines: linesOut } });
    setBusy(false);
    if (e) { setError(rpcError(e)); return; }
    setF({}); setRef('');
    onDone(data === 'back' ? 'Everything is back. Material left with the vendor counts as used on the order.' : 'Counted in. The rest is still with the vendor.');
  };

  if (openPieces.length === 0 && openMat.length === 0) return null;
  return (
    <Card title="Count the work back in" actions={openPieces.length > 0 ? <Button variant="ghost" onClick={allBack}>All back and fine</Button> : undefined}>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <p className="mb-3 text-sm text-ms-muted">Enter what came back now. Pieces with a problem go under rejected, with what was wrong; the order&apos;s team is told.</p>
      <ul className="space-y-3">
        {openPieces.map((l) => {
          const left = Number(l.qty) - Number(l.qty_back);
          return (
            <li key={l.id} className="rounded-ms border border-ms-line p-3">
              <div className="flex items-start justify-between gap-2"><div className="font-semibold">{l.description}</div><Badge>{left} still out</Badge></div>
              <div className="text-xs text-ms-muted">{lineMeta(l)}</div>
              <div className="mt-2 grid grid-cols-2 gap-2 sm:grid-cols-3">
                <Field label="Back and fine"><Input type="number" inputMode="numeric" min="0" value={get(l.id).ok} onChange={(e) => set(l.id, 'ok', e.target.value)} className="text-lg" /></Field>
                <Field label="Rejected"><Input type="number" inputMode="numeric" min="0" value={get(l.id).rejected} onChange={(e) => set(l.id, 'rejected', e.target.value)} className="text-lg" /></Field>
                {Number(get(l.id).rejected) > 0 && <Field label="What was wrong"><Input value={get(l.id).reason} onChange={(e) => set(l.id, 'reason', e.target.value)} placeholder="e.g. Patchy coat" /></Field>}
              </div>
            </li>
          );
        })}
        {openMat.map((l) => {
          const left = Number(l.qty) - Number(l.qty_returned) - Number(l.qty_used);
          return (
            <li key={l.id} className="rounded-ms border border-ms-line p-3">
              <div className="flex items-start justify-between gap-2"><div className="font-semibold">{l.description}</div><Badge>{qty(left, l.unit)} with vendor</Badge></div>
              <div className="mt-2"><Field label={`Unused material returned (${l.unit})`}><Input type="number" min="0" step="any" value={get(l.id).returned} onChange={(e) => set(l.id, 'returned', e.target.value)} /></Field></div>
            </li>
          );
        })}
      </ul>
      <div className="mt-3"><Field label="Vendor's challan number"><Input value={ref} onChange={(e) => setRef(e.target.value)} /></Field></div>
      <Button className="mt-3 w-full sm:w-auto" onClick={save} disabled={busy}>{busy ? 'Saving…' : 'Count in'}</Button>
    </Card>
  );
}

function CancelBox({ onCancel, busy }: { onCancel: (reason: string) => void; busy: boolean }) {
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState('');
  if (!open) return <button className="text-sm text-ms-muted hover:text-ms-bad" onClick={() => setOpen(true)}>Cancel this job work order…</button>;
  return (
    <Card title="Cancel this job work order">
      <p className="mb-2 text-sm text-ms-muted">The pieces go back to the list to send.</p>
      <Field label="Why"><Input value={reason} onChange={(e) => setReason(e.target.value)} /></Field>
      <div className="mt-2 flex gap-2">
        <Button variant="ghost" onClick={() => onCancel(reason)} disabled={busy || !reason.trim()}>Cancel job work order</Button>
        <Button variant="ghost" onClick={() => setOpen(false)}>Keep it</Button>
      </div>
    </Card>
  );
}
