'use client';

// New quotation: pick the customer's enquiry (or make a new one), choose Selection or Primary, and the quote opens.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { when } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';

interface Lead { id: string; title: string; contact_name: string | null; city: string | null; owner_name: string | null; stage_code: string; brand_code: string | null; last_activity_at: string | null }

export default function NewQuote() {
  const router = useRouter();
  const access = useWorkspaceAccess();
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<Lead[]>([]);
  const [busy, setBusy] = useState('');
  const [err, setErr] = useState('');
  useEffect(() => {
    const t = setTimeout(async () => {
      let query = supabase.from('sales_lead_list').select('id, title, contact_name, city, owner_name, stage_code, brand_code, last_activity_at')
        .eq('archived', false).is('deleted_at', null).not('stage_code', 'in', '(won,lost)').order('last_activity_at', { ascending: false, nullsFirst: false }).limit(25);
      const s = q.trim();
      if (s) query = query.or(`title.ilike.%${s.replace(/[%,()]/g, ' ')}%,contact_name.ilike.%${s.replace(/[%,()]/g, ' ')}%,city.ilike.%${s.replace(/[%,()]/g, ' ')}%`);
      const { data, error } = await query;
      setErr(errorText(error)); setRows((data as Lead[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [q]);

  const make = async (lead: Lead, type: 'selection' | 'primary') => {
    setBusy(lead.id + type); setErr('');
    const { data, error } = await supabase.rpc('os_quote_create', { p_lead: lead.id, p_type: type, p_brand: null });
    if (error) { setErr(errorText(error)); setBusy(''); return; }
    router.push(`/sales/quotes/${data}`);
  };

  if (!access.can('sales.quotes', 'create')) return <Notice tone="warn">Your role does not make quotations.</Notice>;
  return (
    <>
      <PageHeader title="New quotation" subtitle="Every quote belongs to a customer's enquiry. Pick it below, or make the enquiry first if the customer is new."
        actions={<Link href="/sales/leads/new"><Button variant="ghost">New customer enquiry</Button></Link>} />
      {err && <Notice tone="bad">{err}</Notice>}
      <Card>
        <Input placeholder="Search by customer, enquiry or city" value={q} onChange={(e) => setQ(e.target.value)} autoFocus />
        <ul className="mt-3 divide-y divide-ms-line">
          {rows.length === 0 && <li className="py-3 text-sm text-ms-muted">No open enquiries found. Make a new enquiry first.</li>}
          {rows.map((l) => (
            <li key={l.id} className="flex flex-wrap items-center justify-between gap-3 py-2.5">
              <div className="min-w-0">
                <div className="truncate text-sm font-semibold">{l.contact_name && l.contact_name !== l.title ? `${l.contact_name} · ${l.title}` : l.title}</div>
                <div className="truncate text-xs text-ms-muted">{[l.city, l.brand_code, l.owner_name, l.last_activity_at ? `last activity ${when(l.last_activity_at, false)}` : null].filter(Boolean).join(' · ')}</div>
              </div>
              <div className="flex gap-2">
                <Button size="sm" variant="ghost" disabled={!!busy} onClick={() => make(l, 'selection')}>{busy === l.id + 'selection' ? 'Making…' : 'Selection quote'}</Button>
                <Button size="sm" disabled={!!busy} onClick={() => make(l, 'primary')}>{busy === l.id + 'primary' ? 'Making…' : 'Primary quote'}</Button>
              </div>
            </li>
          ))}
        </ul>
        <p className="mt-3 text-xs text-ms-muted">Selection quote: options for the customer to choose from, no total. Primary quote: the chosen items with totals.</p>
      </Card>
    </>
  );
}
