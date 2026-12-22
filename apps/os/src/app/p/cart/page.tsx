'use client';

// Cart: check the items, add custom items, choose delivery to your store or straight to your customer, and send.
// Catalogue items within your credit are booked at once; custom items are priced by us the same working day.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { readCart, writeCart, type CartLine } from '@/lib/partners';
import { usePartner } from '../PartnerShell';

export default function CartPage() {
  const { home, reload } = usePartner();
  const router = useRouter();
  const [lines, setLines] = useState<CartLine[]>([]);
  const [custom, setCustom] = useState({ description: '', qty: '1', finish_note: '' });
  const [d, setD] = useState({ deliver_to: 'store', customer_name: '', site_address: '', site_city: '', site_pincode: '', site_phone: '', note: '' });
  const [err, setErr] = useState('');
  const [busy, setBusy] = useState(false);
  useEffect(() => setLines(readCart()), []);
  const save = (l: CartLine[]) => { setLines(l); writeCart(l); };
  const send = async () => {
    setBusy(true); setErr('');
    const s = await supabase.rpc('os_partner_order_save', { p: { ...d, lines } });
    if (s.error) { setBusy(false); setErr(rpcError(s.error)); return; }
    const r = await supabase.rpc('os_partner_order_submit', { p_id: s.data });
    setBusy(false);
    if (r.error) { setErr(rpcError(r.error)); router.push(`/p/orders/${s.data}`); return; }
    save([]); reload(); router.push(`/p/orders/${s.data}?sent=${r.data}`);
  };
  const total = lines.reduce((s, l) => s + (l.mrp || 0) * l.qty, 0);
  const net = lines.reduce((s, l) => s + (l.net || 0) * l.qty, 0);
  const set = (k: keyof typeof d) => (e: { target: { value: string } }) => setD({ ...d, [k]: e.target.value });
  return (
    <>
      <PageHeader title="Cart" subtitle="Catalogue items within your credit are booked at once. Custom items are priced by us the same working day." />
      <Card title="Items">
        {lines.length === 0 ? <p className="text-sm text-ms-muted">Nothing yet. <Link className="underline" href="/p/catalogue">Open the catalogue</Link> or add a custom item below.</p> : (
          <Table head={['Item', 'Finish / note', 'Qty', 'MRP', ...(home.owner ? ['Your price'] : []), '']}>
            {lines.map((l, i) => (
              <tr key={i} className="border-t border-ms-line">
                <td className="py-2 pr-3">{l.description}{!l.product_id && <div className="text-xs text-ms-muted">custom: we will price it</div>}</td>
                <td className="py-2 pr-3"><Input value={l.finish_note || ''} onChange={(e) => save(lines.map((x, k) => k === i ? { ...x, finish_note: e.target.value } : x))} /></td>
                <td className="py-2 pr-3"><Input className="w-16" value={String(l.qty)} onChange={(e) => save(lines.map((x, k) => k === i ? { ...x, qty: Math.max(1, Number(e.target.value) || 1) } : x))} /></td>
                <td className="py-2 pr-3">{l.mrp ? money(l.mrp * l.qty) : '—'}</td>
                {home.owner && <td className="py-2 pr-3">{l.net ? money(l.net * l.qty) : '—'}</td>}
                <td className="py-2 pr-3"><Button size="sm" variant="ghost" onClick={() => save(lines.filter((_, k) => k !== i))}>Remove</Button></td>
              </tr>
            ))}
          </Table>
        )}
        {lines.length > 0 && <div className="mt-3 text-sm">MRP total {money(total)}{home.owner && net > 0 && <> · your price {money(net)} incl. GST</>}</div>}
        <div className="mt-4 grid gap-2 sm:grid-cols-[1fr_1fr_80px_auto] sm:items-end">
          <Field label="Custom item"><Input value={custom.description} onChange={(e) => setCustom({ ...custom, description: e.target.value })} placeholder="Swing 1.2 m wide in teak" /></Field>
          <Field label="Finish / size"><Input value={custom.finish_note} onChange={(e) => setCustom({ ...custom, finish_note: e.target.value })} /></Field>
          <Field label="Qty"><Input value={custom.qty} onChange={(e) => setCustom({ ...custom, qty: e.target.value })} /></Field>
          <Button size="sm" variant="ghost" disabled={!custom.description.trim()} onClick={() => {
            save([...lines, { description: custom.description.trim(), qty: Math.max(1, Number(custom.qty) || 1), finish_note: custom.finish_note || undefined }]);
            setCustom({ description: '', qty: '1', finish_note: '' });
          }}>Add custom item</Button>
        </div>
      </Card>
      <Card title="Delivery" className="mt-5">
        <Field label="Deliver to">
          <Select value={d.deliver_to} onChange={set('deliver_to')}>
            <option value="store">My store</option>
            <option value="customer">Straight to my customer (we deliver and install)</option>
          </Select>
        </Field>
        {d.deliver_to === 'customer' && (
          <div className="mt-3 grid gap-3 sm:grid-cols-3">
            <Field label="Customer's name"><Input value={d.customer_name} onChange={set('customer_name')} /></Field>
            <Field label="Phone at site"><Input value={d.site_phone} onChange={set('site_phone')} /></Field>
            <Field label="Address"><Input value={d.site_address} onChange={set('site_address')} /></Field>
            <Field label="City"><Input value={d.site_city} onChange={set('site_city')} /></Field>
            <Field label="Pincode"><Input value={d.site_pincode} onChange={set('site_pincode')} /></Field>
          </div>
        )}
        <div className="mt-3"><Field label="Note for us"><Input value={d.note} onChange={set('note')} /></Field></div>
        {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
        <div className="mt-4"><Button onClick={send} disabled={busy || lines.length === 0 || home.partner.status !== 'active'}>{busy ? 'Sending…' : 'Send order'}</Button></div>
      </Card>
    </>
  );
}
