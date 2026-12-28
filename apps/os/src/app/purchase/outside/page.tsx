'use client';

// Purchase, job work: every challan for coating, cushions, wood work and other work done by vendors.
// Approve the ones without an agreed rate, see what is late, and what each vendor said by their link.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Select, Stat, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { money } from '@/lib/sales';
import { dueText, shortDate } from '@/lib/purchase';
import { CHALLAN_STATUS, CHALLAN_TONE, VENDOR_STATUS, type Challan, type ChallanStatus } from '@/lib/outside';

const FILTERS: { key: string; label: string; statuses: ChallanStatus[] }[] = [
  { key: 'open', label: 'Open', statuses: ['draft', 'to_approve', 'approved', 'sent', 'partial'] },
  { key: 'to_approve', label: 'Waiting for approval', statuses: ['to_approve'] },
  { key: 'out', label: 'At vendors', statuses: ['sent', 'partial'] },
  { key: 'done', label: 'All back', statuses: ['back'] },
  { key: 'cancelled', label: 'Cancelled', statuses: ['cancelled'] },
];

export default function PurchaseOutside() {
  const [rows, setRows] = useState<Challan[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [filter, setFilter] = useState('open');
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const st = FILTERS.find((f) => f.key === filter)!.statuses;
    const { data } = await allPages(() => supabase.from('job_work_challan_list').select('*').in('status', st).order('created_at', { ascending: false }).order('id'));
    setRows((data as Challan[]) || []);
    setLoaded(true);
  }, [filter]);
  useEffect(() => { load(); }, [load]);

  const s = q.trim().toLowerCase();
  const shown = rows.filter((c) => !s || [c.number, c.vendor_name, c.work_centre_name, c.order_numbers].some((x) => x?.toLowerCase().includes(s)));

  return (
    <>
      <PageHeader title="Job work"
        subtitle="Challans for work done by vendors: coating, cushions, wood work and more. Stores makes them; you approve the ones without an agreed rate or above it, and follow up what is late." />
      <div className="mb-4 grid grid-cols-2 gap-3 sm:grid-cols-4">
        <Stat label="Waiting for approval" value={rows.filter((c) => c.status === 'to_approve').length} />
        <Stat label="At vendors" value={rows.filter((c) => ['sent', 'partial'].includes(c.status)).length} />
        <Stat label="Late" value={rows.filter((c) => c.late).length} />
        <Stat label="Ready to collect" value={rows.filter((c) => c.vendor_status === 'ready' && ['sent', 'partial'].includes(c.status)).length} />
      </div>
      <div className="mb-3 flex flex-wrap gap-2">
        <Select value={filter} onChange={(e) => setFilter(e.target.value)} className="w-56">
          {FILTERS.map((f) => <option key={f.key} value={f.key}>{f.label}</option>)}
        </Select>
        <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search vendor, challan, process or order" className="min-w-0 flex-1" />
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>No challans here.</Notice> : (
        <Table head={['Challan', 'Vendor', 'Work', 'Pieces', 'Back by', 'Vendor says', 'Value', 'Status']}>
            {shown.map((c) => (
              <tr key={c.id}>
                <td><Link href={`/purchase/outside/${c.id}`} className="font-semibold hover:text-ms-accent">{c.number || 'Not numbered'}</Link>
                  {c.order_numbers && <div className="text-xs text-ms-muted">{c.order_numbers}</div>}</td>
                <td>{c.vendor_name}</td>
                <td>{c.work_centre_name}</td>
                <td>{['sent', 'partial'].includes(c.status) ? `${Number(c.pieces_out)} of ${Number(c.pieces)} out` : Number(c.pieces)}</td>
                <td>{c.due_back ? <span className={c.late ? 'font-semibold text-ms-bad' : ''}>{c.late ? dueText(c.due_back) : shortDate(c.due_back)}</span> : '—'}</td>
                <td className="text-sm">{c.vendor_status ? VENDOR_STATUS[c.vendor_status] : '—'}{c.vendor_proposed_date && c.vendor_proposed_date !== c.due_back ? ` · new date ${shortDate(c.vendor_proposed_date)}` : ''}</td>
                <td className="text-right">{c.sees_rates ? money(c.total_value) : '—'}</td>
                <td><Badge tone={c.late ? 'bad' : CHALLAN_TONE[c.status]}>{CHALLAN_STATUS[c.status]}</Badge>
                  {c.sees_rates && c.flags.length > 0 && ['draft', 'to_approve'].includes(c.status) && <div className="mt-1 text-xs text-ms-warn">{c.flags[0]}{c.flags.length > 1 ? ` +${c.flags.length - 1}` : ''}</div>}</td>
              </tr>
            ))}
        </Table>
      )}
    </>
  );
}
