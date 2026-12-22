'use client';

// One GST tax invoice: check who it is billed to and the place of supply, issue it (number given then),
// add the e-way bill and IRN, print, or cancel before the goods leave.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { GST_STATES, count, stateName, type Invoice, type InvoiceLine } from '@/lib/dispatch';

export default function InvoicePage() {
  const { id } = useParams<{ id: string }>();
  const [inv, setInv] = useState<Invoice | null>(null);
  const [lines, setLines] = useState<InvoiceLine[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [f, setF] = useState({ name: '', address: '', gstin: '', ship: '', pos: '27', note: '' });
  const [refs, setRefs] = useState({ eway: '', irn: '' });
  const [cancel, setCancel] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('invoice_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('invoice_line_list').select('*').eq('invoice_id', id).order('sort'),
    ]);
    const v = a.data as Invoice | null;
    setInv(v); setLines((b.data as InvoiceLine[]) || []); setLoaded(true);
    if (v) {
      setF({ name: v.bill_to_name, address: v.bill_to_address || '', gstin: v.bill_to_gstin || '', ship: v.ship_to_address || '', pos: v.pos_state_code, note: v.note || '' });
      setRefs({ eway: v.eway_bill || '', irn: v.irn || '' });
    }
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    setMsg({ tone: 'ok', text: ok }); await load(); return true;
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!inv) return <Card><p className="text-sm text-ms-muted">Invoice not found.</p></Card>;
  const draft = inv.status === 'draft';
  const edit = draft && inv.can_edit;
  const changed = draft && (f.name !== inv.bill_to_name || f.address !== (inv.bill_to_address || '') || f.gstin !== (inv.bill_to_gstin || '')
    || f.ship !== (inv.ship_to_address || '') || f.pos !== inv.pos_state_code || f.note !== (inv.note || ''));

  return (
    <>
      <div className="mb-1 text-xs text-ms-muted"><Link href="/accounts/invoices" className="hover:underline">Invoices</Link></div>
      <PageHeader title={inv.number || 'Draft invoice'}
        subtitle={`${inv.bill_to_name} · order ${inv.order_number}${inv.invoice_date ? ` · ${shortDate(inv.invoice_date)}` : ''}`}
        actions={<div className="flex items-center gap-2">
          <Badge tone={inv.status === 'issued' ? 'ok' : inv.status === 'draft' ? 'warn' : 'bad'}>{inv.status === 'issued' ? 'Issued' : inv.status === 'draft' ? 'Draft' : 'Cancelled'}</Badge>
          <Link href={`/accounts/invoices/${inv.id}/print`}><Button size="sm" variant="ghost">{draft ? 'Preview' : 'Print / PDF'}</Button></Link>
          {edit && <Button size="sm" disabled={busy || changed} onClick={() => { if (confirm('Issue this invoice? It gets the next number and cannot be changed afterwards.')) run('os_invoice_issue', { p_invoice: inv.id }, 'Invoice issued.'); }}>Issue invoice</Button>}
        </div>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {inv.status === 'cancelled' && <div className="mb-4"><Notice tone="bad">Cancelled {when(inv.cancelled_at)}: {inv.cancel_reason}</Notice></div>}

      <div className="grid gap-6 lg:grid-cols-[1fr_360px]">
        <div className="grid content-start gap-6">
          <Card title="Lines">
            <Table head={['Item', 'HSN', 'Qty', 'Rate', 'Taxable', 'GST', 'Total']}>
              {lines.map((l) => (
                <tr key={l.id} className="border-t border-ms-line">
                  <td className="py-2 pr-3">{l.description}</td>
                  <td className="py-2 pr-3 font-mono text-xs">{l.hsn}</td>
                  <td className="py-2 pr-3">{Number(l.qty)}</td>
                  <td className="py-2 pr-3">{money(l.rate)}</td>
                  <td className="py-2 pr-3">{money(l.taxable)}</td>
                  <td className="py-2 pr-3 whitespace-nowrap">{Number(l.gst_rate)}% · {money(Number(l.cgst) + Number(l.sgst) + Number(l.igst))}</td>
                  <td className="py-2 text-right">{money(l.total)}</td>
                </tr>
              ))}
            </Table>
            <div className="mt-4 ml-auto grid max-w-xs gap-1 text-sm">
              <Row k="Taxable value" v={money(inv.taxable)} />
              {inv.inter_state ? <Row k="IGST" v={money(inv.igst)} /> : <><Row k="CGST" v={money(inv.cgst)} /><Row k="SGST" v={money(inv.sgst)} /></>}
              {Number(inv.round_off) !== 0 && <Row k="Round off" v={`${Number(inv.round_off) > 0 ? '+' : '−'}₹${Math.abs(Number(inv.round_off)).toFixed(2)}`} />}
              <Row k="Invoice total" v={money(inv.total)} bold />
              <Row k="Advance received" v={`− ${money(inv.advance_adjusted)}`} />
              <Row k="Balance payable" v={money(inv.balance_payable)} bold />
            </div>
            {inv.storage_days > 0 && <p className="mt-2 text-xs text-ms-muted">Includes {count(inv.storage_days, 'day', 'days')} of storage after the free period.</p>}
          </Card>
          {inv.payments.length > 0 && (
            <Card title="Advance receipts adjusted">
              <Table head={['Receipt voucher', 'Date', 'Mode', 'Amount']}>
                {inv.payments.map((p, i) => (
                  <tr key={i} className="border-t border-ms-line"><td className="py-2 pr-3 font-mono text-xs">{p.voucher || '—'}</td>
                    <td className="py-2 pr-3">{shortDate(p.on)}</td><td className="py-2 pr-3 capitalize">{p.mode}</td><td className="py-2">{money(p.amount)}</td></tr>
                ))}
              </Table>
            </Card>
          )}
        </div>

        <div className="grid content-start gap-6">
          {inv.kind === 'export_invoice' ? (
            <Card title="Export invoice">
              <div className="grid gap-1 text-sm">
                <div><b>{inv.bill_to_name}</b></div>
                {inv.bill_to_address && <div className="text-ms-muted">{inv.bill_to_address}</div>}
                <div className="mt-2">{inv.currency} {Number(inv.foreign_total || 0).toLocaleString('en-US', { minimumFractionDigits: 2 })} at ₹{Number(inv.fx_rate)} per {inv.currency}</div>
                <div className="text-ms-muted">{inv.lut ? 'Under LUT: no GST charged' : 'IGST paid, to be refunded'}</div>
                <p className="mt-2 text-xs text-ms-muted">Buyer, currency, rate and prices come from the order’s export page.</p>
                <div className="mt-1"><Link href={`/orders/${inv.order_id}/export`}><Button size="sm" variant="ghost">Open export page</Button></Link></div>
              </div>
            </Card>
          ) : (
          <Card title="Billed to">
            <div className="grid gap-3">
              <Field label="Name"><Input disabled={!edit} value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></Field>
              <Field label="Billing address"><Input disabled={!edit} value={f.address} onChange={(e) => setF({ ...f, address: e.target.value })} /></Field>
              <Field label="Their GSTIN" hint="Only for business customers."><Input disabled={!edit} className="font-mono" maxLength={15} value={f.gstin}
                onChange={(e) => setF({ ...f, gstin: e.target.value.toUpperCase().replace(/\s/g, '') })} /></Field>
              <Field label="Delivery address"><Input disabled={!edit} value={f.ship} onChange={(e) => setF({ ...f, ship: e.target.value })} /></Field>
              <Field label="Place of supply" hint={f.pos === '27' ? 'Inside Maharashtra: CGST + SGST.' : 'Outside Maharashtra: IGST.'}>
                <Select disabled={!edit} value={f.pos} onChange={(e) => setF({ ...f, pos: e.target.value })}>
                  {Object.keys(GST_STATES).sort().map((k) => <option key={k} value={k}>{stateName(k)}</option>)}</Select></Field>
              <Field label="Note on the invoice (optional)"><Input disabled={!edit} value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></Field>
              {edit && <div><Button size="sm" disabled={busy || !changed}
                onClick={() => run('os_invoice_save', { p_invoice: inv.id, p_bill_to_name: f.name, p_bill_to_address: f.address, p_bill_to_gstin: f.gstin,
                  p_ship_to: f.ship, p_pos_state: f.pos, p_note: f.note }, 'Saved. Taxes worked out again.')}>Save changes</Button></div>}
            </div>
          </Card>
          )}
          {inv.status === 'issued' && inv.can_edit && (
            <Card title={inv.kind === 'export_invoice' ? 'E-way bill to the port and e-invoice' : 'E-way bill and e-invoice'}>
              <div className="grid gap-3">
                <Field label="E-way bill number"><Input value={refs.eway} onChange={(e) => setRefs({ ...refs, eway: e.target.value })} /></Field>
                <Field label="IRN (e-invoice)"><Input className="font-mono text-xs" value={refs.irn} onChange={(e) => setRefs({ ...refs, irn: e.target.value })} /></Field>
                <div><Button size="sm" disabled={busy} onClick={() => run('os_invoice_refs', { p_invoice: inv.id, p_eway: refs.eway, p_irn: refs.irn }, 'Saved.')}>Save</Button></div>
              </div>
            </Card>
          )}
          {inv.status !== 'cancelled' && inv.can_edit && (
            <Card title={draft ? 'Throw away this draft' : 'Cancel this invoice'}>
              <Field label="Reason"><Input value={cancel} placeholder={draft ? 'e.g. Wrong order' : 'e.g. Wrong buyer GSTIN, re-issuing'} onChange={(e) => setCancel(e.target.value)} /></Field>
              <div className="mt-2"><Button size="sm" variant="ghost" disabled={busy || !cancel.trim()}
                onClick={async () => { if (await run('os_invoice_cancel', { p_invoice: inv.id, p_reason: cancel }, draft ? 'Draft removed.' : 'Invoice cancelled.') && draft) window.location.href = '/accounts/invoices'; }}>
                {draft ? 'Remove draft' : 'Cancel invoice'}</Button></div>
              {!draft && <p className="mt-2 text-xs text-ms-muted">Only before the goods leave. After that, a credit note corrects it.</p>}
            </Card>
          )}
          {inv.issued_at && <p className="text-xs text-ms-muted">Issued {when(inv.issued_at)} by {inv.issued_by_name}</p>}
        </div>
      </div>
    </>
  );
}

function Row({ k, v, bold }: { k: string; v: string; bold?: boolean }) {
  return <div className={`flex justify-between gap-4 ${bold ? 'font-semibold' : ''}`}><span className={bold ? '' : 'text-ms-muted'}>{k}</span><span>{v}</span></div>;
}
