'use client';

// Loyalty and rewards: collaborators by tier, rewards waiting for approval, and (GM / MD) the tiers, points and rewards list.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { Plus, Trash2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { moneyShort, rpcError } from '@/lib/sales';
import { type Tier, TierBadge } from '@/components/sales/Loyalty';

interface Row { id: string; business_12m: number; tier_code: string | null; tier_name: string | null; points: number }
interface Name { id: string; name: string; salutation: string | null; kind: string; owner_name: string | null }

export default function LoyaltyPage() {
  const [rows, setRows] = useState<(Row & Partial<Name>)[] | null>(null);
  const [cfg, setCfg] = useState<{ tiers: Tier[]; rewards: { name: string; points: number }[]; points_per_lakh: string; furnish_alert_days: string } | null>(null);
  const [canEdit, setCanEdit] = useState(false);
  const [msg, setMsg] = useState('');
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const [a, b, s] = await Promise.all([
      supabase.from('collaborator_loyalty_list').select('*').order('business_12m', { ascending: false }).limit(300),
      allPages(() => supabase.from('collaborator_list').select('id, name, salutation, kind, owner_name').order('id')),
      supabase.from('os_settings').select('key, value').in('key', ['loyalty.tiers', 'loyalty.rewards', 'loyalty.points_per_lakh', 'loyalty.furnish_alert_days']),
    ]);
    const names: Record<string, Name> = {};
    for (const n of (b.data as Name[]) || []) names[n.id] = n;
    setRows(((a.data as Row[]) || []).map((r) => ({ ...r, ...names[r.id] })));
    const v: Record<string, unknown> = {};
    for (const x of (s.data as { key: string; value: unknown }[]) || []) v[x.key] = x.value;
    setCfg({ tiers: (v['loyalty.tiers'] as Tier[]) || [], rewards: (v['loyalty.rewards'] as { name: string; points: number }[]) || [],
      points_per_lakh: String(v['loyalty.points_per_lakh'] ?? 10), furnish_alert_days: String(v['loyalty.furnish_alert_days'] ?? 60) });
    const { data: top } = await supabase.rpc('os_is_top_exec');
    setCanEdit(!!top);
  }, []);
  useEffect(() => { load(); }, [load]);

  const save = async () => {
    if (!cfg) return;
    setErr(''); setMsg('');
    const { error } = await supabase.rpc('os_loyalty_settings_save', { p: cfg });
    if (error) return setErr(rpcError(error));
    setMsg('Saved.'); load();
  };
  if (!rows || !cfg) return <p className="text-sm text-ms-muted">Loading…</p>;
  const ranked = rows.filter((r) => r.business_12m > 0 || r.points > 0);

  return (
    <>
      <PageHeader title="Loyalty and rewards" subtitle="Architects, designers, PMCs and builders by the business they brought in the last 12 months (before GST)." />
      <div className="mb-5 flex flex-wrap gap-2">
        {cfg.tiers.map((t) => (
          <div key={t.code} className="rounded-ms border border-ms-line p-3 text-sm">
            <TierBadge code={t.code} name={t.name} /> <b className="ml-1">{rows.filter((r) => r.tier_code === t.code).length}</b>
            <div className="text-xs text-ms-muted">From {moneyShort(t.min)} · {t.perks || '—'}</div>
          </div>
        ))}
      </div>
      <Card title={`Collaborators who brought business (${ranked.length})`} className="mb-5">
        {ranked.length === 0 ? <p className="text-sm text-ms-muted">No orders linked to a collaborator in the last 12 months.</p> : (
          <Table head={['Name', 'Tier', 'Business, 12 months', 'Points', 'Looked after by']}>
            {ranked.map((r) => (
              <tr key={r.id}>
                <td><Link className="font-semibold hover:underline" href={`/sales/collaborators/${r.id}`}>{[r.salutation, r.name].filter(Boolean).join(' ') || '—'}</Link></td>
                <td><TierBadge code={r.tier_code} name={r.tier_name} /></td>
                <td className="text-xs">{moneyShort(r.business_12m)}</td>
                <td className="text-xs">{r.points}</td>
                <td className="text-xs">{r.owner_name || '—'}</td>
              </tr>
            ))}
          </Table>
        )}
      </Card>
      <Card title="Settings" subtitle={canEdit ? 'Only the GM or MD change these' : 'Set by the GM'}>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Points per ₹1 lakh of business"><Input disabled={!canEdit} inputMode="numeric" value={cfg.points_per_lakh} onChange={(e) => setCfg({ ...cfg, points_per_lakh: e.target.value })} /></Field>
          <Field label="Tell the owner this many days before furnishing"><Input disabled={!canEdit} inputMode="numeric" value={cfg.furnish_alert_days} onChange={(e) => setCfg({ ...cfg, furnish_alert_days: e.target.value })} /></Field>
        </div>
        <h4 className="mt-4 text-sm font-semibold">Tiers</h4>
        {cfg.tiers.map((t, i) => (
          <div key={i} className="mt-2 grid gap-2 sm:grid-cols-[1fr_1fr_2fr_auto]">
            <Input disabled={!canEdit} value={t.name} onChange={(e) => setCfg({ ...cfg, tiers: cfg.tiers.map((x, j) => j === i ? { ...x, name: e.target.value } : x) })} />
            <Input disabled={!canEdit} inputMode="numeric" value={String(t.min)} onChange={(e) => setCfg({ ...cfg, tiers: cfg.tiers.map((x, j) => j === i ? { ...x, min: Number(e.target.value) || 0 } : x) })} />
            <Input disabled={!canEdit} value={t.perks || ''} placeholder="Perks" onChange={(e) => setCfg({ ...cfg, tiers: cfg.tiers.map((x, j) => j === i ? { ...x, perks: e.target.value } : x) })} />
            {canEdit && <Button size="sm" variant="ghost" onClick={() => setCfg({ ...cfg, tiers: cfg.tiers.filter((_, j) => j !== i) })}><Trash2 className="h-3.5 w-3.5" /></Button>}
          </div>
        ))}
        {canEdit && <Button size="sm" variant="ghost" className="mt-2" onClick={() => setCfg({ ...cfg, tiers: [...cfg.tiers, { code: '', name: '', min: 0, perks: '' }] })}><Plus className="h-3.5 w-3.5" /> Add tier</Button>}
        <h4 className="mt-4 text-sm font-semibold">Rewards</h4>
        {cfg.rewards.map((r, i) => (
          <div key={i} className="mt-2 grid gap-2 sm:grid-cols-[3fr_1fr_auto]">
            <Input disabled={!canEdit} value={r.name} onChange={(e) => setCfg({ ...cfg, rewards: cfg.rewards.map((x, j) => j === i ? { ...x, name: e.target.value } : x) })} />
            <Input disabled={!canEdit} inputMode="numeric" value={String(r.points)} onChange={(e) => setCfg({ ...cfg, rewards: cfg.rewards.map((x, j) => j === i ? { ...x, points: Number(e.target.value) || 0 } : x) })} />
            {canEdit && <Button size="sm" variant="ghost" onClick={() => setCfg({ ...cfg, rewards: cfg.rewards.filter((_, j) => j !== i) })}><Trash2 className="h-3.5 w-3.5" /></Button>}
          </div>
        ))}
        {canEdit && <Button size="sm" variant="ghost" className="mt-2" onClick={() => setCfg({ ...cfg, rewards: [...cfg.rewards, { name: '', points: 0 }] })}><Plus className="h-3.5 w-3.5" /> Add reward</Button>}
        {msg && <div className="mt-3"><Notice tone="ok">{msg}</Notice></div>}
        {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
        {canEdit && <div className="mt-3"><Button onClick={save}>Save settings</Button></div>}
        {!canEdit && <p className="mt-3 text-xs text-ms-muted"><Badge>View only</Badge></p>}
      </Card>
    </>
  );
}
