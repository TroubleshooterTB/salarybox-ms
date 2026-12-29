'use client';

// Vendor scores: how reliably each vendor delivers on time and how much of their work fails the check, over the
// last six months. Vendors below the mark are flagged when someone picks them.

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { pct, type VendorScore } from '@/lib/outside';

export default function VendorScores() {
  const [rows, setRows] = useState<VendorScore[]>([]);
  const [mark, setMark] = useState<{ onTime: number; rejected: number }>({ onTime: 80, rejected: 5 });
  const [loaded, setLoaded] = useState(false);
  const [q, setQ] = useState('');

  useEffect(() => {
    (async () => {
      const [s, o] = await Promise.all([
        allPages(() => supabase.from('vendor_scorecard').select('*').order('vendor_name').order('vendor_id')),
        supabase.from('os_settings').select('key, value').in('key', ['jobwork.score_min_on_time', 'jobwork.score_max_rejected']),
      ]);
      setRows(((s.data as VendorScore[]) || []).filter((r) => Number(r.delivery_lines) > 0 || Number(r.outside_returns) > 0 || r.open_late > 0));
      const v = Object.fromEntries(((o.data as { key: string; value: unknown }[]) || []).map((x) => [x.key, Number(x.value)]));
      setMark({ onTime: v['jobwork.score_min_on_time'] || 80, rejected: v['jobwork.score_max_rejected'] || 5 });
      setLoaded(true);
    })();
  }, []);

  const s = q.trim().toLowerCase();
  const shown = rows.filter((r) => !s || r.vendor_name.toLowerCase().includes(s))
    .sort((a, b) => Number(b.flagged) - Number(a.flagged) || a.vendor_name.localeCompare(b.vendor_name));
  const low = (n: number | null, min: number) => n != null && Number(n) < min;
  const high = (n: number | null, max: number) => n != null && Number(n) > max;

  return (
    <>
      <PageHeader title="Vendor scores"
        subtitle={`Last six months. A vendor is flagged below ${mark.onTime}% on time or above ${mark.rejected}% rejected, for deliveries or for job work.`} />
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search vendor" className="mb-3 w-full" />
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>No deliveries or job work in the last six months yet.</Notice> : (
        <Table head={['Vendor', 'Deliveries', 'On time', 'Rejected', 'Job work', 'On time', 'Rejected', 'Avg days late', 'Late now', '']}>
            {shown.map((r) => (
              <tr key={r.vendor_id}>
                <td><Link href={`/purchase/vendors?open=${r.vendor_id}`} className="font-semibold hover:text-ms-accent">{r.vendor_name}</Link></td>
                <td className="text-right">{r.delivery_lines}</td>
                <td className={`text-right ${low(r.delivery_on_time_pct, mark.onTime) ? 'font-semibold text-ms-bad' : ''}`}>{pct(r.delivery_on_time_pct)}</td>
                <td className={`text-right ${high(r.delivery_rejected_pct, mark.rejected) ? 'font-semibold text-ms-bad' : ''}`}>{pct(r.delivery_rejected_pct)}</td>
                <td className="text-right">{r.outside_returns}</td>
                <td className={`text-right ${low(r.outside_on_time_pct, mark.onTime) ? 'font-semibold text-ms-bad' : ''}`}>{pct(r.outside_on_time_pct)}</td>
                <td className={`text-right ${high(r.outside_rejected_pct, mark.rejected) ? 'font-semibold text-ms-bad' : ''}`}>{pct(r.outside_rejected_pct)}</td>
                <td className="text-right">{r.avg_days_late == null ? '—' : Number(r.avg_days_late).toFixed(1)}</td>
                <td className="text-right">{r.open_late || '—'}</td>
                <td>{r.flagged ? <Badge tone="bad">Below the mark</Badge> : <Badge tone="ok">Fine</Badge>}</td>
              </tr>
            ))}
        </Table>
      )}
    </>
  );
}
