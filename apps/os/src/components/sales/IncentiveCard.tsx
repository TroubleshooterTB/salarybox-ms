'use client';

// "My incentive": this month's target, what has been collected (checked by Accounts), the incentive earned so far,
// and how much more to collect for the next slab.

import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Card } from '@ms/ui/components';
import { IndianRupee } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, moneyShort } from '@/lib/sales';

interface Inc {
  month: string; target: number; collected: number; pending: number; achievement_pct: number | null; rate_pct: number; earned: number;
  next_from_pct: number | null; next_rate_pct: number | null; to_next: number | null; earned_at_next: number | null;
  slabs: { from_pct: number; to_pct: number | null; rate_pct: number }[]; pipeline_this_month: number; pipeline_count: number;
  days_left: number; statement_status: string | null; statement_amount: number | null;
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
  const pct = Math.min(Number(d.achievement_pct || 0), 150);
  const max = Math.max(150, ...d.slabs.map((s) => Number(s.from_pct)));
  return (
    <Card title="My incentive this month" subtitle={`${d.days_left} days left · only payments checked by Accounts count`} icon={<IndianRupee />}
      actions={<Link href="/sales/commission" className="text-xs font-bold text-ms-accent hover:underline">Details</Link>}>
      {d.target <= 0 ? (
        <div className="text-sm">
          <p className="text-ms-muted">No target is set for you this month yet. Your manager sets it in Reports → Sales targets.</p>
          <p className="mt-2">Collected so far: <span className="font-bold">{money(d.collected)}</span></p>
        </div>
      ) : (
        <div className="space-y-3">
          <div className="grid grid-cols-3 gap-3 text-sm">
            <div><div className="text-xs text-ms-muted">Earned so far</div><div className="text-xl font-extrabold text-ms-ok">{money(d.earned)}</div>
              <div className="text-[11px] text-ms-muted">at {d.rate_pct}% of collections</div></div>
            <div><div className="text-xs text-ms-muted">Collected</div><div className="text-xl font-bold">{moneyShort(d.collected)}</div>
              <div className="text-[11px] text-ms-muted">of {moneyShort(d.target)} target · {d.achievement_pct ?? 0}%</div></div>
            <div><div className="text-xs text-ms-muted">Waiting for check</div><div className="text-xl font-bold text-ms-warn">{moneyShort(d.pending)}</div>
              <div className="text-[11px] text-ms-muted">payments Accounts has not checked</div></div>
          </div>
          <div>
            <div className="relative h-3 overflow-hidden rounded-full bg-ms-surface-2">
              <div className="h-full rounded-full bg-ms-accent" style={{ width: `${(pct / max) * 100}%` }} />
              {d.slabs.filter((s) => Number(s.from_pct) > 0).map((s) => (
                <span key={s.from_pct} className="absolute top-0 h-full w-0.5 bg-ms-ink/30" style={{ left: `${(Number(s.from_pct) / max) * 100}%` }} />
              ))}
            </div>
            <div className="relative mt-1 h-4 text-[10px] text-ms-muted">
              {d.slabs.filter((s) => Number(s.from_pct) > 0).map((s) => (
                <span key={s.from_pct} className="absolute -translate-x-1/2" style={{ left: `${(Number(s.from_pct) / max) * 100}%` }}>{Number(s.from_pct)}%</span>
              ))}
            </div>
            <div className="text-[11px] text-ms-muted">Incentive by % of target reached: {d.slabs.map((s) => `${Number(s.from_pct)}%+ → ${Number(s.rate_pct)}%`).join(' · ')}</div>
          </div>
          {d.next_from_pct != null && d.to_next != null ? (
            <p className="rounded-[12px] bg-ms-accent-soft px-3 py-2 text-sm">
              Collect <span className="font-bold">{money(d.to_next)}</span> more to reach {Number(d.next_from_pct)}% of target. Your incentive then becomes
              {' '}<span className="font-bold">{Number(d.next_rate_pct)}%</span>, about <span className="font-bold">{money(d.earned_at_next)}</span>.
            </p>
          ) : <p className="rounded-[12px] bg-ms-ok-soft px-3 py-2 text-sm font-semibold">You are in the top slab. Every rupee collected now earns {d.rate_pct}%.</p>}
          {d.pipeline_count > 0 && (
            <p className="text-xs text-ms-muted">Your forecast for enquiries closing this month: {money(d.pipeline_this_month)} ({d.pipeline_count} enquiries, value × how sure you are).</p>
          )}
        </div>
      )}
    </Card>
  );
}
