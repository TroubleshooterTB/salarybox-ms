'use client';

// Box labels on A4 sticker sheets (8 per sheet, 2 × 4): QR with the box code, order, customer, city, "box 2 of 5", contents.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { Qr } from '@/components/os/Qr';
import { cm, count, type OrderBox } from '@/lib/dispatch';

export default function BoxLabels() {
  const { id } = useParams<{ id: string }>();
  const [boxes, setBoxes] = useState<OrderBox[]>([]);
  const [loaded, setLoaded] = useState(false);
  useEffect(() => {
    supabase.from('order_box_list').select('*').eq('order_id', id).order('seq').then(({ data }) => { setBoxes((data as OrderBox[]) || []); setLoaded(true); });
  }, [id]);

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  const sheets: OrderBox[][] = [];
  for (let i = 0; i < boxes.length; i += 8) sheets.push(boxes.slice(i, i + 8));

  return (
    <>
      <style>{`@page { size: A4; margin: 0 } @media print { body * { visibility: hidden } .labels, .labels * { visibility: visible }
        .labels { position: absolute; inset: 0 } .no-print { display: none } .sheet { box-shadow: none !important; margin: 0 !important } }`}</style>
      <div className="no-print mb-4 flex items-center gap-3">
        <Button onClick={() => window.print()}>Print {count(boxes.length, 'label', 'labels')}</Button>
        <span className="text-sm text-ms-muted">A4 sticker sheet, 8 labels (2 across, 4 down). Stick one on each box.</span>
      </div>
      <div className="labels">
        {sheets.map((sheet, si) => (
          <div key={si} className="sheet mx-auto mb-6 grid bg-white text-black shadow"
            style={{ width: '210mm', height: '297mm', padding: '8mm 6mm', gridTemplateColumns: '1fr 1fr', gridTemplateRows: 'repeat(4, 1fr)', gap: '2mm', breakAfter: 'page' }}>
            {sheet.map((b) => (
              <div key={b.id} className="flex gap-3 overflow-hidden border border-dashed border-gray-300 p-3" style={{ fontFamily: 'var(--ms-font-loaded), sans-serif' }}>
                <div className="flex flex-col items-center">
                  <Qr value={b.code} size={110} />
                  <div className="mt-1 font-mono text-sm font-bold tracking-wider">{b.code}</div>
                </div>
                <div className="min-w-0 flex-1">
                  <div className="text-3xl font-extrabold leading-none">{b.seq}<span className="text-base font-semibold text-gray-500"> of {b.of_total}</span></div>
                  <div className="mt-2 text-sm font-bold">{b.order_number}</div>
                  <div className="truncate text-sm">{b.contact_name}</div>
                  <div className="text-sm font-semibold uppercase">{b.site_city}</div>
                  <div className="mt-2 line-clamp-2 text-xs">{b.label}</div>
                  <div className="text-xs text-gray-500">{cm(b)}{b.kg ? ` · ${b.kg} kg` : ''}</div>
                  <div className="mt-1 text-[10px] tracking-widest text-gray-500">MINIMAL STROKE · HANDLE WITH CARE</div>
                </div>
              </div>
            ))}
          </div>
        ))}
      </div>
    </>
  );
}
