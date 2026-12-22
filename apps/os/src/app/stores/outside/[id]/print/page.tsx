'use client';

// Printable delivery challan for job work (A4): goes with the driver, two copies. It carries our GSTIN, the vendor's,
// the HSN code, the quantities and an approximate value, as GST rules ask for goods sent out for job work.

import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { qty } from '@/lib/purchase';
import type { Challan, ChallanLine } from '@/lib/outside';

interface PrintSettings { company: { legal_name?: string; gstin?: string | null; address?: string | null; phone?: string | null; email?: string | null; city?: string | null } | null; terms: string[] | null }

const fmtDate = (d: string | null) => (d ? new Date(d + (d.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—');
const inr = (n: number | null | undefined) => (n == null ? '—' : Number(n).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }));

export default function PrintChallan() {
  const { id } = useParams<{ id: string }>();
  const [c, setC] = useState<Challan | null>(null);
  const [lines, setLines] = useState<ChallanLine[]>([]);
  const [ps, setPs] = useState<PrintSettings | null>(null);
  const [error, setError] = useState('');
  const [extra, setExtra] = useState<{ vendor_makes: boolean; mo_numbers: string | null } | null>(null);

  useEffect(() => {
    (async () => {
      const [h, l, s] = await Promise.all([
        supabase.from('job_work_challan_list').select('*').eq('id', id).maybeSingle(),
        supabase.from('job_work_challan_line_list').select('*').eq('challan_id', id).order('sort'),
        supabase.rpc('os_jobwork_print_settings'),
      ]);
      supabase.from('job_work_order_extra').select('vendor_makes, mo_numbers').eq('challan_id', id).maybeSingle()
        .then(({ data }) => setExtra(data as { vendor_makes: boolean; mo_numbers: string | null } | null));
      if (!h.data) { setError('This challan does not exist or you cannot see it.'); return; }
      setC(h.data as Challan);
      setLines((l.data as ChallanLine[]) || []);
      setPs((s.data as PrintSettings) || null);
    })();
  }, [id]);

  if (error) return <p className="text-sm">{error}</p>;
  if (!c) return <p className="text-sm text-ms-muted">Loading…</p>;
  const company = ps?.company || {};
  const final = !!c.number && c.status !== 'cancelled';
  const total = lines.reduce((t, l) => t + Number(l.value || 0), 0);
  const showValues = c.sees_rates || lines.some((l) => l.value != null);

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
        <p className="text-sm text-ms-muted">{final ? 'Print two copies: one goes with the driver to the vendor, one comes back signed.' : 'This challan has not gone yet: the copy is marked DRAFT and has no number.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
      <div className="sheet">
        <div className="flex items-start justify-between border-b-2 border-black pb-3">
          <div>
            <div className="text-2xl font-extrabold tracking-tight">{extra?.vendor_makes ? 'Job work order' : 'Delivery challan'}</div>
            <div className="text-sm font-semibold">{extra?.vendor_makes ? 'Made by the vendor for our order · nothing sent from our side' : 'Goods sent for job work · not a sale'}</div>
            {extra?.mo_numbers && <div className="text-sm font-semibold">For manufacturing order {extra.mo_numbers}</div>}
            {!final && <div className="text-sm font-bold text-red-600">DRAFT · not sent</div>}
          </div>
          <div className="text-right text-[10px] leading-snug text-neutral-600">
            <div className="font-semibold text-black">{company.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</div>
            {company.address && <div>{company.address}</div>}
            <div className="font-semibold text-black">GSTIN {company.gstin || '— (enter in Studio → Company details)'}</div>
            <div>{[company.phone, company.email].filter(Boolean).join(' · ')}</div>
          </div>
        </div>

        <div className="mt-4 grid grid-cols-3 gap-4 text-[11px]">
          <div>
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">Job worker</div>
            <div className="font-semibold">{c.vendor_name}</div>
            {c.vendor_address && <div>{c.vendor_address}</div>}
            <div>GSTIN {c.vendor_gstin || 'not registered'}</div>
          </div>
          <div>
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">Sent from</div>
            <div className="font-semibold">{c.plant_name || 'Factory'}</div>
            {c.plant_address && <div>{c.plant_address}</div>}
            {c.transport && <div className="mt-1">Vehicle: {c.transport}</div>}
          </div>
          <div className="text-right">
            <div><span className="text-neutral-500">Challan no. </span><b>{c.number || '—'}</b></div>
            <div><span className="text-neutral-500">Date </span>{fmtDate(c.challan_date)}</div>
            <div><span className="text-neutral-500">Work </span><b>{c.work_centre_name}</b></div>
            <div><span className="text-neutral-500">Return by </span><b>{fmtDate(c.due_back)}</b></div>
          </div>
        </div>

        <table className="mt-5 w-full border-collapse text-[11px]">
          <thead>
            <tr className="border-y border-black text-left">
              <th className="py-1.5 pr-2">#</th><th className="py-1.5 pr-2">Description</th><th className="py-1.5 pr-2">HSN</th>
              <th className="py-1.5 pr-2 text-right">Qty</th>{showValues && <th className="py-1.5 text-right">Approx. value (₹)</th>}
            </tr>
          </thead>
          <tbody>
            {lines.map((l, i) => (
              <tr key={l.id} className="border-b border-neutral-300 align-top">
                <td className="py-1.5 pr-2">{i + 1}</td>
                <td className="py-1.5 pr-2">
                  <div className="font-semibold">{l.kind === 'material' ? 'Material supplied: ' : ''}{l.description}</div>
                  <div className="text-[10px] text-neutral-600">{[l.order_number ? 'Order ' + l.order_number : null, l.note].filter(Boolean).join(' · ')}</div>
                </td>
                <td className="py-1.5 pr-2">{l.hsn || '—'}</td>
                <td className="py-1.5 pr-2 text-right">{l.kind === 'pieces' ? `${Number(l.qty)} pcs` : qty(l.qty, l.unit)}</td>
                {showValues && <td className="py-1.5 text-right">{inr(l.value)}</td>}
              </tr>
            ))}
          </tbody>
        </table>
        {showValues && (
          <div className="mt-3 ml-auto w-64 text-[11px]">
            <div className="flex justify-between border-t border-black pt-1 font-bold"><span>Approximate value</span><span>₹{inr(c.total_value ?? total)}</span></div>
          </div>
        )}
        {c.notes && <p className="mt-4"><b>Note:</b> {c.notes}</p>}
        {(ps?.terms || []).length > 0 && (
          <div className="mt-5">
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">Terms</div>
            <ol className="ml-4 list-decimal space-y-0.5 text-[10px] text-neutral-700">{(ps?.terms || []).map((t) => <li key={t}>{t}</li>)}</ol>
          </div>
        )}
        <div className="mt-12 grid grid-cols-2 gap-8 text-[10px] text-neutral-600">
          <div className="border-t border-neutral-400 pt-1">For {company.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'} · authorised signature</div>
          <div className="border-t border-neutral-400 pt-1">Received by the job worker · name, signature and date</div>
        </div>
      </div>
    </div>
  );
}
