'use client';

import ProductStrip, { type StripLine } from '@/components/orders/ProductStrip';
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { type QuoteRow, APPROVAL, QUOTE_STATE, QUOTE_TYPE, money, useSalesSettings, when } from '@/lib/sales';

const PAGE = 50;

export default function Quotes() {
  const { session } = useStore();
  const me = session?.user?.id;
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [who, setWho] = useState<'mine' | 'all'>('mine');
  const [state, setState] = useState('');
  const [type, setType] = useState('');
  const [brand, setBrand] = useState('');
  const [q, setQ] = useState('');
  const [debounced, setDebounced] = useState('');
  const [rows, setRows] = useState<QuoteRow[]>([]);
  const [strips, setStrips] = useState<Record<string, StripLine[]>>({});
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(0);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    const s = access.permissions.get('sales.quotes:view');
    if (access.isSuperAdmin || (s && s !== 'own')) setWho('all');
  }, [access.permissions, access.isSuperAdmin]);
  useEffect(() => { const t = setTimeout(() => setDebounced(q.trim()), 300); return () => clearTimeout(t); }, [q]);
  useEffect(() => setPage(0), [who, state, type, brand, debounced]);

  useEffect(() => {
    (async () => {
      setLoading(true);
      let query = supabase.from('sales_quote_list').select('*', { count: 'exact' }).eq('scope', 'main');
      if (who === 'mine' && me) query = query.eq('salesperson_id', me);
      if (state) query = query.eq('state', state);
      if (type) query = query.eq('quote_type', type);
      if (brand) query = query.eq('brand_id', brand);
      if (debounced) {
        const t = debounced.replace(/[%,()]/g, ' ');
        query = query.or(`number.ilike.%${t}%,legacy_number.ilike.%${t}%,contact_name.ilike.%${t}%,city.ilike.%${t}%`);
      }
      const { data, error: e, count } = await query.order('created_at', { ascending: false }).range(page * PAGE, page * PAGE + PAGE - 1);
      if (e) setError(e.message);
      const list = (data as QuoteRow[]) || [];
      setRows(list);
      if (list.length) {
        const { data: ls } = await supabase.from('quote_lines').select('quote_id, sort, description, image_path, product:products(name, image_path)')
          .in('quote_id', list.map((x) => x.id)).eq('line_kind', 'product').order('sort');
        const by: Record<string, StripLine[]> = {};
        for (const l of (ls as unknown as (StripLine & { quote_id: string })[]) || []) (by[l.quote_id] ||= []).push(l);
        setStrips(by);
      }
      setTotal(count || 0);
      setLoading(false);
    })();
  }, [who, me, state, type, brand, debounced, page]);

  return (
    <>
      <PageHeader title="Quotations" subtitle="Every quotation, newest first. Imported Odoo quotes keep their S-number."
        actions={access.can('sales.quotes', 'create') && <Link href="/sales/quotes/new"><Button>New quotation</Button></Link>} />
      <div className="mb-4 flex flex-wrap gap-2">
        <Select value={who} onChange={(e) => setWho(e.target.value as 'mine' | 'all')} className="w-auto">
          <option value="mine">My quotes</option><option value="all">Everyone I can see</option>
        </Select>
        <Select value={state} onChange={(e) => setState(e.target.value)} className="w-auto">
          <option value="">Any status</option>
          {Object.entries(QUOTE_STATE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </Select>
        <Select value={type} onChange={(e) => setType(e.target.value)} className="w-auto">
          <option value="">Any type</option>
          {Object.entries(QUOTE_TYPE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </Select>
        <Select value={brand} onChange={(e) => setBrand(e.target.value)} className="w-auto">
          <option value="">All brands</option>
          {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
        </Select>
        <Input placeholder="Number, customer, city…" value={q} onChange={(e) => setQ(e.target.value)} className="w-full sm:w-64" />
      </div>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <Table head={['Quote', 'Customer', 'Type', 'Status', 'Salesperson', 'Amount', 'Disc.', 'Date']}>
        {rows.map((r) => (
          <tr key={r.id}>
            <td className="whitespace-nowrap"><Link href={`/sales/quotes/${r.id}`} className="font-semibold hover:underline">{r.number || r.legacy_number}</Link>
              {r.brand_code && <span className="ml-1 text-xs text-ms-muted">{r.brand_code}</span>}</td>
            <td><div className="max-w-[220px] truncate">{r.contact_name || r.lead_title || '—'}</div><div className="text-xs text-ms-muted">{r.city}</div><ProductStrip lines={strips[r.id]} max={4} /></td>
            <td className="text-xs">{QUOTE_TYPE[r.quote_type || ''] || '—'}{r.revision ? ` · rev ${r.revision}` : ''}</td>
            <td>
              <Badge tone={r.state === 'sent' ? 'accent' : r.state === 'confirmed' ? 'ok' : r.state === 'cancelled' ? 'bad' : 'neutral'}>{QUOTE_STATE[r.state]}</Badge>
              {r.state === 'draft' && r.number && r.approval_status !== 'not_needed' && <div className="mt-0.5 text-[11px] text-ms-warn">{APPROVAL[r.approval_status]}</div>}
            </td>
            <td className="text-xs">{r.salesperson_name || '—'}</td>
            <td className="whitespace-nowrap">{money(r.amount_total)}</td>
            <td className="text-xs">{r.discount_pct != null ? `${Number(r.discount_pct).toFixed(0)}%` : '—'}</td>
            <td className="whitespace-nowrap text-xs text-ms-muted">{when(r.quote_date || r.created_at, false)}</td>
          </tr>
        ))}
      </Table>
      {!loading && rows.length === 0 && <p className="py-6 text-center text-sm text-ms-muted">No quotes match.</p>}
      <div className="mt-3 flex items-center justify-between text-xs text-ms-muted">
        <span>{total.toLocaleString('en-IN')} quotes</span>
        <div className="flex gap-2">
          <Button size="sm" variant="ghost" disabled={page === 0} onClick={() => setPage((p) => p - 1)}>Previous</Button>
          <Button size="sm" variant="ghost" disabled={(page + 1) * PAGE >= total} onClick={() => setPage((p) => p + 1)}>Next</Button>
        </div>
      </div>
    </>
  );
}
