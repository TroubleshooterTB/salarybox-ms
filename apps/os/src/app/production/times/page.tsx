'use client';

// Standard times: minutes per piece for each work centre and product type, as set, and as the floor's start/finish
// records show over the last months (the middle value, so one odd job does not skew it). Apply a learned time with one
// tap; the daily plan and promised dates then use it. Where nothing is set by hand, the learned time is used already.
import { useEffect, useState } from 'react';
import { Badge, Button, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

interface Row { centre_id: string; centre: string; category_id: string | null; category: string | null; jobs: number; learned: number; low: number; high: number; set: number | null; in_use: number; suggest: boolean }
interface Data { days: number; min_jobs: number; change_pct: number; can_edit: boolean; rows: Row[]; centres: { id: string; name: string; set: number | null }[] }

export default function Times() {
  const [days, setDays] = useState(180);
  const [d, setD] = useState<Data | null>(null);
  const [only, setOnly] = useState(false);
  const [err, setErr] = useState('');
  const [msg, setMsg] = useState('');
  const load = (n = days) => supabase.rpc('os_learned_times', { p_days: n }).then(({ data, error }) => { if (error) setErr(rpcError(error)); else setD(data as Data); });
  useEffect(() => { load(days); }, [days]); // eslint-disable-line react-hooks/exhaustive-deps
  if (err && !d) return <Notice tone="bad">{err}</Notice>;
  if (!d) return <p className="text-sm text-ms-muted">Loading…</p>;
  const apply = async (r: Row, minutes: number | null) => {
    setErr(''); setMsg('');
    const { error } = await supabase.rpc('os_centre_time_save', { p_centre: r.centre_id, p_category: r.category_id, p_minutes: minutes, p_note: minutes ? `Learned from ${r.jobs} jobs` : null });
    if (error) return setErr(rpcError(error));
    setMsg(minutes ? `${r.centre}${r.category ? ` · ${r.category}` : ''}: set to ${minutes} min per piece.` : 'Set time removed; the learned time is used.'); load();
  };
  const rows = d.rows.filter((r) => !only || r.suggest);
  const unrecorded = d.centres.filter((c) => !d.rows.some((r) => r.centre_id === c.id));

  return (
    <>
      <PageHeader title="Standard times" subtitle={`Minutes per piece, learned from the floor's start and finish records. A learned time is suggested after ${d.min_jobs} jobs when it is more than ${d.change_pct}% away from the set time.`}
        actions={<Select value={days} onChange={(e) => setDays(Number(e.target.value))}><option value={90}>Last 90 days</option><option value={180}>Last 180 days</option><option value={365}>Last year</option></Select>} />
      {msg && <div className="mb-3"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      {d.rows.length === 0 ? (
        <Notice tone="neutral">No jobs recorded yet. Once workers start and finish jobs on the floor tablets, the usual time per piece appears here for each work centre.</Notice>
      ) : (
        <>
          <label className="mb-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={only} onChange={(e) => setOnly(e.target.checked)} /> Only times to review</label>
          <div className="overflow-x-auto rounded-ms border border-ms-line"><table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr>
              <th className="p-2">Work centre</th><th className="p-2">Product type</th><th className="p-2 text-right">Jobs</th><th className="p-2 text-right">Learned</th><th className="p-2">Usual range</th><th className="p-2 text-right">Set</th><th className="p-2 text-right">Plan uses</th><th className="p-2" /></tr></thead>
            <tbody>{rows.map((r) => (
              <tr key={`${r.centre_id}-${r.category_id}`} className={`border-t border-ms-line/70 ${r.category_id ? '' : 'bg-ms-surface-2/40'}`}>
                <td className="p-2 text-xs font-medium">{r.centre}</td>
                <td className="p-2 text-xs">{r.category || <span className="text-ms-muted">All products</span>}</td>
                <td className="p-2 text-right text-xs">{r.jobs}</td>
                <td className="p-2 text-right text-xs font-semibold">{r.learned} min</td>
                <td className="p-2 text-xs text-ms-muted">{r.low}–{r.high} min</td>
                <td className="p-2 text-right text-xs">{r.set != null ? `${Number(r.set)} min` : '—'}</td>
                <td className="p-2 text-right text-xs">{Number(r.in_use)} min</td>
                <td className="whitespace-nowrap p-2 text-xs">
                  {r.suggest && <Badge tone="warn">{r.set == null ? 'Not set' : `${Math.round(((r.learned - r.set) / r.set) * 100)}%`}</Badge>}
                  {d.can_edit && r.jobs >= d.min_jobs && Number(r.set) !== r.learned && <Button size="sm" variant="ghost" onClick={() => apply(r, r.learned)}>Use {r.learned}</Button>}
                  {d.can_edit && r.set != null && <button className="ml-1 text-ms-muted hover:underline" onClick={() => apply(r, null)}>Clear</button>}
                </td>
              </tr>))}</tbody>
          </table></div>
          {unrecorded.length > 0 && <p className="mt-3 text-xs text-ms-muted">No jobs recorded yet at: {unrecorded.map((c) => c.name).join(', ')}.</p>}
        </>
      )}
    </>
  );
}
