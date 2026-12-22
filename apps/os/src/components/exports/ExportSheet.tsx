// Printed export documents (A4; use the browser's "Save as PDF"): proforma invoice, export invoice and packing list.
// They share the exporter / buyer / shipping block; prices are in the buyer's currency.
import type { ReactNode } from 'react';
import type { CompanyProfile, InvoiceLine } from '@/lib/dispatch';
import { SHIP_BY, amountInWords, type ExportDetails, type ExportLine, type ExportProfile, type Packing } from '@/lib/exports';

const num = (n: number | null | undefined, d = 2) => Number(n || 0).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
const fmtDate = (d: string | null | undefined) => (d ? new Date(d).toLocaleDateString('en-GB', { day: '2-digit', month: 'short', year: 'numeric' }) : '—');

export const PRINT_CSS = `
  @page { size: A4; margin: 10mm; }
  @media print { .no-print { display: none !important; } body { background: white; } }
  .exp-print { color: #111; font-size: 10.5px; }
  .sheet { max-width: 190mm; margin: 0 auto; background: white; position: relative; }
  @media screen { .sheet { padding: 12mm 10mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); } }
  .exp-print table.grid-t { width: 100%; border-collapse: collapse; }
  .exp-print .grid-t th, .exp-print .grid-t td { border: 1px solid #bbb; padding: 4px 5px; vertical-align: top; }
  .exp-print .grid-t th { background: #f3f3f3; font-weight: 700; text-align: left; font-size: 9.5px; }
  .exp-print .cap { font-size: 9px; text-transform: uppercase; letter-spacing: .06em; color: #666; }
  .num { text-align: right; white-space: nowrap; }
`;

export interface DocHead {
  title: string; subtitle?: string; number: string | null; date: string | null; extra?: [string, ReactNode][]; draft?: boolean;
}

export function ExportFrame({ head, co, prof, d, orderNumber, toolbar, children }: {
  head: DocHead; co: CompanyProfile | null; prof: ExportProfile | null; d: ExportDetails; orderNumber: string | null;
  toolbar?: ReactNode; children: ReactNode;
}) {
  return (
    <div className="exp-print">
      <style>{PRINT_CSS}</style>
      {toolbar}
      <div className="sheet">
        {head.draft && <div className="pointer-events-none absolute inset-0 flex items-center justify-center text-[90px] font-extrabold tracking-widest text-neutral-200" style={{ transform: 'rotate(-25deg)' }}>DRAFT</div>}
        <div className="relative flex items-start justify-between gap-6 border-b-2 border-neutral-900 pb-3">
          <div className="flex gap-3">
            <img src="/icons/ms_icon.svg" alt="" className="h-12 w-12" />
            <div>
              <div className="text-[9px] uppercase tracking-wider text-neutral-500">Exporter</div>
              <div className="text-base font-extrabold">{co?.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</div>
              <div className="max-w-[95mm]">{co?.address}{co?.address ? ', India' : 'India'}</div>
              <div>IEC <b>{prof?.iec || '—'}</b> · GSTIN <b>{co?.gstin || '—'}</b>{co?.pan && <> · PAN {co.pan}</>}</div>
              {(co?.phone || co?.email) && <div>{[co?.phone, co?.email].filter(Boolean).join(' · ')}</div>}
            </div>
          </div>
          <div className="text-right">
            <div className="text-xl font-extrabold tracking-wide">{head.title}</div>
            {head.subtitle && <div className="text-[9px] uppercase tracking-wider text-neutral-500">{head.subtitle}</div>}
            <table className="ml-auto mt-2 text-left text-[10.5px]"><tbody>
              <tr><td className="pr-3 text-neutral-500">Number</td><td className="font-bold">{head.number || 'DRAFT'}</td></tr>
              <tr><td className="pr-3 text-neutral-500">Date</td><td>{fmtDate(head.date)}</td></tr>
              <tr><td className="pr-3 text-neutral-500">Our order</td><td>{orderNumber}</td></tr>
              {d.buyer_ref && <tr><td className="pr-3 text-neutral-500">Buyer’s order</td><td>{d.buyer_ref}</td></tr>}
              {head.extra?.map(([k, v]) => <tr key={k}><td className="pr-3 text-neutral-500">{k}</td><td>{v}</td></tr>)}
            </tbody></table>
          </div>
        </div>

        <div className="relative mt-3 grid grid-cols-3 gap-4">
          <div>
            <div className="cap">Buyer</div>
            <div className="font-bold">{d.buyer_name}</div>
            {d.buyer_address && <div>{d.buyer_address}</div>}
            <div>{d.buyer_country}</div>
            {d.buyer_tax_id && <div>Tax no. {d.buyer_tax_id}</div>}
          </div>
          <div>
            <div className="cap">Consignee</div>
            <div className={d.consignee ? 'font-bold' : ''}>{d.consignee || 'Same as buyer'}</div>
            {d.notify_party && <><div className="cap mt-2">Notify</div><div>{d.notify_party}</div></>}
          </div>
          <table className="text-[10.5px]"><tbody>
            <tr><td className="pr-2 text-neutral-500">Country of origin</td><td>India</td></tr>
            <tr><td className="pr-2 text-neutral-500">Destination</td><td>{d.buyer_country}</td></tr>
            <tr><td className="pr-2 text-neutral-500">Shipped by</td><td>{SHIP_BY[d.mode] || d.mode}</td></tr>
            <tr><td className="pr-2 text-neutral-500">Port of loading</td><td>{d.port_of_loading || '—'}</td></tr>
            <tr><td className="pr-2 text-neutral-500">Port of arrival</td><td>{d.port_of_discharge || '—'}</td></tr>
            {d.final_destination && <tr><td className="pr-2 text-neutral-500">Final destination</td><td>{d.final_destination}</td></tr>}
            <tr><td className="pr-2 text-neutral-500">Delivery terms</td><td>{d.incoterm} {d.port_of_discharge && ['CFR', 'CIF'].includes(d.incoterm) ? d.port_of_discharge : d.incoterm === 'FOB' ? d.port_of_loading || '' : ''}</td></tr>
          </tbody></table>
        </div>
        {children}
        <div className="relative mt-8 flex items-end justify-between gap-6 border-t border-neutral-300 pt-3 text-[9.5px] text-neutral-600">
          <div className="max-w-[110mm]">We declare that this document shows the actual price of the goods described and that all particulars are true and correct.</div>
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

function BankBlock({ co, prof, cur }: { co: CompanyProfile | null; prof: ExportProfile | null; cur: string }) {
  if (!co?.bank?.account) return null;
  return (
    <div className="mt-3">
      <div className="cap">Pay by bank transfer ({cur})</div>
      <div>{co.bank.name}{co.bank.branch && `, ${co.bank.branch}`}, India</div>
      <div>A/c no. <b>{co.bank.account}</b> · IFSC {co.bank.ifsc}{prof?.swift && <> · SWIFT <b>{prof.swift}</b></>}</div>
      <div>A/c name {co.legal_name}</div>
    </div>
  );
}

// Proforma: priced lines from the export prices.
export function ProformaBody({ d, lines, co, prof }: { d: ExportDetails; lines: ExportLine[]; co: CompanyProfile | null; prof: ExportProfile | null }) {
  const goods = lines.reduce((s, l) => s + Number(l.qty) * Number(l.unit_price || 0), 0);
  const total = goods + Number(d.freight) + Number(d.insurance);
  return (
    <>
      <table className="grid-t relative mt-3">
        <thead><tr><th style={{ width: '4%' }}>#</th><th>Description of goods</th><th>HS code</th><th className="num">Qty</th>
          <th className="num">Price ({d.currency})</th><th className="num">Amount ({d.currency})</th></tr></thead>
        <tbody>
          {lines.map((l, i) => (
            <tr key={l.order_line_id}><td>{i + 1}</td><td>{l.description || l.name}</td><td>{l.hsn}</td>
              <td className="num">{Number(l.qty)} pcs</td><td className="num">{num(l.unit_price)}</td><td className="num">{num(Number(l.qty) * Number(l.unit_price || 0))}</td></tr>
          ))}
          {Number(d.freight) > 0 && <tr><td /><td colSpan={4}>Freight to {d.port_of_discharge || d.buyer_country}</td><td className="num">{num(d.freight)}</td></tr>}
          {Number(d.insurance) > 0 && <tr><td /><td colSpan={4}>Insurance</td><td className="num">{num(d.insurance)}</td></tr>}
          <tr><td colSpan={5} className="num font-bold">Total {d.incoterm} ({d.currency})</td><td className="num font-bold">{num(total)}</td></tr>
        </tbody>
      </table>
      <div className="relative mt-3 grid grid-cols-[1fr_70mm] gap-6">
        <div>
          <div className="cap">Amount in words</div>
          <div className="font-semibold">{amountInWords(total, d.currency)}</div>
          {d.payment_terms && <><div className="cap mt-3">Payment terms</div><div>{d.payment_terms}</div></>}
          <BankBlock co={co} prof={prof} cur={d.currency} />
        </div>
        <div className="text-[9.5px] text-neutral-600">
          <div className="cap">Notes</div>
          <div>Made to order. Production starts when the advance is received; the shipping date is confirmed then.</div>
          <div className="mt-1">This proforma is not a tax invoice.</div>
        </div>
      </div>
    </>
  );
}

// Export (commercial) invoice: the issued invoice lines in ₹ with the price in the buyer's currency.
export function ExportInvoiceBody({ d, lines, cur, rate, foreignTotal, total, taxable, igst, lut, co, prof }: {
  d: ExportDetails; lines: InvoiceLine[]; cur: string; rate: number; foreignTotal: number; total: number; taxable: number; igst: number;
  lut: boolean; co: CompanyProfile | null; prof: ExportProfile | null;
}) {
  const fob = foreignTotal - Number(d.freight) - Number(d.insurance);
  return (
    <>
      <table className="grid-t relative mt-3">
        <thead><tr><th style={{ width: '4%' }}>#</th><th>Description of goods</th><th>HS code</th><th className="num">Qty</th>
          <th className="num">Price ({cur})</th><th className="num">Amount ({cur})</th><th className="num">Amount (₹)</th>
          {!lut && <th className="num">IGST (₹)</th>}</tr></thead>
        <tbody>
          {lines.map((l, i) => (
            <tr key={l.id}><td>{i + 1}</td><td>{l.description}</td><td>{l.hsn}</td><td className="num">{l.sort >= 100000 ? '' : `${Number(l.qty)} ${l.unit === 'Nos' ? 'pcs' : l.unit}`}</td>
              <td className="num">{num(Number(l.rate) / rate)}</td><td className="num">{num(Number(l.taxable) / rate)}</td><td className="num">{num(l.taxable)}</td>
              {!lut && <td className="num">{num(l.igst)}<div className="text-[8.5px] text-neutral-500">{Number(l.gst_rate)}%</div></td>}</tr>
          ))}
          <tr><td colSpan={5} className="num font-bold">Total {d.incoterm}</td><td className="num font-bold">{num(foreignTotal)}</td>
            <td className="num font-bold">{num(taxable)}</td>{!lut && <td className="num font-bold">{num(igst)}</td>}</tr>
        </tbody>
      </table>
      <div className="relative mt-3 grid grid-cols-[1fr_72mm] gap-6">
        <div>
          <div className="cap">Amount in words</div>
          <div className="font-semibold">{amountInWords(foreignTotal, cur)}</div>
          <div className="mt-2 font-semibold">{lut
            ? `Supply meant for export under Letter of Undertaking without payment of IGST${prof?.lut_arn ? ` (LUT ARN ${prof.lut_arn}${prof.lut_valid_till ? `, valid till ${prof.lut_valid_till}` : ''})` : ''}.`
            : 'Supply meant for export on payment of IGST.'}</div>
          {d.payment_terms && <><div className="cap mt-3">Payment terms</div><div>{d.payment_terms}</div></>}
          <BankBlock co={co} prof={prof} cur={cur} />
          {prof?.ad_code && <div className="mt-1">AD code {prof.ad_code}</div>}
        </div>
        <table className="text-[11px]"><tbody>
          <tr><td className="text-neutral-500">Exchange rate</td><td className="num">₹{Number(rate)} = 1 {cur}</td></tr>
          {(Number(d.freight) > 0 || Number(d.insurance) > 0) && <tr><td className="text-neutral-500">FOB value</td><td className="num">{cur} {num(fob)}</td></tr>}
          {Number(d.freight) > 0 && <tr><td className="text-neutral-500">Freight</td><td className="num">{cur} {num(d.freight)}</td></tr>}
          {Number(d.insurance) > 0 && <tr><td className="text-neutral-500">Insurance</td><td className="num">{cur} {num(d.insurance)}</td></tr>}
          <tr className="border-t border-neutral-900"><td className="pt-1 font-bold">Invoice total</td><td className="num pt-1 font-bold">{cur} {num(foreignTotal)}</td></tr>
          <tr><td className="text-neutral-500">Value in ₹</td><td className="num">{num(taxable)}</td></tr>
          {!lut && <tr><td className="text-neutral-500">IGST</td><td className="num">{num(igst)}</td></tr>}
          <tr><td className="text-neutral-500">Total in ₹ (rounded)</td><td className="num">{num(total)}</td></tr>
        </tbody></table>
      </div>
    </>
  );
}

export function PackingBody({ d, pack }: { d: ExportDetails; pack: Packing }) {
  const t = pack.totals;
  return (
    <>
      {d.marks && <div className="relative mt-3"><span className="cap">Marks and numbers </span>{d.marks}</div>}
      <table className="grid-t relative mt-3">
        <thead><tr><th>Box</th><th>Contents</th><th className="num">Size L × W × H (cm)</th><th className="num">Volume (m³)</th>
          <th className="num">Net kg</th><th className="num">Gross kg</th></tr></thead>
        <tbody>
          {pack.boxes.map((b) => (
            <tr key={b.id}><td className="whitespace-nowrap">{b.seq} of {t.boxes}<div className="font-mono text-[8.5px] text-neutral-500">{b.code}</div></td>
              <td>{b.label}</td>
              <td className="num">{b.l_cm && b.w_cm && b.h_cm ? `${Number(b.l_cm)} × ${Number(b.w_cm)} × ${Number(b.h_cm)}` : '—'}</td>
              <td className="num">{num(b.cbm, 3)}</td><td className="num">{b.net_kg != null ? num(b.net_kg, 1) : '—'}</td><td className="num">{b.kg != null ? num(b.kg, 1) : '—'}</td></tr>
          ))}
          <tr><td colSpan={3} className="num font-bold">Total {t.boxes} boxes</td><td className="num font-bold">{num(t.cbm, 3)}</td>
            <td className="num font-bold">{num(t.net_kg, 1)}</td><td className="num font-bold">{num(t.gross_kg, 1)}</td></tr>
        </tbody>
      </table>
      <div className="relative mt-3 grid grid-cols-2 gap-6">
        <div>
          {d.container_no && <div>Container <b>{d.container_no}</b>{d.seal_no && ` · seal ${d.seal_no}`}</div>}
          {d.vessel && <div>Vessel / flight {d.vessel}</div>}
          {d.shipping_bill_no && <div>Shipping bill {d.shipping_bill_no} · {fmtDate(d.shipping_bill_date)}</div>}
        </div>
        {t.net_missing > 0 && <div className="no-print text-right text-[10px] text-red-700">Net weight is missing on {t.net_missing} box(es): add it on the export page.</div>}
      </div>
    </>
  );
}
