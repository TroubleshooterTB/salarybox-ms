'use client';

// Printed manufacturing order (A4) for the factory: the items with photos, sizes and the chosen materials, the
// deliver-by date and a box for each making step to tick on the floor.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { signedUrls } from '@/lib/files';
import { TRACKER_STEPS, type MoItem, type MoLine, type MoMaterial, type MoRow, dimsText, moTitle, slotName } from '@/lib/factory';

const STEPS = ['Fabrication', 'Powder coating', 'Weight', 'Weaving', 'Wood work', 'Wood polish', 'Stone', 'Rope', 'Cushion farma', 'Fitting', 'Cushion', 'Glass', 'Final check'];
const fmt = (d: string | null) => (d ? new Date(d + 'T00:00:00').toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—');

export default function PrintMo() {
  const { id } = useParams<{ id: string }>();
  const [mo, setMo] = useState<MoRow | null>(null);
  const [lines, setLines] = useState<MoLine[]>([]);
  const [mats, setMats] = useState<MoMaterial[]>([]);
  const [imgs, setImgs] = useState<Record<string, string>>({});
  const [items, setItems] = useState<MoItem[]>([]);

  useEffect(() => {
    (async () => {
      const [m, l, mt] = await Promise.all([
        supabase.from('mo_list').select('*').eq('id', id).maybeSingle(),
        supabase.from('mo_line_list').select('*').eq('mo_id', id).order('sort'),
        supabase.from('mo_material_list').select('*').eq('mo_id', id),
      ]);
      supabase.from('mo_item_list').select('*').eq('mo_id', id).order('sort').then(({ data }) => setItems((data as MoItem[]) || []));
      setMo(m.data as MoRow); setLines((l.data as MoLine[]) || []); setMats((mt.data as MoMaterial[]) || []);
      const paths = [...((l.data as MoLine[]) || []).map((x) => x.image_path), ...((mt.data as MoMaterial[]) || []).map((x) => x.image_path)];
      setImgs(await signedUrls('os-catalogue', paths.filter(Boolean) as string[]));
    })();
  }, [id]);

  if (!mo) return <p className="text-sm text-ms-muted">Loading…</p>;
  return (
    <div className="mo-print">
      <style>{`
        @page { size: A4; margin: 10mm; }
        @media print { .no-print { display: none !important; } body { background: white; } .item { break-inside: avoid; } }
        .mo-print { color: #111; background: white; font-size: 11px; }
        .sheet { max-width: 190mm; margin: 0 auto; background: white; }
        @media screen { .sheet { padding: 12mm; box-shadow: 0 1px 6px rgba(0,0,0,.12); } }
      `}</style>
      <div className="no-print mb-4 flex justify-end"><Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button></div>
      <div className="sheet">
        <div className="flex items-start justify-between border-b-2 border-black pb-2">
          <div>
            <div className="text-2xl font-extrabold">Manufacturing order</div>
            <div className="text-base font-bold">{moTitle(mo)}</div>
          </div>
          <div className="text-right text-[11px] leading-snug">
            <div>{mo.order_number || mo.order_legacy_number ? <>Order <b>{mo.order_number || mo.order_legacy_number}</b>{mo.brand_code ? ` · ${mo.brand_code}` : ''}</> : <>Factory PO <b>{mo.legacy_number}</b></>}</div>
            {mo.site_location && <div>Location: <b>{mo.site_location}</b></div>}
            <div>Customer: <b>{mo.customer_name || '—'}</b></div>
            <div>Deliver by: <b>{fmt(mo.deliver_by)}</b></div>
            <div>Printed {new Date().toLocaleDateString('en-IN')}</div>
          </div>
        </div>
        <div className="mt-2 flex gap-6 text-[11px]">
          <span>{mo.queries_cleared_at ? '☑' : '☐'} Questions cleared{mo.queries_cleared_by_name ? ` (${mo.queries_cleared_by_name})` : ''}</span>
          <span>{mo.materials_checked_at ? '☑' : '☐'} Materials checked{mo.materials_checked_by_name ? ` (${mo.materials_checked_by_name})` : ''}</span>
        </div>
        {mo.notes && <div className="mt-2 border border-black p-2"><b>Notes:</b> {mo.notes}</div>}
        {items.length > 0 && (
          <div className="overflow-x-auto print:overflow-visible"><table className="mt-3 w-full border-collapse text-[9px]">
            <thead><tr><th className="border border-neutral-400 px-1 py-1 text-left">Item</th><th className="border border-neutral-400 px-1">Qty</th>
              {TRACKER_STEPS.map(([k, label]) => <th key={k} className="border border-neutral-400 px-0.5 py-1">{label}</th>)}</tr></thead>
            <tbody>{items.map((it) => (
              <tr key={it.id} className="item"><td className="border border-neutral-400 px-1 py-1.5 text-[10px] font-semibold">{it.item_name}</td>
                <td className="border border-neutral-400 px-1 text-center">{it.qty ?? ''}</td>
                {TRACKER_STEPS.map(([k]) => <td key={k} className="border border-neutral-400 text-center">{it.steps[k] === 'done' ? '☑' : it.steps[k] === 'na' ? '–' : '☐'}</td>)}</tr>
            ))}</tbody>
          </table></div>
        )}
        {lines.map((l, i) => {
          const sets = new Map<string, MoMaterial[]>();
          for (const m of mats.filter((x) => x.order_line_id === l.order_line_id)) sets.set(m.set_id, [...(sets.get(m.set_id) || []), m]);
          return (
            <div key={l.order_line_id} className="item mt-3 border border-neutral-400 p-2">
              <div className="flex gap-3">
                {l.image_path && imgs[l.image_path] ? <img src={imgs[l.image_path]} alt="" className="h-28 w-28 object-contain" /> : <div className="h-28 w-28 border border-dashed border-neutral-400" />}
                <div className="flex-1">
                  <div className="text-sm font-bold">{i + 1}. {l.product_name || l.description} — Qty {Number(l.qty)}</div>
                  {l.product_code && <div>{l.product_code}</div>}
                  {dimsText(l.dims) && <div>Size: <b>{dimsText(l.dims)}</b></div>}
                  {l.placement && <div>Placement: {l.placement}</div>}
                  {l.customisation_note && <div className="mt-1"><b>Customisation:</b> {l.customisation_note}</div>}
                  {[...sets.values()].map((ms, k) => (
                    <div key={k} className="mt-1">
                      <b>Finish choice {k + 1} — {Number(ms[0].set_qty)} pcs:</b>{' '}
                      {ms.map((m) => `${slotName(m.slot_key)}: ${[m.finish_code, m.finish_name].filter(Boolean).join(' ')}`).join(' · ')}
                    </div>
                  ))}
                </div>
              </div>
              <div className="mt-2 grid grid-cols-7 gap-1 text-[9px]">
                {STEPS.map((s) => <div key={s} className="border border-neutral-400 px-1 py-1.5">☐ {s}</div>)}
              </div>
            </div>
          );
        })}
        <div className="mt-6 grid grid-cols-3 gap-6 text-[11px]">
          {['Prepared by', 'Checked by (Factory Manager)', 'Received by (Supervisor)'].map((s) => <div key={s} className="border-t border-black pt-1">{s}</div>)}
        </div>
      </div>
    </div>
  );
}
