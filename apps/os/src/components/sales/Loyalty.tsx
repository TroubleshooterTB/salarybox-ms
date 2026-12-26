'use client';

// Collaborator loyalty: tier by business brought in the last 12 months, reward points from fully paid orders,
// rewards asked for by sales and approved by the GM / MD, and the yearly statement.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Award, Gift } from 'lucide-react';
import { Badge, Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, moneyShort, rpcError, when } from '@/lib/sales';

export interface Tier { code: string; name: string; min: number; perks?: string | null }
export interface LoyaltyInfo {
  business_12m: number; business_fy: number; fy_from: string; tier: Tier | null; next_tier: Tier | null; to_next: number | null;
  tier_since: string | null; points: number; held: number; points_per_lakh: number; rewards: { name: string; points: number }[];
  tiers: Tier[]; can_decide: boolean;
  history: { id: string; kind: 'earn' | 'redeem' | 'adjust'; points: number; status: string; reward: string | null; note: string | null;
    order_number: string | null; created_at: string; by_name: string | null; decided_by_name: string | null }[];
}

export const SITE_STAGES: Record<string, string> = {
  design: 'Design', civil: 'Civil work', finishing: 'Finishing', furnishing: 'Furnishing', handed_over: 'Handed over', lost: 'Lost',
};

export const TIER_TONE: Record<string, string> = {
  platinum: 'bg-slate-800 text-white', gold: 'bg-amber-100 text-amber-900 border border-amber-300', silver: 'bg-slate-100 text-slate-700 border border-slate-300',
};
export function TierBadge({ code, name }: { code?: string | null; name?: string | null }) {
  if (!code) return <span className="text-xs text-ms-muted">—</span>;
  return <span className={`inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold ${TIER_TONE[code] || 'bg-ms-surface-2'}`}><Award className="h-3 w-3" />{name || code}</span>;
}

export function LoyaltyCard({ contactId }: { contactId: string }) {
  const [v, setV] = useState<LoyaltyInfo | null>(null);
  const [reward, setReward] = useState('');
  const [note, setNote] = useState('');
  const [adj, setAdj] = useState({ points: '', note: '' });
  const [msg, setMsg] = useState('');
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_collab_loyalty', { p_contact: contactId });
    if (error) return setErr(rpcError(error));
    setV(data as LoyaltyInfo);
  }, [contactId]);
  useEffect(() => { load(); }, [load]);
  if (!v) return err ? <Notice tone="bad">{err}</Notice> : null;

  const act = async (p: PromiseLike<{ error: { message: string } | null }>, ok: string) => {
    setErr(''); setMsg('');
    const { error } = await p;
    if (error) return setErr(rpcError(error));
    setMsg(ok); setReward(''); setNote(''); setAdj({ points: '', note: '' }); load();
  };
  const free = v.points - v.held;
  const pending = v.history.filter((h) => h.kind === 'redeem' && h.status === 'requested');
  const pct = v.next_tier ? Math.min(100, Math.round((v.business_12m / v.next_tier.min) * 100)) : 100;

  return (
    <Card icon={<Award />} title="Loyalty" subtitle="Tier by business brought in the last 12 months (before GST)"
      actions={<Link href={`/sales/collaborators/${contactId}/statement`} className="text-xs font-semibold text-ms-accent hover:underline">Yearly statement</Link>}>
      <div className="flex flex-wrap items-center gap-3">
        <TierBadge code={v.tier?.code} name={v.tier?.name || 'No tier yet'} />
        <span className="text-sm"><b>{moneyShort(v.business_12m)}</b> in 12 months · {moneyShort(v.business_fy)} this year</span>
      </div>
      {v.tier?.perks && <p className="mt-1 text-xs text-ms-muted">Perks: {v.tier.perks}</p>}
      {v.next_tier && (
        <div className="mt-3">
          <div className="h-2 overflow-hidden rounded-full bg-ms-surface-2"><div className="h-full bg-ms-accent" style={{ width: `${pct}%` }} /></div>
          <p className="mt-1 text-xs text-ms-muted">{money(v.to_next)} more business to reach <b>{v.next_tier.name}</b> ({moneyShort(v.next_tier.min)} in 12 months)</p>
        </div>
      )}
      <div className="mt-4 rounded-ms bg-ms-surface-2 p-3">
        <div className="flex flex-wrap items-baseline gap-2"><Gift className="h-4 w-4 text-ms-muted" /><span className="text-lg font-bold">{v.points}</span>
          <span className="text-sm">reward points</span>{v.held > 0 && <span className="text-xs text-ms-warn">({v.held} waiting for approval)</span>}</div>
        <p className="text-xs text-ms-muted">{v.points_per_lakh} points for every ₹1 lakh of business, added when the order is fully paid.</p>
        <div className="mt-2 flex flex-wrap items-end gap-2">
          <Field label="Reward"><Select value={reward} onChange={(e) => setReward(e.target.value)}>
            <option value="">Choose…</option>
            {v.rewards.map((r) => <option key={r.name} value={r.name} disabled={r.points > free}>{r.name} · {r.points} pts</option>)}</Select></Field>
          <Field label="Note"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="When and how it is given" /></Field>
          <Button size="sm" disabled={!reward} onClick={() => act(supabase.rpc('os_loyalty_redeem_request', { p_contact: contactId, p_reward: reward, p_note: note }), 'Asked. The GM or MD approves it.')}>Ask for this reward</Button>
        </div>
      </div>
      {pending.length > 0 && (
        <div className="mt-3 space-y-2">
          {pending.map((h) => (
            <div key={h.id} className="flex flex-wrap items-center gap-2 rounded-ms border border-ms-warn p-2 text-sm">
              <Badge tone="warn">Waiting</Badge><b>{h.reward}</b> · {-h.points} pts · asked by {h.by_name || '—'} {when(h.created_at)}
              {v.can_decide && <>
                <Button size="sm" onClick={() => act(supabase.rpc('os_loyalty_redeem_decide', { p_id: h.id, p_approve: true, p_note: null }), 'Approved.')}>Approve</Button>
                <Button size="sm" variant="ghost" onClick={() => { const n = window.prompt('Why is it declined?'); if (n) act(supabase.rpc('os_loyalty_redeem_decide', { p_id: h.id, p_approve: false, p_note: n }), 'Declined.'); }}>Decline</Button>
              </>}
            </div>
          ))}
        </div>
      )}
      {msg && <div className="mt-3"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mt-3"><Notice tone="bad">{err}</Notice></div>}
      {v.history.length > 0 && (
        <ul className="mt-3 divide-y divide-ms-line/70 text-xs">
          {v.history.slice(0, 8).map((h) => (
            <li key={h.id} className="flex justify-between gap-2 py-1.5">
              <span>{h.kind === 'earn' ? `Order ${h.order_number || ''} fully paid` : h.kind === 'redeem' ? `Reward: ${h.reward}` : `Adjusted: ${h.note}`}
                {h.status === 'declined' && <span className="text-ms-bad"> (declined)</span>}</span>
              <span className={h.points > 0 ? 'font-semibold text-ms-ok' : 'text-ms-muted'}>{h.points > 0 ? '+' : ''}{h.points} · {when(h.created_at, false)}</span>
            </li>
          ))}
        </ul>
      )}
      {v.can_decide && (
        <div className="mt-3 flex flex-wrap items-end gap-2 border-t border-ms-line pt-3">
          <Field label="Add or take away points"><Input type="number" className="w-28" value={adj.points} onChange={(e) => setAdj({ ...adj, points: e.target.value })} /></Field>
          <Field label="Why"><Input value={adj.note} onChange={(e) => setAdj({ ...adj, note: e.target.value })} /></Field>
          <Button size="sm" variant="ghost" onClick={() => act(supabase.rpc('os_loyalty_adjust', { p_contact: contactId, p_points: Number(adj.points), p_note: adj.note }), 'Points changed.')}>Save</Button>
        </div>
      )}
    </Card>
  );
}
