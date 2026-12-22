'use client';

// Small search pickers used by the sales tools: a catalogue product and one of my leads.
import { useEffect, useState } from 'react';
import { Input } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money } from '@/lib/sales';

export interface PickedProduct { id: string; name: string; code: string | null; mrp: number; brand_id: string | null; image_path: string | null }

export function ProductPicker({ onPick, brand, placeholder = 'Search a product by name or code' }:
  { onPick: (p: PickedProduct) => void; brand?: string | null; placeholder?: string }) {
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<PickedProduct[]>([]);
  useEffect(() => {
    const s = q.trim().replace(/[%,()]/g, '');
    if (s.length < 2) { setRows([]); return; }
    const t = setTimeout(async () => {
      let query = supabase.from('products').select('id, name, code, mrp, brand_id, image_path').eq('is_catalogue', true).eq('archived', false)
        .or(`name.ilike.%${s}%,code.ilike.%${s}%,legacy_code.ilike.%${s}%`).order('use_count', { ascending: false }).limit(10);
      if (brand) query = query.eq('brand_id', brand);
      const { data } = await query;
      setRows((data as PickedProduct[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q, brand]);
  return (
    <div className="relative">
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder={placeholder} />
      {rows.length > 0 && (
        <div className="absolute z-20 mt-1 w-full rounded-ms border border-ms-line bg-ms-surface shadow">
          {rows.map((r) => (
            <button key={r.id} type="button" className="flex w-full justify-between px-3 py-2 text-left text-sm hover:bg-ms-surface-2"
              onClick={() => { onPick(r); setQ(''); setRows([]); }}>
              <span>{r.name}{r.code ? <span className="text-ms-muted"> · {r.code}</span> : null}</span>
              <span className="text-ms-muted">{money(r.mrp)}</span>
            </button>
          ))}
        </div>
      )}
    </div>
  );
}

export interface PickedLead { id: string; title: string | null; contact_name: string | null; contact_phone: string | null; brand_id: string | null }

export function LeadPicker({ onPick, placeholder = 'Search a lead by customer name' }: { onPick: (l: PickedLead) => void; placeholder?: string }) {
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<PickedLead[]>([]);
  useEffect(() => {
    const s = q.trim().replace(/[%,()]/g, '');
    if (s.length < 2) { setRows([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('sales_lead_list').select('id, title, contact_name, contact_phone, brand_id')
        .is('deleted_at', null).or(`title.ilike.%${s}%,contact_name.ilike.%${s}%`).order('last_activity_at', { ascending: false, nullsFirst: false }).limit(10);
      setRows((data as PickedLead[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q]);
  return (
    <div className="relative">
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder={placeholder} />
      {rows.length > 0 && (
        <div className="absolute z-20 mt-1 w-full rounded-ms border border-ms-line bg-ms-surface shadow">
          {rows.map((r) => (
            <button key={r.id} type="button" className="block w-full px-3 py-2 text-left text-sm hover:bg-ms-surface-2"
              onClick={() => { onPick(r); setQ(''); setRows([]); }}>
              {r.contact_name || r.title}{r.contact_name && r.title && r.title !== r.contact_name ? <span className="text-ms-muted"> · {r.title}</span> : null}
            </button>
          ))}
        </div>
      )}
    </div>
  );
}
