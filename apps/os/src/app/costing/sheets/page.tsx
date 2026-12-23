'use client';

// Cost sheets: the imported Excel baseline, new standard sheets and costed custom items. Variance shows how far
// today's rates moved the cost since approval; "No product" flags sheets still to link to the catalogue.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { SHEET_STATUS, SHEET_TONE, type SheetListRow, pct, rupees } from '@/lib/costing';
import { rpcError } from '@/lib/sales';

const PAGE = 100;
type Filter = 'all' | 'unlinked' | 'excel_diff' | 'variance' | 'below' | 'drafts' | 'custom';

export default function CostSheets() {
  const access = useWorkspaceAccess();
  const router = useRouter();
  const [rows, setRows] = useState<SheetListRow[] | null>(null);
  const [count, setCount] = useState(0);
  const [q, setQ] = useState('');
  const [brand, setBrand] = useState('');
  const [filter, setFilter] = useState<Filter>('all');
  const [page, setPage] = useState(0);
  const [error, setError] = useState('');

  const load = useCallback(async () => {
    let qy = supabase.from('cost_sheet_list').select('*', { count: 'exact' }).neq('status', 'superseded');
    const s = q.trim().replace(/[%,()]/g, ' ');
    if (s) qy = qy.or(`name.ilike.%${s}%,type_label.ilike.%${s}%,product_name.ilike.%${s}%,size_label.ilike.%${s}%`);
    if (brand) qy = qy.eq('brand_code', brand);
    if (filter === 'unlinked') qy = qy.eq('needs_product_link', true);
    if (filter === 'excel_diff') qy = qy.or('excel_diff.gt.1,excel_diff.lt.-1');
    if (filter === 'variance') qy = qy.or('variance.gt.1,variance.lt.-1');
    if (filter === 'below') qy = qy.lt('margin_at_mrp', 30);
    if (filter === 'drafts') qy = qy.in('status', ['draft', 'submitted', 'rejected']);
    if (filter === 'custom') qy = qy.eq('kind', 'custom');
    const { data, count: c, error: e } = await qy.order('name').order('type_label').range(page * PAGE, page * PAGE + PAGE - 1);
    if (e) setError(rpcError(e));
    setRows((data as SheetListRow[]) || []);
    setCount(c || 0);
  }, [q, brand, filter, page]);
  useEffect(() => { const t = setTimeout(load, 200); return () => clearTimeout(t); }, [load]);
  useEffect(() => setPage(0), [q, brand, filter]);

  const newSheet = async () => {
    const { data, error: e } = await supabase.rpc('os_cost_sheet_save', { p_sheet: null, p: { name: 'New cost sheet' } });
    if (e) return setError(rpcError(e));
    router.push(`/costing/sheets/${data}`);
  };

  const filters: [Filter, string][] = [['all', 'All'], ['unlinked', 'No product link'], ['excel_diff', 'Excel total differs'],
    ['variance', 'Cost moved since approval'], ['below', 'Margin under 30% at MRP'], ['drafts', 'Drafts & to approve'], ['custom', 'Custom items']];

  return (
    <>
      <PageHeader title="Cost sheets" subtitle={`${count} sheet${count === 1 ? '' : 's'}. Totals are worked out from the lines and today's approved rates.`}
        actions={<div className="flex gap-2"><Link href="/costing/calculator"><Button variant="accent">Cost a new product</Button></Link>{access.can('costing', 'edit') && <Button variant="ghost" onClick={newSheet}>Blank sheet</Button>}</div>} />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mb-4 flex flex-wrap items-center gap-2">
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search name, type, product, size" className="w-full sm:w-72" />
        <Select value={brand} onChange={(e) => setBrand(e.target.value)} className="w-32">
          <option value="">All brands</option><option value="MS">MS</option><option value="LU">LU</option><option value="UJ">UJ</option>
        </Select>
        <Select value={filter} onChange={(e) => setFilter(e.target.value as Filter)} className="w-60">
          {filters.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </Select>
      </div>
      {!rows ? <p className="text-sm text-ms-muted">Loading…</p> : rows.length === 0 ? <Notice>No sheets match.</Notice> : (
        <Table head={['Sheet', 'Type / size', 'Product', 'Unit cost', 'Suggested MRP', 'MRP today', 'Margin', 'Status']}>
          {rows.map((r) => (
            <tr key={r.id} className="cursor-pointer hover:bg-ms-surface-2" onClick={() => router.push(`/costing/sheets/${r.id}`)}>
              <td className="max-w-[220px]"><Link href={`/costing/sheets/${r.id}`} className="font-semibold hover:underline">{r.name}</Link>
                <div className="text-xs text-ms-muted">{[r.brand_code, r.price_group === 'alu_framing' ? 'Alu framing ×2.8' : null, r.version > 1 ? `v${r.version}` : null].filter(Boolean).join(' · ')}</div></td>
              <td className="max-w-[200px]"><div>{r.type_label}</div><div className="truncate text-xs text-ms-muted">{r.size_label}</div></td>
              <td className="max-w-[200px]">{r.product_name ? <span className="text-sm">{r.product_name}</span> : r.kind === 'standard' ? <Badge tone="warn">No product</Badge> : <span className="text-xs text-ms-muted">Custom</span>}</td>
              <td className="tabular-nums">{rupees(r.unit_cost)}
                {r.variance != null && Math.abs(Number(r.variance)) > 1 && <div className={`text-xs ${Number(r.variance) > 0 ? 'text-ms-bad' : 'text-ms-ok'}`}>{Number(r.variance) > 0 ? '+' : ''}{rupees(r.variance)}</div>}
                {r.excel_diff != null && Math.abs(Number(r.excel_diff)) > 1 && <div className="text-xs text-ms-warn">Excel {Number(r.excel_diff) > 0 ? '+' : ''}{rupees(r.excel_diff)}</div>}</td>
              <td className="tabular-nums">{rupees(r.suggested_mrp)}</td>
              <td className="tabular-nums">{rupees(r.current_mrp)}</td>
              <td className={`tabular-nums ${r.margin_at_mrp != null && Number(r.margin_at_mrp) < 30 ? 'font-semibold text-ms-bad' : ''}`}>{pct(r.margin_at_mrp)}</td>
              <td><Badge tone={SHEET_TONE[r.status]}>{SHEET_STATUS[r.status]}</Badge></td>
            </tr>
          ))}
        </Table>
      )}
      {count > PAGE && (
        <div className="mt-3 flex items-center gap-2 text-sm">
          <Button size="sm" variant="ghost" disabled={page === 0} onClick={() => setPage(page - 1)}>Previous</Button>
          <span className="text-ms-muted">{page * PAGE + 1}–{Math.min(count, page * PAGE + PAGE)} of {count}</span>
          <Button size="sm" variant="ghost" disabled={(page + 1) * PAGE >= count} onClick={() => setPage(page + 1)}>Next</Button>
        </div>
      )}
    </>
  );
}
