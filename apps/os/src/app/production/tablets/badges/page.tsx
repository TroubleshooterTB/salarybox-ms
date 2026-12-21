'use client';

// Badge sticker sheet: 2 × 5 badges per A4 page. The worker scans the code on the tablet.
import { useSearchParams } from 'next/navigation';
import { Suspense, useEffect, useState } from 'react';
import { Button, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { Qr } from '@/components/os/Qr';
import type { FloorWorker } from '@/lib/floor';

export default function BadgeSheetPage() {
  return <Suspense fallback={null}><Sheet /></Suspense>;
}

function Sheet() {
  const ids = (useSearchParams().get('ids') || '').split(',').filter(Boolean);
  const [rows, setRows] = useState<FloorWorker[] | null>(null);
  useEffect(() => {
    supabase.rpc('os_floor_workers', { p_q: '' }).then(({ data }) => setRows(((data as FloorWorker[]) || []).filter((w) => ids.includes(w.id) && w.badge_code)));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [ids.join(',')]);
  if (!rows) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (rows.length === 0) return <Notice>No badges to print. Pick people with a badge on the Tablets and badges page.</Notice>;
  return (
    <>
      <div className="mb-4 flex items-center justify-between print:hidden">
        <p className="text-sm text-ms-muted">{rows.length} badge(s). Print on A4 sticker sheets (10 per page) at 100% size.</p>
        <Button variant="accent" onClick={() => window.print()}>Print</Button>
      </div>
      <div className="mx-auto grid max-w-[210mm] grid-cols-2 gap-[4mm] bg-white p-[8mm] text-black print:p-0">
        {rows.map((w) => (
          <div key={w.id} className="flex h-[52mm] items-center gap-4 break-inside-avoid rounded border border-neutral-300 p-3">
            <Qr value={w.badge_code!} size={130} />
            <div className="min-w-0">
              <div className="text-[10px] uppercase tracking-widest text-neutral-500">Minimal Stroke · Worker badge</div>
              <div className="text-lg font-extrabold leading-tight">{w.full_name}</div>
              <div className="text-xs text-neutral-600">{[w.employee_id, w.department].filter(Boolean).join(' · ')}</div>
              <div className="mt-2 font-mono text-sm tracking-widest">{w.badge_code}</div>
            </div>
          </div>
        ))}
      </div>
    </>
  );
}
