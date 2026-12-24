'use client';

// Printed catalogue / price list (A4, "Save as PDF" in the print window), made from the live catalogue so it is
// always current. Two layouts: a catalogue with large photos, or a compact price list. Prices are MRP; a partner
// owner's own list also shows their net price. Scheduled MRP changes print with their date, so the list gives notice.
import { useMemo } from 'react';
import { useSignedUrls } from '@/lib/files';
import { dimsText } from '@/lib/partners';
import type { CompanyProfile } from '@/lib/dispatch';

export interface SheetItem {
  id: string; name: string; code: string | null; brand: string | null; category: string | null; collection: string | null;
  dims: Record<string, unknown> | null; image_path: string | null; spec?: string | null;
  mrp: number; net?: number | null; next_mrp?: number | null; next_from?: string | null; next_net?: number | null;
}

const inr = (n: number | null | undefined) => n == null ? '' : `₹${Math.round(Number(n)).toLocaleString('en-IN')}`;
const day = (s: string) => new Date(s).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });

export default function CatalogueSheet({ title, subtitle, co, items, layout, prices, net, note }: {
  title: string; subtitle?: string; co: CompanyProfile | null; items: SheetItem[]; layout: 'catalogue' | 'list';
  prices: boolean; net: boolean; note?: string;
}) {
  const urls = useSignedUrls('os-catalogue', useMemo(() => items.map((i) => i.image_path), [items]));
  const groups = useMemo(() => {
    const m = new Map<string, SheetItem[]>();
    for (const i of items) {
      const k = [i.brand, i.category || 'Other'].filter(Boolean).join(' · ');
      m.set(k, [...(m.get(k) || []), i]);
    }
    return [...m.entries()];
  }, [items]);
  const changes = prices && items.some((i) => i.next_mrp);
  const today = day(new Date().toISOString());
  return (
    <div className="cat-print">
      <style>{`
        @page { size: A4; margin: 12mm; }
        @media print { .no-print { display: none !important; } body { background: white; } .cat-print .group { break-inside: auto; } }
        .cat-print { color: #111; font-size: 10.5px; background: white; }
        .cat-print .sheet { max-width: 186mm; margin: 0 auto; }
        .cat-print .card { break-inside: avoid; }
        .cat-print table { width: 100%; border-collapse: collapse; }
        .cat-print th, .cat-print td { border-bottom: 1px solid #ddd; padding: 4px 5px; text-align: left; vertical-align: middle; }
        .cat-print th { font-size: 9px; text-transform: uppercase; letter-spacing: .05em; color: #555; }
        .cat-print tr { break-inside: avoid; }
      `}</style>
      <div className="sheet">
        <header className="mb-4 flex items-end justify-between border-b-2 border-neutral-900 pb-3">
          <div>
            <div className="text-[22px] font-extrabold leading-tight">{title}</div>
            {subtitle && <div className="text-[12px] text-neutral-600">{subtitle}</div>}
          </div>
          <div className="text-right text-[10px] text-neutral-600">
            <div className="font-bold text-neutral-900">{co?.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}</div>
            {co?.phone && <div>{co.phone}</div>}{co?.email && <div>{co.email}</div>}
            <div>Prices as on {today}</div>
          </div>
        </header>
        {prices && (
          <p className="mb-3 text-[10px] text-neutral-600">
            MRP includes GST. {net ? 'Your price is MRP less your discount. ' : ''}
            {changes ? 'Where a new price is shown, it applies from the date given.' : ''}{note ? ` ${note}` : ''}
          </p>
        )}
        {groups.map(([g, rows]) => (
          <section key={g} className="group mb-5">
            <h2 className="mb-2 border-b border-neutral-300 pb-1 text-[13px] font-bold uppercase tracking-wider">{g}</h2>
            {layout === 'catalogue' ? (
              <div className="grid grid-cols-2 gap-3">
                {rows.map((i) => (
                  <div key={i.id} className="card overflow-hidden rounded border border-neutral-200">
                    <div className="flex aspect-[4/3] items-center justify-center bg-neutral-50">
                      {i.image_path && urls[i.image_path] ? <img src={urls[i.image_path]} alt="" className="h-full w-full object-contain" /> : <span className="text-neutral-400">No photo</span>}
                    </div>
                    <div className="p-2">
                      <div className="flex items-baseline justify-between gap-2">
                        <div className="text-[12px] font-bold">{i.name}</div>
                        {prices && <div className="whitespace-nowrap text-[12px] font-bold">{inr(i.mrp)}</div>}
                      </div>
                      <div className="text-[9.5px] text-neutral-600">{[i.code, i.collection, dimsText(i.dims)].filter(Boolean).join(' · ')}</div>
                      {i.spec && <div className="mt-1 line-clamp-3 text-[9.5px] text-neutral-700">{i.spec}</div>}
                      {prices && net && i.net != null && <div className="mt-1 text-[10.5px]">Your price <b>{inr(i.net)}</b></div>}
                      {prices && i.next_mrp != null && i.next_from && (
                        <div className="mt-1 text-[9.5px] font-semibold text-amber-700">From {day(i.next_from)}: MRP {inr(i.next_mrp)}{net && i.next_net != null ? ` · your price ${inr(i.next_net)}` : ''}</div>
                      )}
                    </div>
                  </div>
                ))}
              </div>
            ) : (
              <table>
                <thead><tr><th style={{ width: 44 }} /><th>Product</th><th>Code</th><th>Size</th>{prices && <th style={{ textAlign: 'right' }}>MRP</th>}{prices && net && <th style={{ textAlign: 'right' }}>Your price</th>}{changes && <th>New price from</th>}</tr></thead>
                <tbody>
                  {rows.map((i) => (
                    <tr key={i.id}>
                      <td>{i.image_path && urls[i.image_path] ? <img src={urls[i.image_path]} alt="" style={{ width: 38, height: 38, objectFit: 'cover', borderRadius: 3 }} /> : null}</td>
                      <td><b>{i.name}</b>{i.collection ? <div className="text-[9px] text-neutral-500">{i.collection}</div> : null}</td>
                      <td>{i.code}</td>
                      <td>{dimsText(i.dims)}</td>
                      {prices && <td style={{ textAlign: 'right' }}>{inr(i.mrp)}</td>}
                      {prices && net && <td style={{ textAlign: 'right' }}><b>{inr(i.net)}</b></td>}
                      {changes && <td className="text-amber-700">{i.next_mrp != null && i.next_from ? `${day(i.next_from)}: ${inr(i.next_mrp)}${net && i.next_net != null ? ` (${inr(i.next_net)})` : ''}` : ''}</td>}
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
          </section>
        ))}
        {!items.length && <p className="py-10 text-center text-neutral-500">Nothing to show.</p>}
        <footer className="mt-6 border-t border-neutral-300 pt-2 text-[9px] text-neutral-500">
          {items.length} products · {co?.legal_name || 'Minimal Stroke Studio Pvt. Ltd.'}{co?.gstin ? ` · GSTIN ${co.gstin}` : ''} · Made from the live catalogue on {today}; prices can change.
        </footer>
      </div>
    </div>
  );
}
