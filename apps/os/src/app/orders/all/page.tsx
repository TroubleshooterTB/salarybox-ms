'use client';

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Button, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import GateChips from '@/components/orders/GateChips';
import { type FactoryByOrder, type OrderRow, ODOO_STAGE, STAGE_LABEL, STATUS_TONE, orderRef, orderStage } from '@/lib/orders';
import ProductStrip, { type StripLine } from '@/components/orders/ProductStrip';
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
  const [strips, setStrips] = useState<Record<string, StripLine[]>>({});
  const [fac, setFac] = useState<Map<string, FactoryByOrder> | null>(null);

  // The factory's view of each order (MO parts and their stage): imported Odoo orders keep status 'released',
  // so "In the factory", "Ready" and "Delivered" also take orders whose MOs say so.
  useEffect(() => {
    allPages(() => supabase.from('mo_by_order').select('*').order('order_id')).then(({ data }) =>
      setFac(new Map(((data as FactoryByOrder[]) || []).map((r) => [r.order_id, r]))));
  }, []);

  useEffect(() => {
    const s = access.permissions.get('sales.orders:view');
    if (access.isSuperAdmin || (s && s !== 'own')) setWho('all');
  }, [access.permissions, access.isSuperAdmin]);
  useEffect(() => { const t = setTimeout(() => setDebounced(q.trim()), 300); return () => clearTimeout(t); }, [q]);
  useEffect(() => setPage(0), [who, status, brand, source, debounced]);

  useEffect(() => {
    (async () => {
      if (fac === null) return;
      setLoading(true);
      let query = supabase.from('sales_order_list').select('*', { count: 'exact' }).eq('scope', 'main');
      if (who === 'mine' && me) query = query.eq('salesperson_id', me);
      if (status && ['in_production', 'ready', 'delivered'].includes(status)) {
        // its own status, or released and the factory (or the last Odoo stage, when no MO) says so
        const all = [...(fac?.keys() || [])];
        const ids = all.filter((k) => fac?.get(k)?.factory_stage === status);
        const odoo = Object.entries(ODOO_STAGE).filter(([, v]) => v === status).map(([k]) => `"${k}"`);
        const parts = [`status.eq.${status}`];
        if (ids.length) parts.push(`and(status.eq.released,id.in.(${ids.join(',')}))`);
        if (odoo.length) parts.push(`and(status.eq.released,legacy_stage.in.(${odoo.join(',')})${all.length ? `,id.not.in.(${all.join(',')})` : ''})`);
        query = query.or(parts.join(','));
      } else if (status) query = query.eq('status', status);
      if (brand) query = query.eq('brand_id', brand);
      if (source) query = query.eq('imported', source === 'imported');
      if (debounced) {
        const t = debounced.replace(/[%,()]/g, ' ');
        query = query.or(`number.ilike.%${t}%,legacy_number.ilike.%${t}%,contact_name.ilike.%${t}%,site_city.ilike.%${t}%,quote_ref.ilike.%${t}%`);
      }
      const { data, error: e, count } = await query.order('order_date', { ascending: false }).order('created_at', { ascending: false })
        .range(page * PAGE, page * PAGE + PAGE - 1);
      if (e) setError(e.message);
      const list = (data as OrderRow[]) || [];
      setRows(list);
      setTotal(count || 0);
      if (list.length) {
        const { data: ls } = await supabase.from('order_lines').select('order_id, sort, description, image_path, product:products(name, image_path)')
          .in('order_id', list.map((x) => x.id)).eq('line_kind', 'product').order('sort');
        const by: Record<string, StripLine[]> = {};
        for (const l of (ls as unknown as (StripLine & { order_id: string })[]) || []) (by[l.order_id] ||= []).push(l);
        setStrips(by);
      }
      setLoading(false);
    })();
  }, [who, me, status, brand, source, debounced, page, fac]);

  return (
    <>
      <PageHeader title="All orders" subtitle="Every order and where it stands. Tap one to see what is next. Old orders from Odoo keep their old number." />
      <div className="mb-3 flex flex-wrap gap-2">
        {([['', 'All'], ['booked', 'Waiting to start'], ['in_design', 'In design'], ['in_production', 'In the factory'], ['ready', 'Ready'], ['dispatched', 'On the way'], ['delivered', 'Delivered'], ['cancelled', 'Cancelled']] as const).map(([k, l]) => (
          <button key={k} onClick={() => setStatus(k)}
            className={`rounded-full px-4 py-1.5 text-sm font-semibold transition ${status === k ? 'bg-ms-accent text-white shadow-ms' : 'border border-ms-line bg-ms-surface text-ms-ink hover:bg-ms-surface-2'}`}>{l}</button>
        ))}
      </div>
      <div className="mb-4 flex flex-wrap gap-2">
        <Select value={who} onChange={(e) => setWho(e.target.value as 'mine' | 'all')} className="w-auto">
          <option value="mine">My orders</option><option value="all">Everyone I can see</option>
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
      <Table head={['Customer and order', 'Where it is', 'Value', 'Paid', 'Salesperson', 'Date']}>
        {rows.map((o) => {
          const pct = !o.imported && o.amount_total ? Math.min(100, Math.round((Number(o.paid_verified || 0) / Number(o.amount_total)) * 100)) : null;
          return (
          <tr key={o.id} className="hover:bg-ms-surface-2">
            <td><Link href={`/orders/${o.id}`} className="block max-w-[320px] hover:underline">
              <span className="block truncate font-bold">{o.contact_name || '—'}</span>
              <span className="block text-xs text-ms-muted">{orderRef(o)}{o.site_city ? ` · ${o.site_city}` : ''}</span></Link>
              <ProductStrip lines={strips[o.id]} /></td>
            <td>
              {(() => { const f = fac?.get(o.id); const st = orderStage(o, f); return <>
                <Badge tone={STATUS_TONE[st]}>{STAGE_LABEL[st] || st}</Badge>
                {f && st !== 'delivered' && (f.items_total ? <div className="mt-1 text-[11px] text-ms-muted">{f.items_ready} of {f.items_total} items ready</div> : null)}
                {f?.mo_numbers && <div className="mt-0.5 text-[11px] text-ms-muted">{f.mo_numbers}</div>}
                {!f && o.imported && o.legacy_stage && !ODOO_STAGE[o.legacy_stage] && <div className="mt-0.5 max-w-[180px] truncate text-[11px] text-ms-muted">Odoo: {o.legacy_stage}</div>}
              </>; })()}
              {o.status === 'booked' && <div className="mt-1"><GateChips order={o} /></div>}
            </td>
            <td className="whitespace-nowrap text-right font-semibold">{money(o.amount_total)}</td>
            <td className="whitespace-nowrap">{pct == null ? <span className="text-xs text-ms-muted">—</span> : (
              <div className="w-28"><div className="flex justify-between text-xs"><span>{money(o.paid_verified)}</span><span className="text-ms-muted">{pct}%</span></div>
                <div className="mt-1 h-1.5 overflow-hidden rounded-full bg-ms-surface-2"><div className={`h-full rounded-full ${pct >= 100 ? 'bg-ms-ok' : 'bg-ms-info'}`} style={{ width: `${pct}%` }} /></div></div>)}</td>
            <td className="whitespace-nowrap">{o.salesperson_name || '—'}</td>
            <td className="whitespace-nowrap">{when(o.order_date, false)}</td>
          </tr>
          );
        })}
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
