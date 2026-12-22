'use client';

// Export order: who the buyer abroad is, the currency and delivery terms, prices in that currency, the proforma invoice,
// the export invoice, box weights for the packing list, and the shipping bill and bill of lading.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { INCOTERM, PAYS_FREIGHT, SHIP_BY, fx, type ExportView, type Packing } from '@/lib/exports';

const EMPTY = {
  buyer_name: '', buyer_address: '', buyer_country: '', buyer_tax_id: '', buyer_ref: '', consignee: '', notify_party: '',
  currency: 'USD', fx_rate: '', incoterm: 'FOB', mode: 'sea', port_of_loading: '', port_of_discharge: '', final_destination: '',
  lut: true, freight: '', insurance: '', payment_terms: '50% advance with the order, balance before shipment', marks: '',
};
const SHIP_EMPTY = { container_no: '', seal_no: '', vessel: '', shipping_bill_no: '', shipping_bill_date: '', shipping_bill_port: '', bl_no: '', bl_date: '', shipped_on: '' };
type Form = typeof EMPTY;

export default function ExportPage() {
  const { id } = useParams<{ id: string }>();
  const [v, setV] = useState<ExportView | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [f, setF] = useState<Form>(EMPTY);
  const [prices, setPrices] = useState<Record<string, { unit_price: string; description: string }>>({});
  const [ship, setShip] = useState(SHIP_EMPTY);
  const [pack, setPack] = useState<Packing | null>(null);
  const [net, setNet] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([supabase.rpc('os_export_view', { p_order: id }), supabase.rpc('os_export_packing', { p_order: id })]);
    if (a.error) { setErr(rpcError(a.error)); return; }
    const x = a.data as ExportView; setV(x);
    const d = x.details;
    if (d) {
      setF({ buyer_name: d.buyer_name, buyer_address: d.buyer_address || '', buyer_country: d.buyer_country, buyer_tax_id: d.buyer_tax_id || '',
        buyer_ref: d.buyer_ref || '', consignee: d.consignee || '', notify_party: d.notify_party || '', currency: d.currency,
        fx_rate: d.fx_rate ? String(d.fx_rate) : '', incoterm: d.incoterm, mode: d.mode, port_of_loading: d.port_of_loading || '',
        port_of_discharge: d.port_of_discharge || '', final_destination: d.final_destination || '', lut: d.lut,
        freight: Number(d.freight) ? String(d.freight) : '', insurance: Number(d.insurance) ? String(d.insurance) : '',
        payment_terms: d.payment_terms || '', marks: d.marks || '' });
      setShip({ container_no: d.container_no || '', seal_no: d.seal_no || '', vessel: d.vessel || '', shipping_bill_no: d.shipping_bill_no || '',
        shipping_bill_date: d.shipping_bill_date || '', shipping_bill_port: d.shipping_bill_port || '', bl_no: d.bl_no || '',
        bl_date: d.bl_date || '', shipped_on: d.shipped_on || '' });
    } else {
      setF({ ...EMPTY, buyer_name: x.order.contact_name || '', port_of_loading: x.profile?.port_of_loading || '' });
    }
    setPrices(Object.fromEntries(x.lines.map((l) => [l.order_line_id, { unit_price: l.unit_price != null ? String(l.unit_price) : '', description: l.description || '' }])));
    const p = b.error ? null : (b.data as Packing); setPack(p);
    setNet(Object.fromEntries((p?.boxes || []).map((bx) => [bx.id, bx.net_kg != null ? String(bx.net_kg) : ''])));
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return null; }
    setMsg({ tone: 'ok', text: typeof data === 'string' ? `${ok} ${data}` : ok }); await load(); return data ?? true;
  };

  if (err) return <Card><p className="text-sm text-ms-muted">{err}</p></Card>;
  if (!v) return <p className="text-sm text-ms-muted">Loading…</p>;
  const d = v.details;
  const o = v.order;
  const cur = d?.currency || f.currency;
  const set = (k: keyof Form) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });
  const freightOk = PAYS_FREIGHT.includes(f.incoterm);
  const total = v.lines.reduce((s, l) => s + Number(l.qty) * Number(prices[l.order_line_id]?.unit_price || 0), 0)
    + (freightOk ? Number(f.freight || 0) + Number(f.insurance || 0) : 0);
  const pricesChanged = v.lines.some((l) => String(l.unit_price ?? '') !== prices[l.order_line_id]?.unit_price
    || (l.description || '') !== prices[l.order_line_id]?.description);
  const inv = v.invoice;
  const t = pack?.totals;

  return (
    <>
      <div className="mb-1 text-xs text-ms-muted"><Link href={`/orders/${o.id}`} className="hover:underline">{o.number}</Link></div>
      <PageHeader title={d ? `Export · ${d.buyer_name}` : 'Export order'}
        subtitle={d ? `${d.buyer_country} · ${d.currency} · ${d.incoterm} · ${d.lut ? 'Under LUT, no GST' : 'IGST paid'}`
          : 'Fill in the buyer abroad, currency and delivery terms. The order then gets a proforma invoice, an export invoice and a packing list.'}
        actions={d && <div className="flex flex-wrap gap-2">
          {d.proforma_number && <Link href={`/orders/${o.id}/export/proforma`}><Button size="sm" variant="ghost">Proforma</Button></Link>}
          {inv && <Link href={`/accounts/invoices/${inv.id}/print`}><Button size="sm" variant="ghost">{inv.status === 'issued' ? 'Export invoice' : 'Invoice preview'}</Button></Link>}
          {v.boxes > 0 && <Link href={`/orders/${o.id}/export/packing`}><Button size="sm" variant="ghost">Packing list</Button></Link>}
        </div>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {v.can.locked && <div className="mb-4"><Notice tone="ok">The export invoice is issued. Buyer, currency and prices are fixed; shipping details can still be added.</Notice></div>}

      <div className="grid gap-6 lg:grid-cols-[1fr_380px]">
        <div className="grid content-start gap-6">
          <Card title="Buyer and delivery">
            <div className="grid gap-3 sm:grid-cols-2">
              <Field label="Buyer (company name)"><Input disabled={!v.can.edit} value={f.buyer_name} onChange={set('buyer_name')} /></Field>
              <Field label="Country"><Input disabled={!v.can.edit} value={f.buyer_country} placeholder="e.g. United Arab Emirates" onChange={set('buyer_country')} /></Field>
              <Field label="Buyer address"><Input disabled={!v.can.edit} value={f.buyer_address} onChange={set('buyer_address')} /></Field>
              <Field label="Buyer tax number (optional)" hint="VAT, TRN or EIN, if they gave one."><Input disabled={!v.can.edit} value={f.buyer_tax_id} onChange={set('buyer_tax_id')} /></Field>
              <Field label="Buyer’s order number (optional)"><Input disabled={!v.can.edit} value={f.buyer_ref} onChange={set('buyer_ref')} /></Field>
              <Field label="Deliver to (if not the buyer)"><Input disabled={!v.can.edit} value={f.consignee} onChange={set('consignee')} /></Field>
              <Field label="Who to inform on arrival (optional)"><Input disabled={!v.can.edit} value={f.notify_party} onChange={set('notify_party')} /></Field>
              <Field label="Shipped by"><Select disabled={!v.can.edit} value={f.mode} onChange={set('mode')}>
                {Object.entries(SHIP_BY).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
              <Field label="Port of loading (India)"><Input disabled={!v.can.edit} value={f.port_of_loading} onChange={set('port_of_loading')} /></Field>
              <Field label="Port of arrival"><Input disabled={!v.can.edit} value={f.port_of_discharge} placeholder="e.g. Jebel Ali" onChange={set('port_of_discharge')} /></Field>
              <Field label="Final destination (optional)"><Input disabled={!v.can.edit} value={f.final_destination} onChange={set('final_destination')} /></Field>
              <Field label="Delivery terms" hint="Who pays for shipping and up to where.">
                <Select disabled={!v.can.edit} value={f.incoterm} onChange={(e) => setF({ ...f, incoterm: e.target.value, ...(PAYS_FREIGHT.includes(e.target.value) ? {} : { freight: '', insurance: '' }) })}>
                  {Object.entries(INCOTERM).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            </div>
          </Card>

          <Card title={`Prices in ${cur}`}>
            {v.lines.length === 0 ? <p className="text-sm text-ms-muted">No items on this order.</p> : !d ? (
              <p className="text-sm text-ms-muted">Save the buyer and currency first. Prices are then filled in from the order at the exchange rate, and you can change them.</p>
            ) : (
              <>
                <Table head={['Item', 'Qty', `Price per piece (${cur})`, `Amount (${cur})`, 'In the order (₹ before GST)']}>
                  {v.lines.map((l) => {
                    const p = prices[l.order_line_id] || { unit_price: '', description: '' };
                    return (
                      <tr key={l.order_line_id} className="border-t border-ms-line align-top">
                        <td className="py-2 pr-3">
                          <div className="font-medium">{l.name}</div>
                          <Input className="mt-1 min-w-[280px] text-xs" disabled={!v.can.edit} placeholder="Description on export papers (optional)" value={p.description}
                            onChange={(e) => setPrices({ ...prices, [l.order_line_id]: { ...p, description: e.target.value } })} />
                        </td>
                        <td className="py-2 pr-3">{Number(l.qty)}</td>
                        <td className="py-2 pr-3"><Input className="w-28" inputMode="decimal" disabled={!v.can.edit} value={p.unit_price}
                          onChange={(e) => setPrices({ ...prices, [l.order_line_id]: { ...p, unit_price: e.target.value } })} /></td>
                        <td className="py-2 pr-3 whitespace-nowrap">{fx(Number(l.qty) * Number(p.unit_price || 0), cur)}</td>
                        <td className="py-2 whitespace-nowrap text-ms-muted">{money(l.inr_before_gst)}</td>
                      </tr>
                    );
                  })}
                </Table>
                <div className="mt-3 flex flex-wrap items-center justify-between gap-3">
                  <div className="text-sm">
                    {freightOk && (Number(f.freight) > 0 || Number(f.insurance) > 0) && <span className="text-ms-muted">With freight and insurance · </span>}
                    Total <b>{fx(total, cur)}</b>
                    {Number(f.fx_rate) > 0 && <span className="text-ms-muted"> · about {money(total * Number(f.fx_rate))}</span>}
                  </div>
                  {v.can.edit && <Button size="sm" disabled={busy || !pricesChanged} onClick={() => run('os_export_prices', { p_order: o.id,
                    p: v.lines.map((l) => ({ order_line_id: l.order_line_id, unit_price: Number(prices[l.order_line_id]?.unit_price || 0), description: prices[l.order_line_id]?.description || '' })) }, 'Prices saved.')}>Save prices</Button>}
                </div>
              </>
            )}
          </Card>

          {d && (
            <Card title="Shipping" actions={v.can.ship && <Button size="sm" disabled={busy} onClick={() => run('os_export_shipping', { p_order: o.id, p: ship }, 'Shipping details saved.')}>Save</Button>}>
              <div className="grid gap-3 sm:grid-cols-3">
                <Field label="Container number"><Input disabled={!v.can.ship} value={ship.container_no} onChange={(e) => setShip({ ...ship, container_no: e.target.value.toUpperCase() })} /></Field>
                <Field label="Seal number"><Input disabled={!v.can.ship} value={ship.seal_no} onChange={(e) => setShip({ ...ship, seal_no: e.target.value })} /></Field>
                <Field label="Vessel or flight"><Input disabled={!v.can.ship} value={ship.vessel} onChange={(e) => setShip({ ...ship, vessel: e.target.value })} /></Field>
                <Field label="Shipping bill number" hint="From the customs agent."><Input disabled={!v.can.ship} value={ship.shipping_bill_no} onChange={(e) => setShip({ ...ship, shipping_bill_no: e.target.value })} /></Field>
                <Field label="Shipping bill date"><Input type="date" disabled={!v.can.ship} value={ship.shipping_bill_date} onChange={(e) => setShip({ ...ship, shipping_bill_date: e.target.value })} /></Field>
                <Field label="Customs port code"><Input disabled={!v.can.ship} value={ship.shipping_bill_port} placeholder="e.g. INNSA1" onChange={(e) => setShip({ ...ship, shipping_bill_port: e.target.value.toUpperCase() })} /></Field>
                <Field label="Bill of lading / airway bill"><Input disabled={!v.can.ship} value={ship.bl_no} onChange={(e) => setShip({ ...ship, bl_no: e.target.value })} /></Field>
                <Field label="Bill of lading date"><Input type="date" disabled={!v.can.ship} value={ship.bl_date} onChange={(e) => setShip({ ...ship, bl_date: e.target.value })} /></Field>
                <Field label="Sailed on"><Input type="date" disabled={!v.can.ship} value={ship.shipped_on} onChange={(e) => setShip({ ...ship, shipped_on: e.target.value })} /></Field>
              </div>
            </Card>
          )}

          {d && pack && pack.boxes.length > 0 && (
            <Card title="Boxes for the packing list" actions={v.can.ship && <Button size="sm" disabled={busy}
              onClick={() => run('os_export_box_weights', { p_order: o.id, p: pack.boxes.map((b) => ({ id: b.id, net_kg: net[b.id] === '' ? null : Number(net[b.id]) })) }, 'Weights saved.')}>Save weights</Button>}>
              <Table head={['Box', 'Contents', 'Size (cm)', 'Volume (m³)', 'Gross kg', 'Net kg']}>
                {pack.boxes.map((b) => (
                  <tr key={b.id} className="border-t border-ms-line">
                    <td className="py-2 pr-3">{b.seq} of {pack.boxes.length}</td>
                    <td className="py-2 pr-3">{b.label}</td>
                    <td className="py-2 pr-3 whitespace-nowrap">{b.l_cm && b.w_cm && b.h_cm ? `${Number(b.l_cm)} × ${Number(b.w_cm)} × ${Number(b.h_cm)}` : <span className="text-ms-bad">size missing</span>}</td>
                    <td className="py-2 pr-3">{Number(b.cbm).toFixed(3)}</td>
                    <td className="py-2 pr-3">{b.kg != null ? Number(b.kg) : '—'}</td>
                    <td className="py-2"><Input className="w-20" inputMode="decimal" disabled={!v.can.ship} value={net[b.id] ?? ''} placeholder="kg"
                      onChange={(e) => setNet({ ...net, [b.id]: e.target.value })} /></td>
                  </tr>
                ))}
              </Table>
              {t && <p className="mt-3 text-sm">{t.boxes} boxes · {Number(t.gross_kg)} kg gross · {Number(t.net_kg)} kg net · {Number(t.cbm).toFixed(3)} m³
                {t.net_missing > 0 && <span className="text-ms-warn"> · net weight missing on {t.net_missing}</span>}</p>}
              <p className="mt-1 text-xs text-ms-muted">Net weight is the furniture alone, without the box and packing. Customs checks it against the shipping bill.</p>
            </Card>
          )}
        </div>

        <div className="grid content-start gap-6">
          <Card title="Currency and tax">
            <div className="grid gap-3">
              <div className="grid grid-cols-2 gap-3">
                <Field label="Currency"><Select disabled={!v.can.edit} value={f.currency} onChange={set('currency')}>
                  {(v.currencies || ['USD']).map((c) => <option key={c} value={c}>{c}</option>)}</Select></Field>
                <Field label={`₹ for 1 ${f.currency}`} hint="Use the customs rate on the invoice day."><Input inputMode="decimal" disabled={!v.can.edit} value={f.fx_rate} onChange={set('fx_rate')} /></Field>
              </div>
              {freightOk && <div className="grid grid-cols-2 gap-3">
                <Field label={`Freight (${f.currency})`}><Input inputMode="decimal" disabled={!v.can.edit} value={f.freight} onChange={set('freight')} /></Field>
                <Field label={`Insurance (${f.currency})`}><Input inputMode="decimal" disabled={!v.can.edit} value={f.insurance} onChange={set('insurance')} /></Field>
              </div>}
              <div className="flex items-start gap-3">
                <Toggle checked={f.lut} disabled={!v.can.edit} label="Export under LUT" onChange={(x) => setF({ ...f, lut: x })} />
                <div className="text-sm">{f.lut ? <><b>Under LUT</b>: no GST on the invoice.</> : <><b>IGST paid</b>: 18% IGST charged, refunded to us later.</>}
                  <div className="text-xs text-ms-muted">Ask Accounts if unsure. Most exports go under LUT.</div></div>
              </div>
              <Field label="Payment terms"><Input disabled={!v.can.edit} value={f.payment_terms} onChange={set('payment_terms')} /></Field>
              <Field label="Marks on the boxes (optional)" hint="Printed on the packing list, e.g. the buyer’s name and port."><Input disabled={!v.can.edit} value={f.marks} onChange={set('marks')} /></Field>
              {v.can.edit && <div><Button disabled={busy || !f.buyer_name.trim() || !f.buyer_country.trim()}
                onClick={() => run('os_export_save', { p_order: o.id, p: { ...f, fx_rate: f.fx_rate ? Number(f.fx_rate) : null,
                  freight: freightOk ? Number(f.freight || 0) : 0, insurance: freightOk ? Number(f.insurance || 0) : 0 } },
                  d ? 'Saved.' : 'Saved. This is now an export order.')}>{d ? 'Save' : 'Make this an export order'}</Button></div>}
            </div>
          </Card>

          {d && (
            <Card title="Proforma invoice">
              {d.proforma_number ? (
                <div className="text-sm">
                  <div><b>{d.proforma_number}</b>{d.proforma_revision > 0 && ` · revision ${d.proforma_revision}`} · {shortDate(d.proforma_date)}</div>
                  {d.proforma_total != null && <div className="text-ms-muted">{fx(d.proforma_total, d.currency)}</div>}
                </div>
              ) : <p className="text-sm text-ms-muted">Send it to the buyer to collect the advance.</p>}
              {v.can.edit && <div className="mt-3 flex gap-2">
                <Button size="sm" disabled={busy || pricesChanged} onClick={() => run('os_export_proforma', { p_order: o.id }, d.proforma_number ? 'Proforma revised:' : 'Proforma issued:')}>
                  {d.proforma_number ? 'Revise proforma' : 'Issue proforma'}</Button>
                {d.proforma_number && <Link href={`/orders/${o.id}/export/proforma`}><Button size="sm" variant="ghost">Print / PDF</Button></Link>}
              </div>}
              {pricesChanged && <p className="mt-2 text-xs text-ms-warn">Save the prices first.</p>}
            </Card>
          )}

          {d && (
            <Card title="Export invoice">
              {inv ? (
                <div className="grid gap-1 text-sm">
                  <div className="flex items-center gap-2"><b>{inv.number || 'Draft'}</b>
                    <Badge tone={inv.status === 'issued' ? 'ok' : 'warn'}>{inv.status === 'issued' ? 'Issued' : 'Draft'}</Badge></div>
                  {inv.foreign_total != null && <div>{fx(inv.foreign_total, inv.currency || cur)} at ₹{Number(inv.fx_rate)} = {money(inv.total)}</div>}
                  <div className="text-ms-muted">{inv.lut ? 'Under LUT, no GST' : 'IGST paid'}{inv.invoice_date ? ` · ${shortDate(inv.invoice_date)}` : ''}</div>
                  <div className="mt-2"><Link href={`/accounts/invoices/${inv.id}`}><Button size="sm" variant="ghost">Open invoice</Button></Link></div>
                </div>
              ) : (
                <p className="text-sm text-ms-muted">Accounts raises it when the order is ready{['ready', 'dispatched', 'delivered'].includes(o.status) ? ' (it is ready now: Accounts → Invoices).' : '.'}</p>
              )}
              {v.can.money && o.balance != null && <p className="mt-3 text-sm">Still to receive: <b>{money(o.balance)}</b></p>}
            </Card>
          )}
        </div>
      </div>
    </>
  );
}
