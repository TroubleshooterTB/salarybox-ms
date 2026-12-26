'use client';

// Cutting plans: pick the orders to cut, and the system lays every aluminium / steel piece onto bars with the least
// waste, using kept offcuts first. Also the offcut rack and each profile's bar length and weight per metre.
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { Scissors } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';

interface Plan { id: string; number: string; status: string; created_at: string; cut_at: string | null; orders: string | null; new_bars: number; waste_pct: number | null; issues: number }
interface Ord { order_id: string; number: string | null; mo: string | null; client: string | null; deliver_by: string | null; lines: number; with_cut_list: number; in_plan: boolean }
interface Profile { id: string; code: string | null; name: string; bar_length_mm: number | null; kg_per_m: number | null; offcuts: number; in_cut_lists: number }
interface Profiles { can_edit: boolean; can_run: boolean; bar_length_mm: number; kerf_mm: number; end_trim_mm: number; min_offcut_mm: number; profiles: Profile[] }
interface Offcut { id: string; material_id: string; material: string; length_mm: number; place: string | null; created_at: string; reserved: string | null }
const STATUS: Record<string, { l: string; t: 'ok' | 'warn' | 'neutral' }> = { draft: { l: 'To cut', t: 'warn' }, cut: { l: 'Cut', t: 'ok' }, cancelled: { l: 'Cancelled', t: 'neutral' } };

export default function Cutting() {
  const router = useRouter();
  const [tab, setTab] = useState<'plans' | 'new' | 'offcuts' | 'profiles'>('plans');
  const [plans, setPlans] = useState<Plan[]>([]);
  const [orders, setOrders] = useState<Ord[]>([]);
  const [prof, setProf] = useState<Profiles | null>(null);
  const [offcuts, setOffcuts] = useState<Offcut[]>([]);
  const [pick, setPick] = useState<string[]>([]);
  const [q, setQ] = useState('');
  const [off, setOff] = useState({ material: '', length: '', qty: '1', place: '' });
  const [edit, setEdit] = useState<Record<string, { bar: string; kg: string }>>({});
  const [err, setErr] = useState('');
  const [msg, setMsg] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b, c, d] = await Promise.all([supabase.rpc('os_cut_plans'), supabase.rpc('os_cut_orders'), supabase.rpc('os_cut_profiles'), supabase.rpc('os_cut_offcuts', { p_material: null })]);
    const e = a.error || b.error || c.error || d.error;
    if (e) return setErr(rpcError(e));
    setPlans(a.data as Plan[]); setOrders(b.data as Ord[]); setProf(c.data as Profiles); setOffcuts(d.data as Offcut[]);
  }, []);
  useEffect(() => { load(); }, [load]);
  const shownOrders = useMemo(() => orders.filter((o) => !q || `${o.number} ${o.mo} ${o.client}`.toLowerCase().includes(q.toLowerCase())), [orders, q]);
  const shownProfiles = useMemo(() => (prof?.profiles || []).filter((p) => !q || `${p.code} ${p.name}`.toLowerCase().includes(q.toLowerCase())), [prof, q]);
  if (err && !prof) return <Notice tone="bad">{err}</Notice>;
  if (!prof) return <p className="text-sm text-ms-muted">Loading…</p>;

  const act = async (p: PromiseLike<{ error: { message: string } | null }>, ok: string) => {
    setErr(''); setMsg('');
    const { error } = await p;
    if (error) return setErr(rpcError(error));
    setMsg(ok); load();
  };
  const make = async () => {
    setErr(''); setBusy(true);
    const { data, error } = await supabase.rpc('os_cut_plan_make', { p_orders: pick, p_note: null });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    router.push(`/production/cutting/${data}`);
  };
  const tabs = [['plans', 'Cutting plans'], ['new', 'New plan'], ['offcuts', `Offcut rack (${offcuts.length})`], ['profiles', 'Profiles']] as const;

  return (
    <>
      <PageHeader title="Cutting plans" subtitle={`Aluminium and steel pieces laid onto bars with the least waste. Saw cut ${prof.kerf_mm} mm, ${prof.end_trim_mm} mm trimmed off new bars, leftovers of ${prof.min_offcut_mm} mm or more kept.`}
        actions={<Link href="/production/cut-lists"><Button size="sm" variant="ghost">Cut lists</Button></Link>} />
      {msg && <div className="mb-3"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}
      <div className="mb-4 flex flex-wrap gap-2">
        {tabs.map(([k, l]) => <button key={k} onClick={() => { setTab(k); setQ(''); }} className={`rounded-full border px-3 py-1 text-xs ${tab === k ? 'border-ms-ink bg-ms-ink text-white' : 'border-ms-line hover:bg-ms-surface-2'}`}>{l}</button>)}
      </div>

      {tab === 'plans' && (
        plans.length === 0 ? <p className="text-sm text-ms-muted">No cutting plans yet. Add cut lists to products, then make a new plan.</p> : (
          <div className="overflow-x-auto rounded-ms border border-ms-line"><table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr><th className="p-2">Plan</th><th className="p-2">Orders</th><th className="p-2 text-right">New bars</th><th className="p-2 text-right">Waste</th><th className="p-2">Status</th></tr></thead>
            <tbody>{plans.map((p) => (
              <tr key={p.id} className="border-t border-ms-line/70">
                <td className="p-2 text-xs"><Link className="font-medium text-ms-accent hover:underline" href={`/production/cutting/${p.id}`}>{p.number}</Link><div className="text-ms-muted">{when(p.created_at)}</div></td>
                <td className="p-2 text-xs">{p.orders || '—'}{p.issues > 0 && <div className="text-ms-warn">{p.issues} item{p.issues === 1 ? '' : 's'} to check</div>}</td>
                <td className="p-2 text-right text-xs">{p.new_bars}</td>
                <td className="p-2 text-right text-xs">{p.waste_pct ?? '—'}%</td>
                <td className="p-2 text-xs"><Badge tone={STATUS[p.status]?.t || 'neutral'}>{STATUS[p.status]?.l || p.status}</Badge></td>
              </tr>))}</tbody>
          </table></div>
        )
      )}

      {tab === 'new' && (
        <Card title="Pick the orders to cut together" subtitle="Cutting several orders together leaves less waste."
          actions={prof.can_run ? <Button size="sm" disabled={!pick.length || busy} onClick={make}><Scissors className="h-3.5 w-3.5" /> {busy ? 'Working it out…' : `Make the plan (${pick.length})`}</Button> : undefined}>
          <Input className="mb-3" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search order, MO or client" />
          <ul className="max-h-[28rem] divide-y divide-ms-line/60 overflow-y-auto text-sm">
            {shownOrders.map((o) => (
              <li key={o.order_id} className="flex items-center gap-3 py-1.5">
                <input type="checkbox" checked={pick.includes(o.order_id)} onChange={(e) => setPick(e.target.checked ? [...pick, o.order_id] : pick.filter((x) => x !== o.order_id))} />
                <span className="min-w-0 flex-1"><b>{o.mo || o.number || 'Order'}</b> · {o.client || '—'}
                  <span className="text-xs text-ms-muted">{o.deliver_by ? ` · by ${when(o.deliver_by, false)}` : ''}</span></span>
                <Badge tone={o.with_cut_list === o.lines ? 'ok' : o.with_cut_list ? 'warn' : 'neutral'}>{o.with_cut_list} of {o.lines} items have cut lists</Badge>
                {o.in_plan && <Badge tone="neutral">in a plan</Badge>}
              </li>
            ))}
            {!shownOrders.length && <li className="py-3 text-ms-muted">No open orders.</li>}
          </ul>
        </Card>
      )}

      {tab === 'offcuts' && (
        <div className="space-y-4">
          {prof.can_run && (
            <Card title="Put an offcut on the rack">
              <div className="flex flex-wrap items-end gap-2">
                <div className="min-w-64 flex-1"><Field label="Profile"><Select value={off.material} onChange={(e) => setOff({ ...off, material: e.target.value })}>
                  <option value="">Pick…</option>{prof.profiles.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}</Select></Field></div>
                <Field label="Length (mm)"><Input inputMode="numeric" className="w-28" value={off.length} onChange={(e) => setOff({ ...off, length: e.target.value })} /></Field>
                <Field label="How many"><Input inputMode="numeric" className="w-20" value={off.qty} onChange={(e) => setOff({ ...off, qty: e.target.value })} /></Field>
                <Field label="Where (optional)"><Input className="w-32" value={off.place} onChange={(e) => setOff({ ...off, place: e.target.value })} placeholder="Rack A" /></Field>
                <Button size="sm" onClick={() => act(supabase.rpc('os_cut_offcut_save', { p_material: off.material, p_length_mm: Number(off.length), p_qty: Number(off.qty) || 1, p_place: off.place }), 'Added to the rack.')}>Add</Button>
              </div>
            </Card>
          )}
          <div className="overflow-x-auto rounded-ms border border-ms-line"><table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr><th className="p-2">Profile</th><th className="p-2 text-right">Length</th><th className="p-2">Where</th><th className="p-2" /></tr></thead>
            <tbody>{offcuts.map((o) => (
              <tr key={o.id} className="border-t border-ms-line/70">
                <td className="p-2 text-xs">{o.material}<div className="text-ms-muted">{when(o.created_at, false)}</div></td>
                <td className="p-2 text-right text-xs font-medium">{o.length_mm} mm</td>
                <td className="p-2 text-xs">{o.place || '—'}{o.reserved && <div className="text-ms-warn">in {o.reserved}</div>}</td>
                <td className="p-2 text-xs">{prof.can_run && !o.reserved && <button className="text-ms-muted hover:underline" onClick={() => act(supabase.rpc('os_cut_offcut_scrap', { p_offcut: o.id }), 'Marked as scrap.')}>Scrap</button>}</td>
              </tr>))}
              {!offcuts.length && <tr><td colSpan={4} className="p-4 text-center text-sm text-ms-muted">The rack is empty.</td></tr>}</tbody>
          </table></div>
        </div>
      )}

      {tab === 'profiles' && (
        <Card title="Profiles" subtitle={`Bar length (default ${prof.bar_length_mm} mm) and weight per metre, so the plan can say how many kg to issue.`}>
          <Input className="mb-3" value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search a profile" />
          <div className="max-h-[32rem] overflow-y-auto"><table className="w-full text-sm">
            <thead className="sticky top-0 bg-ms-surface-2 text-left text-xs text-ms-muted"><tr><th className="p-2">Profile</th><th className="p-2">Bar length (mm)</th><th className="p-2">kg per metre</th><th className="p-2 text-right">Used in cut lists</th><th className="p-2" /></tr></thead>
            <tbody>{shownProfiles.map((p) => {
              const e = edit[p.id];
              return (
                <tr key={p.id} className="border-t border-ms-line/70">
                  <td className="p-2 text-xs">{p.name}{p.code && <span className="text-ms-muted"> · {p.code}</span>}</td>
                  <td className="p-2 text-xs">{e ? <Input className="w-24" inputMode="numeric" value={e.bar} onChange={(x) => setEdit({ ...edit, [p.id]: { ...e, bar: x.target.value } })} placeholder={String(prof.bar_length_mm)} /> : (p.bar_length_mm || <span className="text-ms-muted">{prof.bar_length_mm}</span>)}</td>
                  <td className="p-2 text-xs">{e ? <Input className="w-24" inputMode="decimal" value={e.kg} onChange={(x) => setEdit({ ...edit, [p.id]: { ...e, kg: x.target.value } })} /> : (p.kg_per_m ?? <span className="text-ms-muted">—</span>)}</td>
                  <td className="p-2 text-right text-xs">{p.in_cut_lists}</td>
                  <td className="p-2 text-xs">{prof.can_edit && (e
                    ? <><button className="text-ms-accent hover:underline" onClick={() => { act(supabase.rpc('os_cut_profile_save', { p_material: p.id, p_bar_length_mm: e.bar ? Number(e.bar) : null, p_kg_per_m: e.kg ? Number(e.kg) : null }), 'Saved.'); const n = { ...edit }; delete n[p.id]; setEdit(n); }}>Save</button>
                      <button className="ml-2 text-ms-muted hover:underline" onClick={() => { const n = { ...edit }; delete n[p.id]; setEdit(n); }}>Cancel</button></>
                    : <button className="text-ms-accent hover:underline" onClick={() => setEdit({ ...edit, [p.id]: { bar: p.bar_length_mm ? String(p.bar_length_mm) : '', kg: p.kg_per_m ? String(p.kg_per_m) : '' } })}>Edit</button>)}</td>
                </tr>
              );
            })}</tbody>
          </table></div>
        </Card>
      )}
    </>
  );
}
