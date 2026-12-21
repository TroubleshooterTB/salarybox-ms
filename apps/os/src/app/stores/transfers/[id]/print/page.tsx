'use client';

// Printable delivery challan for a stock transfer (A4): goes with the vehicle, two copies. Our own stock moving between
// our places, or to a partner's showroom on display: not a sale. It carries GSTINs, HSN codes, quantities and value.

import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { qty, shadeText, type Transfer, type TransferLine } from '@/lib/purchase';

interface PrintSettings { company: { legal_name?: string; gstin?: string | null; address?: string | null; phone?: string | null; email?: string | null } | null; terms: string[] | null }

const fmtDate = (d: string | null) => (d ? new Date(d + (d.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—');
const inr = (n: number | null | undefined) => (n == null ? '—' : Number(n).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 }));

export default function PrintTransfer() {
  const { id } = useParams<{ id: string }>();
  const [t, setT] = useState<Transfer | null>(null);
  const [lines, setLines] = useState<TransferLine[]>([]);
  const [ps, setPs] = useState<PrintSettings | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    (async () => {
      const [h, l, s] = await Promise.all([
        supabase.from('stock_transfer_list').select('*').eq('id', id).maybeSingle(),
        supabase.from('stock_transfer_line_list').select('*').eq('transfer_id', id).order('sort'),
        supabase.rpc('os_stock_print_settings'),
      ]);
      if (!h.data) { setError('This transfer does not exist or you cannot see it.'); return; }
      setT(h.data as Transfer);
      setLines((l.data as TransferLine[]) || []);
      setPs((s.data as PrintSettings) || null);
    })();
  }, [id]);

  if (error) return <p className="text-sm">{error}</p>;
  if (!t) return <p className="text-sm text-ms-muted">Loading…</p>;
  const company = ps?.company || {};
  const final = !!t.number && t.status !== 'cancelled';
  const showValues = lines.some((l) => l.value != null);
  const total = lines.reduce((n, l) => n + Number(l.value || 0), 0);
  const toPartner = t.to_kind === 'partner';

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
        <p className="text-sm text-ms-muted">{final ? 'Print two copies: one goes with the vehicle, one comes back signed by the receiving place.' : 'This transfer has not gone yet: the copy is marked DRAFT and has no number.'}</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
      <div className="sheet">
        <div className="flex items-start justify-between border-b-2 border-black pb-3">
          <div>
            <div className="text-2xl font-extrabold tracking-tight">Delivery challan</div>
            <div className="text-sm font-semibold">{toPartner ? 'Stock sent on display · not a sale' : 'Stock transfer between our places · not a sale'}</div>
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
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">From</div>
            <div className="font-semibold">{t.from_name}</div>
            {t.from_address && <div>{t.from_address}</div>}
          </div>
          <div>
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">To</div>
            <div className="font-semibold">{t.to_contact_name ? `${t.to_contact_name} · ` : ''}{t.to_name}</div>
            {t.to_address && <div>{t.to_address}</div>}
            {toPartner && <div>GSTIN {t.to_gstin || 'not registered'}</div>}
          </div>
          <div className="text-right">
            <div><span className="text-neutral-500">Challan no. </span><b>{t.number || '—'}</b></div>
            <div><span className="text-neutral-500">Date </span>{fmtDate(t.transfer_date)}</div>
            {t.vehicle_no && <div><span className="text-neutral-500">Vehicle </span><b>{t.vehicle_no}</b></div>}
            {t.transporter && <div className="text-neutral-600">{t.transporter}</div>}
          </div>
        </div>

        <table className="mt-5 w-full border-collapse text-[11px]">
          <thead>
            <tr className="border-y border-black text-left">
              <th className="py-1.5 pr-2">#</th><th className="py-1.5 pr-2">Description</th><th className="py-1.5 pr-2">HSN</th>
              <th className="py-1.5 pr-2 text-right">Qty</th>{showValues && <th className="py-1.5 text-right">Value (₹)</th>}
            </tr>
          </thead>
          <tbody>
            {lines.map((l, i) => (
              <tr key={l.id} className="border-b border-neutral-300 align-top">
                <td className="py-1.5 pr-2">{i + 1}</td>
                <td className="py-1.5 pr-2">
                  <div className="font-semibold">{l.item_name}</div>
                  <div className="text-[10px] text-neutral-600">{[l.item_code, shadeText(l.shade_code, l.shade_name), l.lot_no ? 'batch ' + l.lot_no : null].filter(Boolean).join(' · ')}</div>
                </td>
                <td className="py-1.5 pr-2">{l.hsn || '—'}</td>
                <td className="py-1.5 pr-2 text-right">{qty(l.qty, l.unit)}</td>
                {showValues && <td className="py-1.5 text-right">{inr(l.value)}</td>}
              </tr>
            ))}
          </tbody>
        </table>
        {showValues && (
          <div className="mt-3 ml-auto w-64 text-[11px]">
            <div className="flex justify-between border-t border-black pt-1 font-bold"><span>Total value</span><span>₹{inr(total)}</span></div>
            <div className="text-[10px] text-neutral-600">At average buying price, for transport only.</div>
          </div>
        )}
        {t.note && <p className="mt-4"><b>Note:</b> {t.note}</p>}
        {(ps?.terms || []).length > 0 && (
          <div className="mt-5">
            <div className="text-[10px] uppercase tracking-wider text-neutral-500">Terms</div>
            <ol className="ml-4 list-decimal space-y-0.5 text-[10px] text-neutral-700">{(ps?.terms || []).map((x) => <li key={x}>{x}</li>)}</ol>
          </div>
        )}
        <div className="mt-12 grid grid-cols-2 gap-8 text-[10px] text-neutral-600">
          <div className="border-t border-neutral-400 pt-1">For {company.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'} · sent by</div>
          <div className="border-t border-neutral-400 pt-1">Received at {t.to_name} · name, signature and date</div>
        </div>
      </div>
    </div>
  );
}
