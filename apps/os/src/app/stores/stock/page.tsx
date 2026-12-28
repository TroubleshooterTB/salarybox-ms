'use client';

// Stock in hand: what is in the store, in quality check, on the factory floor, at showrooms and partners, and on the way,
// by item and shade batch.

import { useCallback, useEffect, useMemo, useState } from 'react';
import { Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { useSignedUrls } from '@/lib/files';
import { qty, shadeText, type OnHand } from '@/lib/purchase';

const PLACE: Record<string, string> = { store: 'Store', qc: 'Quality check', wip: 'Factory floor', fg: 'Finished goods', transit: 'On the way' };
const KINDS: Record<string, string[]> = { store: ['store'], qc: ['qc'], wip: ['wip'], away: ['showroom', 'partner', 'fg'], transit: ['transit'] };

export default function StockInHand() {
  const [rows, setRows] = useState<OnHand[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');
  const [place, setPlace] = useState<'store' | 'qc' | 'wip' | 'away' | 'transit' | ''>('store');

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('stock_on_hand').select('*').order('item_name').order('item_id').order('location_id').order('lot_id'));
    setRows((data as OnHand[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const s = q.trim().toLowerCase();
  const shown = rows.filter((r) => Number(r.qty) > 0 && (!place || KINDS[place].includes(r.location_kind))
    && (!s || [r.item_name, r.item_code, r.lot_no, r.shade_code, r.shade_name, r.vendor_batch].some((x) => x?.toLowerCase().includes(s))));
  const byItem = useMemo(() => {
    const m = new Map<string, OnHand[]>();
    for (const r of shown) m.set(r.item_id, [...(m.get(r.item_id) || []), r]);
    return [...m.values()];
  }, [shown]);
  const swatches = useSignedUrls('os-catalogue', shown.map((r) => r.shade_image));

  return (
    <>
      <PageHeader title="Stock in hand" subtitle="Search by item, shade or batch. “Kept aside” is held for an order and should not be used for anything else." />
      <div className="mb-3 flex flex-wrap gap-2">
        {([['store', 'Store'], ['qc', 'Quality check'], ['wip', 'Factory floor'], ['away', 'Showrooms and partners'], ['transit', 'On the way'], ['', 'Everywhere']] as const).map(([k, l]) => (
          <button key={k} onClick={() => setPlace(k)} className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${place === k ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>{l}</button>
        ))}
      </div>
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search item, shade code or batch" className="mb-3 w-full" />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : byItem.length === 0 ? <Notice>Nothing found.</Notice> : (
        <ul className="space-y-2">
          {byItem.map((g) => {
            const total = g.reduce((n, r) => n + Number(r.qty), 0);
            const held = g.reduce((n, r) => n + Number(r.reserved), 0);
            return (
              <li key={g[0].item_id} className="rounded-ms border border-ms-line bg-ms-surface p-3">
                <div className="flex items-start justify-between gap-2">
                  <div className="font-bold">{g[0].item_name}</div>
                  <div className="text-right text-sm"><b>{qty(total, g[0].unit)}</b>{held > 0 && <div className="text-xs text-ms-muted">{qty(held, g[0].unit)} kept aside</div>}</div>
                </div>
                {g.some((r) => r.lot_id || place === '' || place === 'away') && (
                  <ul className="mt-2 divide-y divide-ms-line text-sm">
                    {g.map((r) => (
                      <li key={r.location_id + (r.lot_id || '')} className="flex items-center justify-between gap-2 py-1.5">
                        <span className="flex min-w-0 items-center gap-2">
                          {r.shade_image && swatches[r.shade_image] && <img src={swatches[r.shade_image]} alt="" className="h-6 w-6 shrink-0 rounded-full border border-ms-line object-cover" />}
                          <span className="truncate">{[r.lot_no ? 'Batch ' + r.lot_no : null, shadeText(r.shade_code, r.shade_name), place === '' || place === 'away' ? (['showroom', 'partner'].includes(r.location_kind) ? r.location_name : PLACE[r.location_kind] || r.location_name) : null].filter(Boolean).join(' · ') || r.location_name}</span>
                        </span>
                        <span className="shrink-0 text-xs">{qty(r.qty, r.unit)}{Number(r.reserved) > 0 ? ` (${qty(r.reserved, r.unit)} kept aside)` : ''}</span>
                      </li>
                    ))}
                  </ul>
                )}
              </li>
            );
          })}
        </ul>
      )}
    </>
  );
}
