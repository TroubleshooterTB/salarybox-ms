'use client';

// Stock counts: differences above the limit wait here for the Purchase Manager. A full count of one place (for
// example at year end) is started here too.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { COUNT_STATUS, COUNT_TONE, PLACE_KIND, shortDate, type CountStatus, type Location, type StockCount } from '@/lib/purchase';

const TABS: { key: CountStatus | 'all'; label: string }[] = [
  { key: 'to_approve', label: 'To approve' }, { key: 'open', label: 'Being counted' }, { key: 'done', label: 'Done' }, { key: 'all', label: 'All' },
];

export default function Counts() {
  const access = useWorkspaceAccess();
  const canApprove = access.can('inventory', 'approve');
  const [rows, setRows] = useState<StockCount[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<CountStatus | 'all'>('to_approve');
  const [starting, setStarting] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('stock_count_list').select('*').neq('status', 'cancelled').order('count_date', { ascending: false }).limit(200);
    setRows((data as StockCount[]) || []);
    setLoaded(true);
  }, []);
  useEffect(() => { load(); }, [load]);

  const shown = rows.filter((r) => tab === 'all' || r.status === tab);
  const seesValue = rows.some((r) => r.diff_value != null);
  return (
    <>
      <PageHeader title="Stock counts" subtitle="Stores counts a few items every day. Differences within ₹5,000 and 5% are corrected at once; bigger ones wait here for you to accept or send back for a count again."
        actions={canApprove ? <Button variant="ghost" onClick={() => setStarting((s) => !s)}>{starting ? 'Close' : 'Count a whole place'}</Button> : undefined} />
      {starting && <StartFull />}
      <div className="mb-3 flex flex-wrap gap-2">
        {TABS.map((t) => (
          <button key={t.key} onClick={() => setTab(t.key)} className={`rounded-ms border px-3 py-1.5 text-sm font-semibold ${tab === t.key ? 'border-ms-ink bg-ms-ink text-ms-bg' : 'border-ms-line text-ms-muted'}`}>
            {t.label}{t.key !== 'all' ? ` (${rows.filter((r) => r.status === t.key).length})` : ''}
          </button>
        ))}
      </div>
      {!loaded ? <p className="text-sm text-ms-muted">Loading…</p> : shown.length === 0 ? <Notice>Nothing here.</Notice> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line bg-ms-surface">
          <table className="w-full text-sm">
            <thead className="border-b border-ms-line text-left text-xs uppercase tracking-wide text-ms-muted">
              <tr><th className="px-3 py-2">Count</th><th className="px-3 py-2">Place</th><th className="px-3 py-2">Date</th><th className="px-3 py-2 text-right">Lines</th>
                <th className="px-3 py-2">Status</th>{seesValue && <th className="px-3 py-2 text-right">Difference</th>}</tr>
            </thead>
            <tbody className="divide-y divide-ms-line">
              {shown.map((r) => (
                <tr key={r.id} className="hover:bg-ms-bg">
                  <td className="px-3 py-2"><Link href={`/purchase/counts/${r.id}`} className="font-semibold hover:text-ms-accent">{r.number}</Link>
                    <div className="text-xs text-ms-muted">{r.kind === 'full' ? 'Whole place' : 'Daily'}{r.submitted_by_name ? ` · by ${r.submitted_by_name}` : ''}</div></td>
                  <td className="px-3 py-2">{r.location_name}</td>
                  <td className="px-3 py-2">{shortDate(r.count_date)}</td>
                  <td className="px-3 py-2 text-right">{r.line_count}{r.to_approve ? <div className="text-xs text-ms-warn">{r.to_approve} to approve</div> : null}</td>
                  <td className="px-3 py-2"><Badge tone={COUNT_TONE[r.status]}>{COUNT_STATUS[r.status]}</Badge></td>
                  {seesValue && <td className={`px-3 py-2 text-right ${Number(r.diff_value) < 0 ? 'text-ms-bad' : ''}`}>{r.diff_value != null && Number(r.diff_value) !== 0 ? money(Number(r.diff_value)) : '—'}</td>}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}

function StartFull() {
  const router = useRouter();
  const [places, setPlaces] = useState<Location[]>([]);
  const [loc, setLoc] = useState('');
  const [note, setNote] = useState('');
  const [error, setError] = useState('');
  useEffect(() => {
    supabase.from('stock_location_list').select('*').eq('is_active', true).in('kind', ['store', 'fg', 'showroom', 'partner', 'qc', 'wip']).order('sort')
      .then(({ data }) => setPlaces((data as Location[]) || []));
  }, []);
  const go = async () => {
    setError('');
    const { data, error: e } = await supabase.rpc('os_count_full', { p_location: loc, p_note: note || null });
    if (e) setError(rpcError(e)); else router.push(`/purchase/counts/${data}`);
  };
  return (
    <Card title="Count a whole place" className="mb-4">
      <p className="mb-3 text-sm text-ms-muted">Every item and batch in the place goes on one list for stores to count, for example at year end. It appears on their “Today's count” screen.</p>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="Place"><Select value={loc} onChange={(e) => setLoc(e.target.value)}><option value="">Pick a place</option>
          {places.map((p) => <option key={p.id} value={p.id}>{p.name} · {PLACE_KIND[p.kind] || p.kind}</option>)}</Select></Field>
        <Field label="Note (optional)"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Year-end count, March 2027" /></Field>
      </div>
      {error && <div className="mt-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-3"><Button onClick={go} disabled={!loc}>Start the count</Button></div>
    </Card>
  );
}
