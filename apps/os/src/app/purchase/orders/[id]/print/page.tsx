'use client';

// Printable purchase order (A4). Save it as a PDF from the print window and send it to the vendor.
// Shades print with the vendor's own code so the vendor knows exactly what to send.

import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { qty, type PoLine, type PoRow } from '@/lib/purchase';

interface PrintSettings { company: { legal_name?: string; gstin?: string | null; address?: string | null; phone?: string | null; email?: string | null } | null; terms: string[] | null }

const fmtDate = (d: string | null) => (d ? new Date(d + (d.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—');
const inr = (n: number | null | undefined) => (n == null ? '—' : Number(n).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }));

export default function PrintPurchaseOrder() {
  const { id } = useParams<{ id: string }>();
  const [po, setPo] = useState<PoRow | null>(null);
  const [lines, setLines] = useState<PoLine[]>([]);
  const [ps, setPs] = useState<PrintSettings | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    (async () => {
      const [p, l, s] = await Promise.all([
        supabase.from('purchase_order_list').select('*').eq('id', id).maybeSingle(),
        supabase.from('purchase_order_line_list').select('*').eq('po_id', id).order('sort'),
        supabase.rpc('os_po_print_settings'),
      ]);
      if (!p.data) { setError('This purchase order does not exist or you cannot see it.'); return; }
      setPo(p.data as PoRow);
      setLines((l.data as PoLine[]) || []);
      setPs((s.data as PrintSettings) || null);
    })();
  }, [id]);

  if (error) return <p className="text-sm">{error}</p>;
  if (!po) return <p className="text-sm text-ms-muted">Loading…</p>;
  const company = ps?.company || {};
  const final = ['approved', 'sent', 'partial', 'received'].includes(po.status);

  return (
    <div className="po-print">
      <style>{`
        @page { size: A4; margin: 12mm; }
        @media print { .no-print { display: none !important; } body { background: white; } }
        .po-print { color: #111; background: white; font-size: 11px; }
        .sheet { max-width: 186mm; margin: 0 auto; background: white; }
        @media screen { .sheet { padding: 14mm 12mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); } }
      `}</style>
      <div className="no-print mb-4 flex items-center justify-between gap-3">
        <p className="text-sm text-ms-muted">{final ? 'Use “Save as PDF” in the print window, then send the PDF to the vendor.' : 'This purchase order is not approved yet: the copy is marked DRAFT.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
      <div className="sheet">
        <div className="flex items-start justify-between border-b-2 border-black pb-3">
          <div>
            <div className="text-2xl font-extrabold tracking-tight">Purchase order</div>
            {!final && <div className="text-sm font-bold text-red-600">DRAFT · not approved</div>}
          </div>
          <div className="text-right text-[10px] leading-snug text-neutral-600">
            <div className="font-semibold text-black">{company.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</div>
            {company.address && <div>{company.address}</div>}
            {company.gstin && <div>GSTIN {company.gstin}</div>}
            <div>{[company.phone, company.email].filter(Boolean).join(' · ')}</div>
          </div>
        </div>

        <div className="mt-4 grid grid-cols-3 gap-4 text-[11px]">
          <div>
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">Vendor</div>
            <div className="font-semibold">{po.vendor_name}</div>
            {po.vendor_address && <div>{po.vendor_address}</div>}
            {po.vendor_gstin && <div>GSTIN {po.vendor_gstin}</div>}
          </div>
          <div>
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">Deliver to</div>
            <div className="font-semibold">{po.plant_name || 'Factory'}</div>
            {po.plant_address && <div>{po.plant_address}</div>}
          </div>
          <div className="text-right">
            <div><span className="text-neutral-500">PO number </span><b>{po.number || '—'}</b></div>
            <div><span className="text-neutral-500">Date </span>{fmtDate(po.approved_at ? po.approved_at.slice(0, 10) : po.order_date)}</div>
            <div><span className="text-neutral-500">Deliver by </span><b>{fmtDate(po.due_date)}</b></div>
          </div>
        </div>

        <table className="mt-5 w-full border-collapse text-[11px]">
          <thead>
            <tr className="border-y border-black text-left">
              <th className="py-1.5 pr-2">#</th><th className="py-1.5 pr-2">Item</th><th className="py-1.5 pr-2">Your code</th>
              <th className="py-1.5 pr-2 text-right">Qty</th><th className="py-1.5 pr-2 text-right">Rate (₹)</th>
              <th className="py-1.5 pr-2 text-right">GST</th><th className="py-1.5 pr-2 text-right">Amount (₹)</th><th className="py-1.5 text-right">Due</th>
            </tr>
          </thead>
          <tbody>
            {lines.map((l, i) => (
              <tr key={l.id} className="border-b border-neutral-300 align-top">
                <td className="py-1.5 pr-2">{i + 1}</td>
                <td className="py-1.5 pr-2">{l.description}</td>
                <td className="py-1.5 pr-2 font-semibold">{l.vendor_code || '—'}</td>
                <td className="py-1.5 pr-2 text-right">{qty(l.qty, l.unit)}</td>
                <td className="py-1.5 pr-2 text-right">{inr(l.rate)}</td>
                <td className="py-1.5 pr-2 text-right">{Number(l.gst_pct)}%</td>
                <td className="py-1.5 pr-2 text-right">{inr(l.amount)}</td>
                <td className="py-1.5 text-right">{fmtDate(l.due_date)}</td>
              </tr>
            ))}
          </tbody>
        </table>
        <div className="mt-3 ml-auto w-64 space-y-0.5 text-[11px]">
          <div className="flex justify-between"><span>Total before GST</span><span>₹{inr(po.subtotal)}</span></div>
          <div className="flex justify-between"><span>GST</span><span>₹{inr(po.gst_amount)}</span></div>
          <div className="flex justify-between border-t border-black pt-1 text-[13px] font-bold"><span>Total</span><span>₹{inr(po.total)}</span></div>
        </div>
        {po.notes && <p className="mt-4"><b>Note:</b> {po.notes}</p>}
        {(ps?.terms || []).length > 0 && (
          <div className="mt-5">
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">Terms</div>
            <ol className="ml-4 list-decimal space-y-0.5 text-[10px] text-neutral-700">{(ps?.terms || []).map((t) => <li key={t}>{t}</li>)}</ol>
          </div>
        )}
        <div className="mt-10 flex justify-between text-[10px] text-neutral-600">
          <span>Prepared by {po.created_by_name || '—'}</span>
          <span>{po.approved_by_name ? `Approved by ${po.approved_by_name}` : 'Not approved yet'}</span>
        </div>
      </div>
    </div>
  );
}
