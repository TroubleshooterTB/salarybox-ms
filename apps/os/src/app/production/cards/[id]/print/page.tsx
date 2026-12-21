'use client';

// A printed job card (A5 on an A4 sheet): the QR opens the card; the tablet shows the same card by work centre.
import { useParams } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { shortDate } from '@/lib/purchase';
import { Qr } from '@/components/os/Qr';
import { pcs, type JobCard, type StepProgress } from '@/lib/floor';

export default function PrintJobCard() {
  const { id } = useParams<{ id: string }>();
  const [c, setC] = useState<JobCard | null>(null);
  const [steps, setSteps] = useState<StepProgress[]>([]);
  const [origin, setOrigin] = useState('');
  useEffect(() => {
    setOrigin(window.location.origin);
    supabase.from('job_card_list').select('*').eq('id', id).maybeSingle().then(async ({ data }) => {
      const card = data as JobCard | null; setC(card);
      if (card?.order_line_id) {
        const { data: s } = await supabase.from('order_step_progress').select('*').eq('order_line_id', card.order_line_id).order('seq');
        setSteps((s as StepProgress[]) || []);
      }
    });
  }, [id]);
  if (!c) return <p className="text-sm text-ms-muted">Loading…</p>;
  return (
    <>
      <div className="mb-4 flex items-center justify-between print:hidden">
        <p className="text-sm text-ms-muted">Print and keep it with the pieces. Scanning the QR opens this card.</p>
        <Button variant="accent" onClick={() => window.print()}>Print / Save PDF</Button>
      </div>
      <div className="mx-auto max-w-[210mm] bg-white p-8 text-black shadow print:p-0 print:shadow-none">
        <div className="flex items-start justify-between gap-6 border-b-2 border-black pb-4">
          <div>
            <div className="text-xs uppercase tracking-widest text-neutral-500">Job card{c.kind === 'rework' ? ' · rework' : ''}</div>
            <div className="text-3xl font-extrabold">{c.number}</div>
            <div className="mt-1 text-xl font-bold">{c.work_centre_name}{c.plant_code ? ` · Plant ${c.plant_code}` : ''}</div>
          </div>
          <Qr value={`${origin}/production/cards/${c.id}`} size={110} />
        </div>
        <table className="mt-4 w-full text-sm">
          <tbody>
            {[['Order', c.order_number || '—'], ['Item', c.description], ['Pieces', pcs(c.qty)], ['Instructions', c.note || '—'],
              ['Due', c.due_date ? shortDate(c.due_date) : '—'], ['For', c.assigned_name || 'Anyone at this work centre']]
              .map(([k, v]) => <tr key={k} className="border-b border-neutral-200"><td className="w-36 py-2 text-neutral-500">{k}</td><td className="py-2 font-semibold">{v}</td></tr>)}
          </tbody>
        </table>
        {steps.length > 0 && (
          <div className="mt-5">
            <div className="mb-1 text-xs uppercase tracking-widest text-neutral-500">Making steps</div>
            <ol className="flex flex-wrap gap-1 text-xs">
              {steps.map((s) => <li key={s.route_step_id} className={`rounded border px-2 py-1 ${s.route_step_id === c.route_step_id ? 'border-black font-bold' : 'border-neutral-300'}`}>{s.seq}. {s.work_centre_name}</li>)}
            </ol>
          </div>
        )}
        <table className="mt-6 w-full border border-neutral-300 text-sm">
          <thead><tr className="bg-neutral-100 text-left"><th className="p-2">Date</th><th className="p-2">Worker</th><th className="p-2">Pieces done</th><th className="p-2">Checked by</th></tr></thead>
          <tbody>{[1, 2, 3, 4].map((n) => <tr key={n} className="h-9 border-t border-neutral-300"><td /><td /><td /><td /></tr>)}</tbody>
        </table>
        <p className="mt-3 text-xs text-neutral-500">Use the tablet to start and finish work. Fill this table only if the tablet is not working.</p>
      </div>
    </>
  );
}
