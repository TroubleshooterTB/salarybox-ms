'use client';

// One order at dispatch: the checks before it may leave, its boxes and labels, booking the vehicle,
// scanning boxes onto it and the delivery proof (who received it, photos, signature).
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps, Table } from '@ms/ui/components';
import { ArrowRight } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ProductList } from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { money, rpcError, when } from '@/lib/sales';
import { uploadAttachment } from '@/lib/files';
import { serverCall } from '@/lib/connect';
import Attachments from '@/components/os/Attachments';
import SignaturePad from '@/components/dispatch/SignaturePad';
import { SHIP_MODE, STAGE, cm, count, type DispatchOrder, type OrderBox, type ShipMode, type Shipment } from '@/lib/dispatch';

const BLANK_BOOK = { mode: 'transporter' as ShipMode, carrier: '', ref: '', vehicle: '', driver: '', phone: '', freight: '', insured: false };

export default function DispatchOrderPage() {
  const { id } = useParams<{ id: string }>();
  const [o, setO] = useState<DispatchOrder | null>(null);
  const photos = useLinePhotos('orders', [o?.order_id]);
  const [boxes, setBoxes] = useState<OrderBox[]>([]);
  const [ships, setShips] = useState<Shipment[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [book, setBook] = useState(BLANK_BOOK);
  const [newBox, setNewBox] = useState({ label: '', l: '', w: '', h: '', kg: '' });
  const [release, setRelease] = useState('');

  const load = useCallback(async () => {
    const [a, b, c] = await Promise.all([
      supabase.from('dispatch_order_list').select('*').eq('order_id', id).maybeSingle(),
      supabase.from('order_box_list').select('*').eq('order_id', id).order('seq'),
      supabase.from('shipment_list').select('*').eq('order_id', id).neq('status', 'cancelled').order('booked_at'),
    ]);
    setO((a.data as DispatchOrder) || null); setBoxes((b.data as OrderBox[]) || []); setShips((c.data as Shipment[]) || []); setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok?: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    if (ok) setMsg({ tone: 'ok', text: ok });
    await load(); return true;
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!o) return <Card><p className="text-sm text-ms-muted">Order not found, or not open for dispatch.</p></Card>;

  const st = STAGE[o.status] || { label: o.status, tone: 'neutral' as const };
  const canPack = o.can_dispatch && ['in_production', 'ready'].includes(o.status) && boxes.every((b) => b.status === 'packed' && !b.shipment_id);
  const unshipped = boxes.filter((b) => !b.shipment_id && b.status === 'packed').length;
  const num = (v: string) => (v.trim() === '' ? null : Number(v));

  const checks: { label: string; ok: boolean; note?: string }[] = [
    { label: 'Made and checked', ok: ['ready', 'dispatched', 'delivered'].includes(o.status), note: o.open_cards > 0 ? `${count(o.open_cards, 'job card', 'job cards')} open` : undefined },
    { label: 'Packed', ok: boxes.length > 0, note: boxes.length ? count(boxes.length, 'box', 'boxes') : undefined },
    { label: 'Tax invoice issued', ok: o.gate.invoice, note: o.invoice_number || (o.invoice_status === 'draft' ? 'Draft with Accounts' : undefined) },
    { label: o.gate.pay_first ? 'Fully paid' : 'Payment as per the terms', ok: !o.gate.pay_first || o.gate.paid || o.gate.released,
      note: o.gate.released ? `Let go by the GM: ${o.dispatch_release_note}` : o.due && o.due.balance > 0 ? `${money(o.due.balance)} still due` : undefined },
  ];

  return (
    <>
      <div className="mb-1 text-xs text-ms-muted"><Link href="/dispatch" className="hover:underline">To pack and ship</Link></div>
      <PageHeader title={o.number || 'Order'}
        subtitle={[o.contact_name, o.site_city, o.salesperson_name, o.installation_needed ? 'needs installation' : null].filter(Boolean).join(' · ')}
        actions={<div className="flex items-center gap-2"><Badge tone={st.tone}>{st.label}</Badge>
          <Link href={`/orders/${o.order_id}`}><Button size="sm" variant="ghost">Order page</Button></Link>
          {boxes.length > 0 && <Link href={`/dispatch/${o.order_id}/labels`}><Button size="sm" variant="ghost">Print box labels</Button></Link>}</div>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {(() => {
        const made = ['ready', 'dispatched', 'delivered'].includes(o.status);
        const booked = ships.length > 0;
        const left = o.status === 'dispatched' || o.status === 'delivered' || ships.some((x) => x.status !== 'booked');
        const at = o.status === 'delivered' ? 6 : !made ? 0 : boxes.length === 0 ? 1 : !o.gate.ok && !booked ? 2 : unshipped > 0 && !booked ? 3 : !left ? 4 : 5;
        const next = [
          `Still being made: ${count(o.open_cards, 'job card', 'job cards')} left.`,
          'Press "Make boxes from the packing list", check the boxes, then print the labels.',
          `Waiting for: ${o.gate.reasons.join(', ').toLowerCase() || 'the checks on the right'}. Accounts issues the invoice and the salesperson collects the balance.`,
          'Everything is in order. Book the vehicle below.',
          'Scan each box as it goes on the vehicle, then press "All loaded, vehicle leaves".',
          'When it arrives, write who received it and take their signature.',
          'Delivered. Nothing more to do here.',
        ][at];
        return (
          <div className="mb-6 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Made and checked', 'Packed', 'Invoice and payment', 'Vehicle booked', 'On the way', 'Delivered']} current={at} />
            <div className="mt-4 flex items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
              <div className="text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
            </div>
          </div>
        );
      })()}

      <div className="grid gap-6 lg:grid-cols-[1fr_340px]">
        <div className="grid gap-6">
          <Card className={o.can_dispatch && o.gate.ok && unshipped > 0 && ships.length === 0 ? 'order-last' : ''} title={`Boxes (${boxes.length})`} actions={canPack && (
            <Button size="sm" variant={boxes.length ? 'ghost' : 'primary'} disabled={busy}
              onClick={() => { if (!boxes.length || confirm('Start the boxes again from the packing list? Printed labels will no longer match.')) run('os_order_pack', { p_order: o.order_id }, 'Boxes made from the packing list.'); }}>
              {boxes.length ? 'Start again from the list' : 'Make boxes from the packing list'}</Button>)}>
            {boxes.length === 0 ? <p className="text-sm text-ms-muted">Not packed yet. Boxes come from how each product is packed; one box per piece if not set.</p> : (
              <Table head={['Box', 'What is inside', 'Size', 'Weight', 'Code', '']}>
                {boxes.map((b) => (
                  <tr key={b.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3 whitespace-nowrap">{b.seq} of {b.of_total}</td>
                    <td className="py-2 pr-3">{b.label}</td>
                    <td className="py-2 pr-3 whitespace-nowrap text-ms-muted">{cm(b)}</td>
                    <td className="py-2 pr-3">{b.kg ? `${b.kg} kg` : '—'}</td>
                    <td className="py-2 pr-3 font-mono text-xs">{b.code}</td>
                    <td className="py-2 text-right">
                      {b.status !== 'packed' ? <Badge tone={b.status === 'delivered' ? 'ok' : 'warn'}>{b.status === 'delivered' ? 'Delivered' : 'On vehicle'}</Badge>
                        : canPack && <button className="text-xs text-ms-bad hover:underline" disabled={busy}
                          onClick={() => run('os_box_save', { p_order: o.order_id, p_box: b.id, p_label: null, p_l: null, p_w: null, p_h: null, p_kg: null, p_remove: true })}>Remove</button>}
                    </td>
                  </tr>
                ))}
              </Table>
            )}
            {canPack && (
              <details className="mt-4 group">
              <summary className="cursor-pointer text-sm font-semibold text-ms-accent">+ Add a box by hand</summary>
              <div className="mt-3 grid grid-cols-2 gap-2 md:grid-cols-[2fr_repeat(4,1fr)_auto] md:items-end">
                <Field label="Add a box"><Input value={newBox.label} placeholder="e.g. Hardware kit" onChange={(e) => setNewBox({ ...newBox, label: e.target.value })} /></Field>
                <Field label="L cm"><Input inputMode="decimal" value={newBox.l} onChange={(e) => setNewBox({ ...newBox, l: e.target.value })} /></Field>
                <Field label="W cm"><Input inputMode="decimal" value={newBox.w} onChange={(e) => setNewBox({ ...newBox, w: e.target.value })} /></Field>
                <Field label="H cm"><Input inputMode="decimal" value={newBox.h} onChange={(e) => setNewBox({ ...newBox, h: e.target.value })} /></Field>
                <Field label="kg"><Input inputMode="decimal" value={newBox.kg} onChange={(e) => setNewBox({ ...newBox, kg: e.target.value })} /></Field>
                <Button size="sm" disabled={busy || !newBox.label.trim()} onClick={async () => {
                  if (await run('os_box_save', { p_order: o.order_id, p_box: null, p_label: newBox.label, p_l: num(newBox.l), p_w: num(newBox.w), p_h: num(newBox.h), p_kg: num(newBox.kg), p_remove: false }))
                    setNewBox({ label: '', l: '', w: '', h: '', kg: '' });
                }}>Add</Button>
              </div>
              </details>
            )}
          </Card>

          {ships.map((s) => <ShipmentCard key={s.id} s={s} canAct={o.can_dispatch} onChange={load} setMsg={setMsg} />)}

          {o.can_dispatch && o.gate.ok && unshipped > 0 && (
            <Card title={`Book a vehicle for ${count(unshipped, 'box', 'boxes')}`}>
              <div className="grid gap-3 md:grid-cols-2">
                <Field label="How it goes"><Select value={book.mode} onChange={(e) => setBook({ ...book, mode: e.target.value as ShipMode })}>
                  {(Object.keys(SHIP_MODE) as ShipMode[]).map((k) => <option key={k} value={k}>{SHIP_MODE[k]}</option>)}</Select></Field>
                {book.mode === 'transporter' && <Field label="Transporter"><Input value={book.carrier} placeholder="e.g. VRL Logistics" onChange={(e) => setBook({ ...book, carrier: e.target.value })} /></Field>}
                <Field label={book.mode === 'shiprocket' ? 'AWB number' : book.mode === 'porter' ? 'Porter booking id' : book.mode === 'shiprocket_cargo' ? 'LR number' : 'LR number (optional)'}>
                  <Input value={book.ref} onChange={(e) => setBook({ ...book, ref: e.target.value })} /></Field>
                <Field label="Vehicle number"><Input value={book.vehicle} placeholder="MH12 AB 1234" onChange={(e) => setBook({ ...book, vehicle: e.target.value })} /></Field>
                <Field label="Driver"><Input value={book.driver} onChange={(e) => setBook({ ...book, driver: e.target.value })} /></Field>
                <Field label="Driver's phone"><Input inputMode="tel" value={book.phone} onChange={(e) => setBook({ ...book, phone: e.target.value })} /></Field>
                <Field label="Freight ₹"><Input inputMode="decimal" value={book.freight} onChange={(e) => setBook({ ...book, freight: e.target.value })} /></Field>
                <label className="flex items-center gap-2 self-end pb-2 text-sm"><input type="checkbox" checked={book.insured} onChange={(e) => setBook({ ...book, insured: e.target.checked })} /> Insured in transit</label>
              </div>
              {(book.mode === 'shiprocket' || book.mode === 'shiprocket_cargo' || book.mode === 'porter') && (
                <div className="mt-3 rounded-ms bg-ms-surface-2 p-3 text-sm">
                  <p className="mb-2">Book it online and the {book.mode === 'porter' ? 'Porter booking id' : book.mode === 'shiprocket_cargo' ? 'LR number' : 'AWB number'}, freight and tracking fill in by themselves. Or book in their app and type the number above.</p>
                  <Button size="sm" disabled={busy} onClick={async () => {
                    setBusy(true); setMsg(null);
                    const r = await serverCall<{ awb?: string; provider_order_id?: string }>('/api/os/ship/book', { order_id: o.order_id, provider: book.mode, insured: book.insured });
                    setBusy(false);
                    if (r.error) setMsg({ tone: 'bad', text: r.error });
                    else { setMsg({ tone: 'ok', text: `Booked with ${SHIP_MODE[book.mode]}${r.awb || r.provider_order_id ? ` (${r.awb || r.provider_order_id})` : ''}. Scan each box as it is loaded.` }); setBook(BLANK_BOOK); await load(); }
                  }}>Book with {SHIP_MODE[book.mode]} online</Button>
                </div>
              )}
              <div className="mt-4"><Button disabled={busy} onClick={async () => {
                if (await run('os_shipment_book', { p_order: o.order_id, p_mode: book.mode, p_carrier: book.carrier, p_ref: book.ref, p_vehicle: book.vehicle,
                  p_driver: book.driver, p_driver_phone: book.phone, p_freight: num(book.freight), p_insured: book.insured }, 'Vehicle booked. Scan each box as it is loaded.')) setBook(BLANK_BOOK);
              }}>Book vehicle</Button></div>
            </Card>
          )}
        </div>

        <div className="grid content-start gap-6">
          <Card title={o.gate.ok ? 'Cleared to leave' : 'Before it can leave'}>
            <ul className="grid gap-2 text-sm">
              {checks.map((c) => (
                <li key={c.label} className="flex gap-2">
                  <span className={c.ok ? 'text-ms-ok' : 'text-ms-warn'}>{c.ok ? '✓' : '○'}</span>
                  <span>{c.label}{c.note && <span className="block text-xs text-ms-muted">{c.note}</span>}</span>
                </li>
              ))}
            </ul>
            {o.can_release && o.gate.pay_first && !o.gate.paid && !o.gate.released && o.status === 'ready' && (
              <div className="mt-4 border-t border-ms-line pt-3">
                <Field label="Let it leave before full payment (GM)"><Input value={release} placeholder="Why, e.g. cheque collected at site" onChange={(e) => setRelease(e.target.value)} /></Field>
                <div className="mt-2"><Button size="sm" variant="ghost" disabled={busy || !release.trim()}
                  onClick={() => run('os_dispatch_release', { p_order: o.order_id, p_note: release }, 'Allowed to leave.')}>Allow</Button></div>
              </div>
            )}
          </Card>
          {photos[o.order_id] && <Card title="What is going"><ProductList lines={photos[o.order_id]} /></Card>}
          <Card title="Site">
            <div className="grid gap-1 text-sm">
              <div>{o.site_address || '—'}</div>
              <div className="text-ms-muted">{[o.site_city, o.site_pincode].filter(Boolean).join(' ')}</div>
              {o.site_contact_name && <div className="mt-2">{o.site_contact_name}{o.site_contact_phone && <> · <a className="underline" href={`tel:${o.site_contact_phone}`}>{o.site_contact_phone}</a></>}</div>}
              {o.promised_date && <div className="mt-2 text-ms-muted">Promised {when(o.promised_date, false)}</div>}
            </div>
          </Card>
        </div>
      </div>
    </>
  );
}

function ShipmentCard({ s, canAct, onChange, setMsg }:
  { s: Shipment; canAct: boolean; onChange: () => Promise<void>; setMsg: (m: { tone: 'ok' | 'bad'; text: string } | null) => void }) {
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [recv, setRecv] = useState('');
  const [note, setNote] = useState('');
  const [last, setLast] = useState('');
  const [camera, setCamera] = useState(false);
  const video = useRef<HTMLVideoElement>(null);

  const scan = async (raw: string) => {
    const c = raw.trim(); if (!c) return;
    setBusy(true);
    const { data, error } = await supabase.rpc('os_box_scan', { p_shipment: s.id, p_code: c.replace(/^.*\//, '') });
    setBusy(false); setCode('');
    if (error) { setLast(`✗ ${rpcError(error)}`); return; }
    const d = data as { box: number; label: string; loaded: number; total: number };
    setLast(`✓ Box ${d.box}: ${d.label} · ${d.loaded} of ${d.total} loaded`); await onChange(); document.getElementById(`scan-${s.id}`)?.focus();
  };
  const act = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: ok }); await onChange();
  };

  // Camera scanning where the browser can read QR codes (Android Chrome); otherwise type or use a scanner gun.
  useEffect(() => {
    if (!camera) return;
    let stream: MediaStream | null = null; let timer: ReturnType<typeof setInterval> | null = null; let stop = false;
    const Detector = (window as unknown as { BarcodeDetector?: new (o: { formats: string[] }) => { detect: (v: HTMLVideoElement) => Promise<{ rawValue: string }[]> } }).BarcodeDetector;
    if (!Detector) { setLast('This phone cannot read QR codes in the browser: type the code under the QR instead.'); setCamera(false); return; }
    const det = new Detector({ formats: ['qr_code'] });
    navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' } }).then((st) => {
      stream = st; if (video.current) { video.current.srcObject = st; video.current.play(); }
      let busyScan = false;
      timer = setInterval(async () => {
        if (stop || busyScan || !video.current) return;
        busyScan = true;
        try { const r = await det.detect(video.current); if (r[0]) await scan(r[0].rawValue); } catch { /* keep trying */ }
        busyScan = false;
      }, 700);
    }).catch(() => { setLast('Camera not allowed.'); setCamera(false); });
    return () => { stop = true; if (timer) clearInterval(timer); stream?.getTracks().forEach((t) => t.stop()); };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [camera]);

  const title = `${SHIP_MODE[s.mode]}${s.carrier ? ` · ${s.carrier}` : ''}${s.vehicle ? ` · ${s.vehicle}` : ''}`;
  return (
    <Card title={title} actions={<Badge tone={s.status === 'delivered' ? 'ok' : s.status === 'loaded' ? 'warn' : 'accent'}>
      {s.status === 'booked' ? `Loading ${s.boxes_loaded}/${s.boxes}` : s.status === 'loaded' ? 'On the way' : 'Delivered'}</Badge>}>
      <div className="mb-3 text-sm text-ms-muted">
        {[s.ref && `Ref ${s.ref}`, s.driver_name && `Driver ${s.driver_name}`, s.driver_phone, s.freight != null && `Freight ${money(s.freight)}`, s.insured && 'Insured']
          .filter(Boolean).join(' · ')}
        <div>Booked {when(s.booked_at)} by {s.booked_by_name}{s.loaded_at && ` · left ${when(s.loaded_at)}`}{s.delivered_at && ` · delivered ${when(s.delivered_at)}`}</div>
        {(s.tracking_status || s.tracking_url) && (
          <div>Carrier says: <span className="font-semibold text-ms-ink">{s.tracking_status || 'booked'}</span>{s.last_tracked_at && ` (${when(s.last_tracked_at)})`}
            {s.tracking_url && <> · <a className="underline" href={s.tracking_url} target="_blank" rel="noreferrer">Track</a></>}</div>
        )}
      </div>
      {s.status === 'booked' && canAct && (
        <div className="grid gap-3">
          <div className="flex gap-2">
            <Input id={`scan-${s.id}`} autoFocus value={code} placeholder="Scan or type the box code" className="font-mono uppercase"
              onChange={(e) => setCode(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') scan(code); }} />
            <Button size="sm" disabled={busy || !code.trim()} onClick={() => scan(code)}>Load</Button>
            <Button size="sm" variant="ghost" onClick={() => setCamera(!camera)}>{camera ? 'Stop camera' : 'Camera'}</Button>
          </div>
          {camera && <video ref={video} className="h-48 w-full rounded-ms bg-black object-cover" muted playsInline />}
          {last && <p className={`text-sm ${last.startsWith('✓') ? 'text-ms-ok' : 'text-ms-bad'}`}>{last}</p>}
          <div className="flex gap-2">
            <Button disabled={busy || s.boxes_loaded < s.boxes} onClick={() => act('os_shipment_loaded', { p_shipment: s.id }, 'All boxes on board: the order has left.')}>
              All loaded, vehicle leaves</Button>
            <Button variant="ghost" disabled={busy} onClick={() => act('os_shipment_cancel', { p_shipment: s.id }, 'Booking cancelled.')}>Cancel booking</Button>
          </div>
          {s.boxes_loaded < s.boxes && <p className="text-xs text-ms-muted">{count(s.boxes - s.boxes_loaded, 'box', 'boxes')} still to scan. A missing box stops the vehicle from being marked as left.</p>}
        </div>
      )}
      {s.status === 'loaded' && canAct && (
        <div className="grid gap-3">
          <Field label="Received by"><Input value={recv} placeholder="Name of the person at site" onChange={(e) => setRecv(e.target.value)} /></Field>
          <Field label="Note (optional)"><Input value={note} placeholder="e.g. One box corner damaged, photo added" onChange={(e) => setNote(e.target.value)} /></Field>
          <Field label="Their signature"><SignaturePad busy={busy} onSave={async (f) => {
            setBusy(true);
            try { await uploadAttachment('shipment', s.id, f, { label: 'Signature' }); setMsg({ tone: 'ok', text: 'Signature saved.' }); }
            catch (e) { setMsg({ tone: 'bad', text: e instanceof Error ? e.message : 'Could not save the signature' }); }
            setBusy(false); await onChange();
          }} /></Field>
          <div><Button disabled={busy || !recv.trim()} onClick={() => act('os_shipment_delivered', { p_shipment: s.id, p_received_by: recv, p_note: note }, 'Delivery recorded.')}>
            Delivered</Button></div>
        </div>
      )}
      {s.status === 'delivered' && <p className="text-sm">Received by <b>{s.received_by_name}</b>{s.delivery_note && ` · ${s.delivery_note}`}</p>}
      {s.status !== 'booked' && (
        <div className="mt-4"><Attachments entityType="shipment" entityId={s.id} canAdd={canAct} canRemove={canAct}
          title="Delivery photos and signature" emptyText="Add photos of the boxes at site and the signed delivery note." /></div>
      )}
    </Card>
  );
}
