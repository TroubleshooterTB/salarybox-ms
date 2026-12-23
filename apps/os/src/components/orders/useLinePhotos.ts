'use client';

// Product names and photos for orders, after-sales tickets or partner orders shown outside Sales.
// The lookup returns only what the caller can already see on that screen, and never a price.
import { useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';
import type { StripLine } from './ProductStrip';

type Kind = 'orders' | 'tickets' | 'partner_orders';
interface Row { ref_id: string; sort: number; description: string | null; product_name: string | null; own_path: string | null; catalogue_path: string | null }

export function useLinePhotos(kind: Kind, ids: (string | null | undefined)[]) {
  const [by, setBy] = useState<Record<string, StripLine[]>>({});
  const key = [...new Set(ids.filter(Boolean) as string[])].sort().join(',');
  useEffect(() => {
    if (!key) { setBy({}); return; }
    let live = true;
    const list = key.split(',');
    supabase.rpc('os_line_photos', { p_orders: kind === 'orders' ? list : [], p_tickets: kind === 'tickets' ? list : [], p_partner_orders: kind === 'partner_orders' ? list : [] })
      .then(({ data }) => {
        if (!live) return;
        const out: Record<string, StripLine[]> = {};
        for (const r of ((data as Row[]) || []).sort((a, b) => a.sort - b.sort))
          (out[r.ref_id] ||= []).push({ description: r.description, image_path: r.own_path, product: r.product_name || r.catalogue_path ? { name: r.product_name || '', image_path: r.catalogue_path } : null });
        setBy(out);
      });
    return () => { live = false; };
  }, [kind, key]);
  return by;
}
