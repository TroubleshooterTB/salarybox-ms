'use client';

// Stores, job work at vendors: every challan that has gone out, when it is due back, and what the vendor says.
// Open one when the work comes back to count it in.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { when } from '@/lib/sales';
import { dueText, shortDate } from '@/lib/purchase';
import { CHALLAN_STATUS, CHALLAN_TONE, VENDOR_STATUS, type Challan } from '@/lib/outside';

export default function AtVendors() {
  const [rows, setRows] = useState<Challan[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');

  const load = useCallback(async () => {
    const { data } = await allPages(() => supabase.from('job_work_challan_list').select('*').in('status', ['sent', 'partial'])
      .order('due_back', { ascending: true, nullsFirst: false }).order('id'));
    setRows((data as Challan[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const s = q.trim().toLowerCase();
  const shown = rows.filter((c) => !s || [c.number, c.vendor_name, c.work_centre_name, c.order_numbers].some((x) => x?.toLowerCase().includes(s)));
  const late = rows.filter((c) => c.late).length;
  const ready = rows.filter((c) => c.vendor_status === 'ready').length;

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/stores/outside" className="text-ms-muted hover:text-ms-ink">← Send for job work</Link></div>
      <PageHeader title="Job work at vendors"
        subtitle="What is out with vendors, when it is due back, and what the vendor last said. When work comes back, open the challan and count it in." />
      <div className="mb-4 grid grid-cols-3 gap-3">
        <Stat label="Late" value={late} />
        <Stat label="Ready to collect" value={ready} />
        <Stat label="Challans out" value={rows.length} />
      </div>
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search vendor, challan, process or order" className="mb-3 w-full" />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>Nothing is out with vendors.</Notice> : (
        <ul className="space-y-2">
          {shown.map((c) => (
            <li key={c.id}>
              <Link href={`/stores/outside/${c.id}`} className="flex items-center justify-between gap-3 rounded-ms border border-ms-line bg-ms-surface p-4 active:bg-ms-bg">
                <div className="min-w-0">
                  <div className="truncate text-base font-bold">{c.vendor_name}</div>
                  <div className="text-xs text-ms-muted">{[c.number, c.work_centre_name, `${Number(c.pieces_out)} of ${Number(c.pieces)} pieces out`, c.order_numbers].filter(Boolean).join(' · ')}</div>
                  {c.vendor_status && (
                    <div className="mt-1 text-xs"><Badge tone={c.vendor_status === 'ready' ? 'ok' : 'neutral'}>{VENDOR_STATUS[c.vendor_status]}</Badge>
                      <span className="ml-2 text-ms-muted">{when(c.vendor_status_at)}{c.vendor_note ? ' · “' + c.vendor_note + '”' : ''}</span></div>
                  )}
                  {c.vendor_proposed_date && c.vendor_proposed_date !== c.due_back && (
                    <div className="mt-1 text-xs text-ms-warn">Vendor says {shortDate(c.vendor_proposed_date)}</div>
                  )}
                </div>
                <div className="shrink-0 text-right">
                  {c.due_back ? <Badge tone={c.late ? 'bad' : 'neutral'}>{c.late ? dueText(c.due_back) : 'Back by ' + shortDate(c.due_back)}</Badge> : null}
                  <div className="mt-1"><Badge tone={CHALLAN_TONE[c.status]}>{CHALLAN_STATUS[c.status]}</Badge></div>
                  <div className="mt-1 text-xs font-semibold text-ms-accent">Count in →</div>
                </div>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
