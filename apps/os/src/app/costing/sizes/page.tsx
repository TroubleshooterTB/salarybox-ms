'use client';

// Size pricing: every product with an approved cost sheet. Each one needs its size rules checked once (how each
// cost line grows with the size); after that, sales get the price of a new size on the quote at once.

import Link from 'next/link';
import { useEffect, useMemo, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rupees } from '@/lib/costing';
import { rpcError, when } from '@/lib/sales';
import { sizeLine } from '@/lib/sizing';

interface Row {
  sheet_id: string; product_id: string; product_name: string; product_code: string | null; sheet_name: string; type_label: string | null;
  catalogue_mrp: number | null; base_dims: Record<string, number>; checked_at: string | null; checked_by: string | null;
  lines: number; lines_set: number; sizes_made: number; last_used: string | null;
}

export default function SizeRules() {
  const [rows, setRows] = useState<Row[] | null>(null);
  const [q, setQ] = useState('');
  const [show, setShow] = useState<'todo' | 'checked' | 'all'>('todo');
  const [error, setError] = useState('');
  useEffect(() => {
    supabase.rpc('os_size_rule_list').then(({ data, error: e }) => { if (e) setError(rpcError(e)); setRows((data as Row[]) || []); });
  }, []);
  const list = useMemo(() => (rows || []).filter((r) =>
    (show === 'all' || (show === 'checked') === !!r.checked_at) &&
    (!q.trim() || `${r.product_name} ${r.product_code || ''} ${r.type_label || ''}`.toLowerCase().includes(q.trim().toLowerCase()))), [rows, q, show]);
  const checked = (rows || []).filter((r) => r.checked_at).length;

  return (
    <>
      <PageHeader title="Size pricing" subtitle="Set once per product how each cost grows with the size. Once checked, sales get the price of a new size on the quote at once, without waiting for Costing." />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      <div className="mb-5 grid gap-3 sm:grid-cols-3">
        <Stat label="Products with a cost sheet" value={rows ? rows.length : '…'} />
        <Stat label="Size rules checked" value={rows ? checked : '…'} />
        <Stat label="New sizes priced" value={rows ? rows.reduce((a, r) => a + r.sizes_made, 0) : '…'} />
      </div>
      <div className="mb-3 flex flex-wrap gap-2">
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search product" className="max-w-xs" />
        <Select value={show} onChange={(e) => setShow(e.target.value as typeof show)} className="max-w-[12rem]">
          <option value="todo">To check</option><option value="checked">Checked</option><option value="all">All</option>
        </Select>
      </div>
      {rows === null ? <p className="text-sm text-ms-muted">Loading…</p> : (
        <Table head={['Product', 'Catalogue size', 'MRP', 'Rules', 'New sizes', '']}>
          {list.map((r) => (
            <tr key={r.sheet_id}>
              <td><Link href={`/costing/sizes/${r.sheet_id}`} className="font-semibold hover:underline">{r.product_name}</Link>
                <div className="text-xs text-ms-muted">{[r.product_code, r.type_label].filter(Boolean).join(' · ')}</div></td>
              <td className="text-xs">{sizeLine(r.base_dims) || <span className="text-ms-bad">No size</span>}</td>
              <td>{rupees(r.catalogue_mrp)}</td>
              <td>{r.checked_at ? <Badge tone="ok">Checked</Badge> : <Badge tone="warn">{r.lines_set ? `${r.lines_set} of ${r.lines} set` : 'Starting rules'}</Badge>}
                {r.checked_by && <div className="text-xs text-ms-muted">{r.checked_by}</div>}</td>
              <td className="text-xs">{r.sizes_made ? `${r.sizes_made} · last ${when(r.last_used!)}` : '—'}</td>
              <td><Link href={`/costing/sizes/${r.sheet_id}`} className="text-sm font-semibold text-ms-accent hover:underline">{r.checked_at ? 'Open' : 'Check'}</Link></td>
            </tr>
          ))}
        </Table>
      )}
    </>
  );
}
