'use client';

// Printed GST tax invoice (A4; use the browser's "Save as PDF"). Company details come from Studio → Sales settings.
// Bank details and a UPI QR for the balance are printed when the balance is not yet paid.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { Qr } from '@/components/os/Qr';
import { loadCompany, rupeesInWords, stateName, upiHref, type CompanyProfile, type Invoice, type InvoiceLine } from '@/lib/dispatch';

const inr = (n: number) => Number(n).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const fmtDate = (d: string | null) => (d ? new Date(d).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—');

export default function InvoicePrint() {
  const { id } = useParams<{ id: string }>();
  const [inv, setInv] = useState<Invoice | null>(null);
  const [lines, setLines] = useState<InvoiceLine[]>([]);
  const [co, setCo] = useState<CompanyProfile | null>(null);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    Promise.all([
      supabase.from('invoice_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('invoice_line_list').select('*').eq('invoice_id', id).order('sort'),
      loadCompany(),
    ]).then(([a, b, c]) => { setInv(a.data as Invoice | null); setLines((b.data as InvoiceLine[]) || []); setCo(c); setLoaded(true); });
  }, [id]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!inv) return <p className="text-sm text-ms-muted">Invoice not found.</p>;
  const draft = inv.status === 'draft';
  const tax = (l: InvoiceLine) => Number(l.cgst) + Number(l.sgst) + Number(l.igst);

  return (
    <div className="inv-print">
      <style>{`
        @page { size: A4; margin: 10mm; }
        @media print { .no-print { display: none !important; } body { background: white; } }
        .inv-print { color: #111; font-size: 10.5px; }
        .sheet { max-width: 190mm; margin: 0 auto; background: white; position: relative; }
        @media screen { .sheet { padding: 12mm 10mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); } }
        .inv-print table.grid-t { width: 100%; border-collapse: collapse; }
        .inv-print .grid-t th, .inv-print .grid-t td { border: 1px solid #bbb; padding: 4px 5px; vertical-align: top; }
        .inv-print .grid-t th { background: #f3f3f3; font-weight: 700; text-align: left; font-size: 9.5px; }
        .num { text-align: right; white-space: nowrap; }
      `}</style>
      <div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">{draft ? 'Draft preview: issue the invoice to give it a number.' : 'Use “Save as PDF” in the print window.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>

      <div className="sheet">
        {draft && <div className="pointer-events-none absolute inset-0 flex items-center justify-center text-[90px] font-extrabold tracking-widest text-neutral-200" style={{ transform: 'rotate(-25deg)' }}>DRAFT</div>}
        <div className="relative flex items-start justify-between gap-6 border-b-2 border-neutral-900 pb-3">
          <div className="flex gap-3">
            <img src="/icons/ms_icon.svg" alt="" className="h-12 w-12" />
            <div>
              <div className="text-base font-extrabold">{co?.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</div>
              <div className="max-w-[95mm]">{co?.address}</div>
              <div>GSTIN <b>{co?.gstin || '—'}</b>{co?.pan && <> · PAN {co.pan}</>} · State {stateName('27')}</div>
              {(co?.phone || co?.email) && <div>{[co?.phone, co?.email].filter(Boolean).join(' · ')}</div>}
            </div>
          </div>
          <div className="text-right">
            <div className="text-xl font-extrabold tracking-wide">TAX INVOICE</div>
            <div className="text-[9px] uppercase tracking-wider text-neutral-500">Original for recipient</div>
          </div>
        </div>

        <div className="relative mt-3 grid grid-cols-3 gap-4">
          <div>
            <div className="text-[9px] uppercase tracking-wider text-neutral-500">Billed to</div>
            <div className="font-bold">{inv.bill_to_name}</div>
            {inv.bill_to_address && <div>{inv.bill_to_address}</div>}
            {inv.bill_to_gstin && <div>GSTIN <b>{inv.bill_to_gstin}</b></div>}
          </div>
          <div>
            <div className="text-[9px] uppercase tracking-wider text-neutral-500">Delivered to</div>
            <div>{inv.ship_to_address || inv.bill_to_address || '—'}</div>
          </div>
          <table className="text-[10.5px]"><tbody>
            <tr><td className="pr-3 text-neutral-500">Invoice no.</td><td className="font-bold">{inv.number || 'DRAFT'}</td></tr>
            <tr><td className="pr-3 text-neutral-500">Date</td><td>{fmtDate(inv.invoice_date)}</td></tr>
            <tr><td className="pr-3 text-neutral-500">Order</td><td>{inv.order_number}</td></tr>
            <tr><td className="pr-3 text-neutral-500">Place of supply</td><td>{stateName(inv.pos_state_code)}</td></tr>
            {inv.eway_bill && <tr><td className="pr-3 text-neutral-500">E-way bill</td><td>{inv.eway_bill}</td></tr>}
          </tbody></table>
        </div>
        {inv.irn && <div className="relative mt-2 font-mono text-[8.5px] text-neutral-600">IRN {inv.irn}</div>}

        <table className="grid-t relative mt-3">
          <thead><tr>
            <th style={{ width: '4%' }}>#</th><th>Description</th><th>HSN/SAC</th><th className="num">Qty</th><th className="num">Rate</th>
            <th className="num">Taxable</th>
            {inv.inter_state ? <th className="num">IGST</th> : <><th className="num">CGST</th><th className="num">SGST</th></>}
            <th className="num">Total</th>
          </tr></thead>
          <tbody>
            {lines.map((l, i) => (
              <tr key={l.id}>
                <td>{i + 1}</td>
                <td>{l.description}</td>
                <td>{l.hsn}</td>
                <td className="num">{Number(l.qty)} {l.unit}</td>
                <td className="num">{inr(l.rate)}</td>
                <td className="num">{inr(l.taxable)}</td>
                {inv.inter_state ? <td className="num">{inr(l.igst)}<div className="text-[8.5px] text-neutral-500">{Number(l.gst_rate)}%</div></td>
                  : <><td className="num">{inr(l.cgst)}<div className="text-[8.5px] text-neutral-500">{Number(l.gst_rate) / 2}%</div></td>
                    <td className="num">{inr(l.sgst)}<div className="text-[8.5px] text-neutral-500">{Number(l.gst_rate) / 2}%</div></td></>}
                <td className="num">{inr(Number(l.taxable) + tax(l))}</td>
              </tr>
            ))}
            <tr>
              <td colSpan={5} className="num font-bold">Total</td>
              <td className="num font-bold">{inr(inv.taxable)}</td>
              {inv.inter_state ? <td className="num font-bold">{inr(inv.igst)}</td> : <><td className="num font-bold">{inr(inv.cgst)}</td><td className="num font-bold">{inr(inv.sgst)}</td></>}
              <td className="num font-bold">{inr(Number(inv.total) - Number(inv.round_off))}</td>
            </tr>
          </tbody>
        </table>

        <div className="relative mt-3 grid grid-cols-[1fr_70mm] gap-6">
          <div>
            <div className="text-[9px] uppercase tracking-wider text-neutral-500">Amount in words</div>
            <div className="font-semibold">{rupeesInWords(inv.total)}</div>
            {inv.payments.length > 0 && (
              <div className="mt-3">
                <div className="text-[9px] uppercase tracking-wider text-neutral-500">Advance received</div>
                {inv.payments.map((p, i) => <div key={i}>{p.voucher || 'Receipt'} · {fmtDate(p.on)} · ₹{inr(p.amount)}</div>)}
              </div>
            )}
            {inv.note && <div className="mt-3">{inv.note}</div>}
            {Number(inv.balance_payable) > 0 && co?.bank?.account && (
              <div className="mt-3 flex gap-4">
                <div>
                  <div className="text-[9px] uppercase tracking-wider text-neutral-500">Pay by bank transfer</div>
                  <div>{co.bank.name}{co.bank.branch && `, ${co.bank.branch}`}</div>
                  <div>A/c no. <b>{co.bank.account}</b></div>
                  <div>IFSC <b>{co.bank.ifsc}</b></div>
                  <div>A/c name {co.legal_name}</div>
                </div>
                {co.upi && (
                  <div className="text-center">
                    <Qr value={upiHref(co.upi, co.legal_name, Number(inv.balance_payable), inv.number || inv.order_number || 'Invoice')} size={80} />
                    <div className="text-[8.5px] text-neutral-500">Scan to pay ₹{inr(inv.balance_payable)} by UPI</div>
                  </div>
                )}
              </div>
            )}
          </div>
          <table className="text-[11px]"><tbody>
            <tr><td className="text-neutral-500">Taxable value</td><td className="num">{inr(inv.taxable)}</td></tr>
            {inv.inter_state ? <tr><td className="text-neutral-500">IGST</td><td className="num">{inr(inv.igst)}</td></tr>
              : <><tr><td className="text-neutral-500">CGST</td><td className="num">{inr(inv.cgst)}</td></tr><tr><td className="text-neutral-500">SGST</td><td className="num">{inr(inv.sgst)}</td></tr></>}
            {Number(inv.round_off) !== 0 && <tr><td className="text-neutral-500">Round off</td><td className="num">{Number(inv.round_off) > 0 ? '+' : '−'}{inr(Math.abs(Number(inv.round_off)))}</td></tr>}
            <tr className="border-t border-neutral-900"><td className="pt-1 font-bold">Invoice total</td><td className="num pt-1 font-bold">₹{inr(inv.total)}</td></tr>
            <tr><td className="text-neutral-500">Less advance</td><td className="num">{inr(inv.advance_adjusted)}</td></tr>
            <tr><td className="font-bold">Balance payable</td><td className="num font-bold">₹{inr(inv.balance_payable)}</td></tr>
          </tbody></table>
        </div>

        <div className="relative mt-8 flex items-end justify-between gap-6 border-t border-neutral-300 pt-3 text-[9.5px] text-neutral-600">
          <div className="max-w-[110mm]">
            Goods once delivered are covered by the warranty in the order terms. Disputes are subject to Pune jurisdiction.
            {!inv.inter_state ? ' Intra-state supply: CGST and SGST charged.' : ' Inter-state supply: IGST charged.'} Tax is not payable on reverse charge.
          </div>
          <div className="text-center text-[10.5px] text-neutral-900">
            <div className="h-12" />
            <div className="border-t border-neutral-400 pt-1">For {co?.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</div>
            <div className="text-[9px] text-neutral-500">Authorised signatory</div>
          </div>
        </div>
      </div>
    </div>
  );
}
