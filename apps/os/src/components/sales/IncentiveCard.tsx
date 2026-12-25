'use client';

// "My incentive": this month's target, net sales booked (before GST, without delivery lines), the incentive earned so far
// by the GM's plan (₹ per ₹10 lakh by % of target reached) and how much more to sell for the next level.

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Card } from '@ms/ui/components';
import { IndianRupee } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort } from '@/lib/sales';

interface Level { min: number; per_amount: number }
export interface Inc {
  month: string; target: number; net: number; counted: number; achievement_pct: number; per_amount: number; per: number;
  base: number; above: number; minimum: number; earned: number; paid_share: number;
  team: { target: number; counted: number; pct: number; bonus: number } | null;
  next_min: number | null; next_per_amount: number | null; next_lump: number | null; next_above: number | null;
  to_next: number | null; earned_at_next: number | null;
  levels: Level[]; minimum_rule: { min: number; amount: number } | null; above_target_per_amount: number | null;
  below_floor_share_pct: number | null; pay_when_paid: boolean;
  pipeline_this_month: number; pipeline_count: number; days_left: number;
  statement_status: string | null; statement_amount: number | null; statement_released: number | null;
}

export const perLabel = (per: number) => (per >= 100000 ? `₹${per / 100000} lakh` : money(per));

export function planLine(d: Pick<Inc, 'levels' | 'minimum_rule' | 'above_target_per_amount' | 'per'>) {
  const parts = [...d.levels].sort((a, b) => b.min - a.min).map((l) => `${l.min}%+ → ${money(l.per_amount)}`);
  if (d.minimum_rule) parts.push(`${d.minimum_rule.min}%+ → ${money(d.minimum_rule.amount)} once`);
  let s = `Per ${perLabel(d.per)} of net sales: ${parts.join(' · ')}`;
  if (d.above_target_per_amount) s += ` · above target ${money(d.above_target_per_amount)}`;
  return s;
}

export default function IncentiveCard({ userId }: { userId?: string }) {
  const [d, setD] = useState<Inc | null>(null);
  const [err, setErr] = useState('');
  useEffect(() => {
    supabase.rpc('os_my_incentive', { p_month: null, p_user: userId || null }).then(({ data, error }) => {
      if (error) setErr(error.message); else setD(data as Inc);
    });
  }, [userId]);
  if (err || !d) return null;
  const marks = [...d.levels.map((l) => Number(l.min)), ...(d.minimum_rule ? [Number(d.minimum_rule.min)] : []), 100];
  const max = 130;
  const pct = Math.min(Number(d.achievement_pct || 0), max);
  return (
    <Card title="My incentive this month" subtitle={`${d.days_left} days left · net sales booked, before GST and without delivery`} icon={<IndianRupee />}
      actions={<Link href="/sales/commission" className="text-xs font-bold text-ms-accent hover:underline">Details</Link>}>
      {d.target <= 0 ? (
        <div className="text-sm">
          <p className="text-ms-muted">No target is set for you this month yet. Your manager sets it in Reports → Sales targets.</p>
          <p className="mt-2">Net sales so far: <span className="font-bold">{money(d.counted)}</span></p>
        </div>
      ) : (
        <div className="space-y-3">
          <div className="grid grid-cols-3 gap-3 text-sm">
            <div><div className="text-xs text-ms-muted">Earned so far</div><div className="text-xl font-extrabold text-ms-ok">{money(d.earned)}</div>
              <div className="text-[11px] text-ms-muted">{d.per_amount ? `${money(d.per_amount)} per ${perLabel(d.per)}` : d.minimum ? 'minimum incentive' : 'not at the first level yet'}{d.above ? ` + ${money(d.above)} above target` : ''}</div></div>
            <div><div className="text-xs text-ms-muted">Net sales</div><div className="text-xl font-bold">{moneyShort(d.counted)}</div>
              <div className="text-[11px] text-ms-muted">of {moneyShort(d.target)} target · {Number(d.achievement_pct)}%</div></div>
            <div><div className="text-xs text-ms-muted">Paid out when</div><div className="text-xl font-bold">{Math.round(Number(d.paid_share) * 100)}%</div>
              <div className="text-[11px] text-ms-muted">{d.pay_when_paid ? 'of those orders the customers have paid' : 'paid in full after approval'}</div></div>
          </div>
          <div>
            <div className="relative h-3 overflow-hidden rounded-full bg-ms-surface-2">
              <div className="h-full rounded-full bg-ms-accent" style={{ width: `${(pct / max) * 100}%` }} />
              {marks.map((m) => <span key={m} className="absolute top-0 h-full w-0.5 bg-ms-ink/30" style={{ left: `${(m / max) * 100}%` }} />)}
            </div>
            <div className="relative mt-1 h-4 text-[10px] text-ms-muted">
              {marks.map((m) => <span key={m} className="absolute -translate-x-1/2" style={{ left: `${(m / max) * 100}%` }}>{m}%</span>)}
            </div>
            <div className="text-[11px] text-ms-muted">{planLine(d)}</div>
          </div>
          {d.next_min != null && d.to_next != null ? (
            <p className="rounded-[12px] bg-ms-accent-soft px-3 py-2 text-sm">
              Sell <span className="font-bold">{money(d.to_next)}</span> more to reach {Number(d.next_min)}% of target.
              {d.next_lump != null ? <> You then get the minimum incentive of <span className="font-bold">{money(d.next_lump)}</span>.</>
                : d.next_above != null ? <> Everything above target then earns <span className="font-bold">{money(d.next_above)}</span> per {perLabel(d.per)}.</>
                : <> Your incentive then becomes <span className="font-bold">{money(d.next_per_amount)}</span> per {perLabel(d.per)}, about <span className="font-bold">{money(d.earned_at_next)}</span>.</>}
            </p>
          ) : <p className="rounded-[12px] bg-ms-ok-soft px-3 py-2 text-sm font-semibold">Above target. Every {perLabel(d.per)} more earns {money(d.above_target_per_amount || d.per_amount)}.</p>}
          {d.team && (
            <p className="text-sm">Team: <span className="font-bold">{moneyShort(d.team.counted)}</span> of {moneyShort(d.team.target)} ({d.team.pct}%)
              {Number(d.team.bonus) > 0 ? <> · team bonus <span className="font-bold text-ms-ok">{money(d.team.bonus)}</span></> : null}</p>
          )}
          {d.below_floor_share_pct != null && Number(d.below_floor_share_pct) < 100 && (
            <p className="text-[11px] text-ms-muted">Orders that needed the GM&apos;s pricing approval count at {Number(d.below_floor_share_pct)}%. Reach 90% over the quarter and earlier months are topped up.</p>
          )}
          {d.pipeline_count > 0 && (
            <p className="text-xs text-ms-muted">Your forecast for enquiries closing this month: {money(d.pipeline_this_month)} ({d.pipeline_count} enquiries, value × how sure you are).</p>
          )}
        </div>
      )}
    </Card>
  );
}
