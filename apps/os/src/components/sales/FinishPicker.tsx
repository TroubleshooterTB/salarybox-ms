'use client';

// Swatch picker for one material slot (fabric, wicker/rope, powder coat, …). Shows active finishes only.

import { useEffect, useState } from 'react';
import { Button, Input } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useSignedUrls } from '@/lib/files';

export interface FinishLite { id: string; family_code: string; code: string | null; name: string; maker: string | null; image_path: string | null }

export default function FinishPicker({ family, title, onPick, onClose }:
  { family: string; title: string; onPick: (f: FinishLite | null) => void; onClose: () => void }) {
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<FinishLite[]>([]);
  const [loading, setLoading] = useState(true);
  const urls = useSignedUrls('os-catalogue', rows.map((r) => r.image_path));

  useEffect(() => {
    const t = setTimeout(async () => {
      setLoading(true);
      let query = supabase.from('finish_options').select('id, family_code, code, name, maker, image_path')
        .eq('family_code', family).eq('is_active', true).order('name').limit(120);
      const s = q.trim().replace(/[%,()]/g, ' ');
      if (s) query = query.or(`name.ilike.%${s}%,code.ilike.%${s}%,maker.ilike.%${s}%`);
      const { data } = await query;
      setRows((data as FinishLite[]) || []);
      setLoading(false);
    }, 250);
    return () => clearTimeout(t);
  }, [family, q]);

  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-black/40 p-0 sm:items-center sm:p-6" onClick={onClose}>
      <div className="flex max-h-[85vh] w-full max-w-3xl flex-col rounded-t-ms bg-ms-surface sm:rounded-ms" onClick={(e) => e.stopPropagation()}>
        <div className="flex items-center justify-between gap-3 border-b border-ms-line p-4">
          <div className="text-sm font-bold">{title}</div>
          <div className="flex gap-2">
            <Button size="sm" variant="ghost" onClick={() => onPick(null)}>Clear</Button>
            <Button size="sm" variant="ghost" onClick={onClose}>Close</Button>
          </div>
        </div>
        <div className="p-4 pb-2">
          <Input placeholder="Search name, code or maker…" value={q} onChange={(e) => setQ(e.target.value)} autoFocus />
        </div>
        <div className="grid flex-1 grid-cols-3 gap-3 overflow-y-auto p-4 pt-2 sm:grid-cols-5">
          {loading && rows.length === 0 && <p className="col-span-full text-sm text-ms-muted">Loading…</p>}
          {!loading && rows.length === 0 && <p className="col-span-full text-sm text-ms-muted">No active finishes match.</p>}
          {rows.map((f) => (
            <button key={f.id} onClick={() => onPick(f)} className="group text-left">
              <div className="aspect-square overflow-hidden rounded-ms border border-ms-line bg-ms-surface-2 group-hover:border-ms-ink">
                {f.image_path && urls[f.image_path]
                  ? <img src={urls[f.image_path]} alt="" className="h-full w-full object-cover" loading="lazy" />
                  : <div className="flex h-full items-center justify-center text-[10px] text-ms-muted">No swatch</div>}
              </div>
              <div className="mt-1 truncate text-xs font-semibold">{f.name}</div>
              <div className="truncate text-[10px] text-ms-muted">{[f.code, f.maker].filter(Boolean).join(' · ')}</div>
            </button>
          ))}
        </div>
      </div>
    </div>
  );
}
