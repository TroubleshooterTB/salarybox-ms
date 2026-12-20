'use client';

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import GateChips from '@/components/orders/GateChips';
import { type OrderRow, ORDER_STATUS, STATUS_TONE, orderRef } from '@/lib/orders';
import { money, useSalesSettings, when } from '@/lib/sales';

const PAGE = 50;

export default function AllOrders() {
  const { session } = useStore();
  const me = session?.user?.id;
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [who, setWho] = useState<'mine' | 'all'>('mine');
  const [status, setStatus] = useState('');
  const [brand, setBrand] = useState('');
  const [source, setSource] = useState<'' | 'new' | 'imported'>('');
  const [q, setQ] = useState('');
  const [debounced, setDebounced] = useState('');
  const [rows, setRows] = useState<OrderRow[]>([]);
  const [total, setTotal] = useState(0);
  const [page, setPage] = useState(0);
  const [error, setError] = useState('');
  const [loading, setLoading] = useState(true);

  useEffect(() => {
    const s = access.permissions.get('sales.orders:view');
    if (access.isSuperAdmin || (s && s !== 'own')) setWho('all');
  }, [access.permissions, access.isSuperAdmin]);
  useEffect(() => { const t = setTimeout(() => setDebounced(q.trim()), 300); return () => clearTimeout(t); }, [q]);
  useEffect(() => setPage(0), [who, status, brand, source, debounced]);

  useEffect(() => {
    (async () => {
      setLoading(true);
      let query = supabase.from('sales_order_list').select('*', { count: 'exact' }).eq('scope', 'main');
      if (who === 'mine' && me) query = query.eq('salesperson_id', me);
      if (status) query = query.eq('status', status);
      if (brand) query = query.eq('brand_id', brand);
      if (source) query = query.eq('imported', source === 'imported');
      if (debounced) {
        const t = debounced.replace(/[%,()]/g, ' ');
        query = query.or(`number.ilike.%${t}%,legacy_number.ilike.%${t}%,contact_name.ilike.%${t}%,site_city.ilike.%${t}%,quote_ref.ilike.%${t}%`);
      }
      const { data, error: e, count } = await query.order('order_date', { ascending: false }).order('created_at', { ascending: false })
        .range(page * PAGE, page * PAGE + PAGE - 1);
      if (e) setError(e.message);
      setRows((data as OrderRow[]) || []);
      setTotal(count || 0);
      setLoading(false);
    })();
  }, [who, me, status, brand, source, debounced, page]);

  return (
    <>
      <PageHeader title="All orders" subtitle="Orders imported from Odoo keep their S-number and Odoo stage." />
      <div className="mb-4 flex flex-wrap gap-2">
        <Select value={who} onChange={(e) => setWho(e.target.value as 'mine' | 'all')} className="w-auto">
          <option value="mine">My orders</option><option value="all">Everyone I can see</option>
        </Select>
        <Select value={status} onChange={(e) => setStatus(e.target.value)} className="w-auto">
          <option value="">Any status</option>
          {Object.entries(ORDER_STATUS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </Select>
        <Select value={brand} onChange={(e) => setBrand(e.target.value)} className="w-auto">
          <option value="">All brands</option>
          {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
        </Select>
        <Select value={source} onChange={(e) => setSource(e.target.value as '' | 'new' | 'imported')} className="w-auto">
          <option value="">New and imported</option><option value="new">Booked here</option><option value="imported">Imported from Odoo</option>
        </Select>
        <Input placeholder="Order, quote, customer, city…" value={q} onChange={(e) => setQ(e.target.value)} className="w-full sm:w-64" />
      </div>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <Table head={['Order', 'Customer', 'Status', 'Checks', 'Salesperson', 'Value', 'Paid', 'Date']}>
        {rows.map((o) => (
          <tr key={o.id} className="hover:bg-ms-surface-2">
            <td className="whitespace-nowrap font-semibold"><Link href={`/orders/${o.id}`} className="hover:underline">{orderRef(o)}</Link></td>
            <td><div className="max-w-[220px] truncate">{o.contact_name || '—'}</div><div className="text-xs text-ms-muted">{o.site_city || ''}</div></td>
            <td>
              <Badge tone={STATUS_TONE[o.status]}>{ORDER_STATUS[o.status] || o.status}</Badge>
              {o.imported && o.legacy_stage && <div className="mt-0.5 max-w-[180px] truncate text-[11px] text-ms-muted">Odoo: {o.legacy_stage}</div>}
            </td>
            <td>{o.status === 'booked' ? <GateChips order={o} /> : <span className="text-xs text-ms-muted">—</span>}</td>
            <td className="whitespace-nowrap">{o.salesperson_name || '—'}</td>
            <td className="whitespace-nowrap text-right">{money(o.amount_total)}</td>
            <td className="whitespace-nowrap text-right">{o.imported ? '—' : money(o.paid_verified)}</td>
            <td className="whitespace-nowrap">{when(o.order_date, false)}</td>
          </tr>
        ))}
      </Table>
      {!loading && rows.length === 0 && <p className="mt-4 text-sm text-ms-muted">No orders match.</p>}
      <div className="mt-4 flex items-center justify-between text-sm text-ms-muted">
        <span>{total} order{total === 1 ? '' : 's'}</span>
        <div className="flex gap-2">
          <Button size="sm" variant="ghost" disabled={page === 0} onClick={() => setPage(page - 1)}>Previous</Button>
          <Button size="sm" variant="ghost" disabled={(page + 1) * PAGE >= total} onClick={() => setPage(page + 1)}>Next</Button>
        </div>
      </div>
    </>
  );
}
