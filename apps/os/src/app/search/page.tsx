'use client';

// Search: customers and enquiries, quotations, orders and products in one place. Shows only what the person may see.
import Link from 'next/link';
import { useSearchParams } from 'next/navigation';
import { Suspense, useEffect, useState } from 'react';
import { Badge, Card, Input, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money } from '@/lib/sales';

interface Hit { href: string; title: string; sub: string; tag?: string }

function SearchInner() {
  const params = useSearchParams();
  const [q, setQ] = useState(params.get('q') || '');
  const [groups, setGroups] = useState<{ title: string; hits: Hit[] }[] | null>(null);
  useEffect(() => { setQ(params.get('q') || ''); }, [params]);
  useEffect(() => {
    const s = q.trim().replace(/[%,()]/g, ' ');
    if (s.length < 2) { setGroups(null); return; }
    const digits = s.replace(/\D/g, '');
    const t = setTimeout(async () => {
      // A phone number: find who it belongs to (customer, collaborator, site supervisor, order)
      if (digits.length >= 6 && digits.length >= s.replace(/\s|\+|-/g, '').length - 1) {
        const { data } = await supabase.rpc('os_find_by_phone', { p_digits: digits });
        const rows = (data as { kind: string; id: string; title: string; sub: string; href: string }[]) || [];
        setGroups([{ title: `Phone number …${digits.slice(-6)}`, hits: rows.map((r) => ({ href: r.href, title: r.title, sub: r.sub, tag: r.kind })) }]);
        return;
      }
      const like = `%${s}%`;
      const [leads, quotes, orders, products] = await Promise.all([
        supabase.from('sales_lead_list').select('id, title, contact_name, city, stage_code, owner_name').is('deleted_at', null)
          .or(`title.ilike.${like},contact_name.ilike.${like},city.ilike.${like}`).order('last_activity_at', { ascending: false, nullsFirst: false }).limit(10),
        supabase.from('sales_quote_list').select('id, number, legacy_number, contact_name, amount_total, state').eq('scope', 'main')
          .or(`number.ilike.${like},legacy_number.ilike.${like},contact_name.ilike.${like}`).order('quote_date', { ascending: false }).limit(10),
        supabase.from('sales_order_list').select('id, number, legacy_number, contact_name, amount_total, status')
          .or(`number.ilike.${like},legacy_number.ilike.${like},contact_name.ilike.${like}`).order('order_date', { ascending: false }).limit(10),
        supabase.from('products').select('id, name, code, legacy_code, mrp').eq('archived', false)
          .or(`name.ilike.${like},code.ilike.${like},legacy_code.ilike.${like}`).limit(10),
      ]);
      setGroups([
        { title: 'Customers and enquiries', hits: (leads.data || []).map((l: any) => ({ href: `/sales/leads/${l.id}`, title: `${l.contact_name || 'Customer'} · ${l.title}`, sub: [l.city, l.owner_name].filter(Boolean).join(' · '), tag: l.stage_code })) },
        { title: 'Quotations', hits: (quotes.data || []).map((x: any) => ({ href: `/sales/quotes/${x.id}`, title: `${x.number || x.legacy_number} · ${x.contact_name || ''}`, sub: money(x.amount_total), tag: x.state })) },
        { title: 'Orders', hits: (orders.data || []).map((x: any) => ({ href: `/orders/${x.id}`, title: `${x.number || x.legacy_number} · ${x.contact_name || ''}`, sub: money(x.amount_total), tag: x.status })) },
        { title: 'Products', hits: (products.data || []).map((x: any) => ({ href: `/studio/catalogue?product=${x.id}`, title: x.name, sub: [x.code || x.legacy_code, x.mrp ? `MRP ${money(x.mrp)}` : null].filter(Boolean).join(' · ') })) },
      ]);
    }, 250);
    return () => clearTimeout(t);
  }, [q]);

  return (
    <>
      <PageHeader title="Search" subtitle="Find a customer, enquiry, quotation, order or product by name, number, city or phone number." />
      <div className="mb-4 max-w-lg"><Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="A name, number, city or phone number" inputMode="search" autoFocus /></div>
      {groups && groups.every((g) => g.hits.length === 0) && <p className="text-sm text-ms-muted">Nothing found.</p>}
      <div className="grid gap-4 md:grid-cols-2">
        {groups?.filter((g) => g.hits.length > 0).map((g) => (
          <Card key={g.title} title={g.title}>
            <ul className="divide-y divide-ms-line">
              {g.hits.map((h) => (
                <li key={h.href}><Link href={h.href} className="flex items-center justify-between gap-3 py-2 text-sm hover:underline">
                  <span className="min-w-0"><span className="block truncate font-semibold">{h.title}</span><span className="block truncate text-xs text-ms-muted">{h.sub}</span></span>
                  {h.tag && <Badge tone="neutral">{h.tag.replace(/_/g, ' ')}</Badge>}
                </Link></li>
              ))}
            </ul>
          </Card>
        ))}
      </div>
    </>
  );
}

export default function SearchPage() { return <Suspense fallback={null}><SearchInner /></Suspense>; }
