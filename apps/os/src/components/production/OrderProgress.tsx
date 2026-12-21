'use client';

// For one order: each item's making steps in order, where each stands and who is on it now.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { shortDate } from '@/lib/purchase';
import { pcs, STEP_STATUS, STEP_TONE, type StepProgress } from '@/lib/floor';

export default function OrderProgress({ orderId, linkCards }: { orderId: string; linkCards?: boolean }) {
  const [rows, setRows] = useState<StepProgress[] | null>(null);
  useEffect(() => {
    supabase.from('order_step_progress').select('*').eq('order_id', orderId).order('line_sort').order('seq')
      .then(({ data }) => setRows((data as StepProgress[]) || []));
  }, [orderId]);
  if (!rows || rows.length === 0) return null;
  const lines = [...new Map(rows.map((r) => [r.order_line_id, r])).values()];
  const made = rows.filter((r) => r.step_status === 'done' || r.step_status === 'bought').length;
  const pct = Math.round((100 * made) / rows.length);
  return (
    <Card title="Making progress" actions={<Badge tone={pct === 100 ? 'ok' : 'neutral'}>{pct}% of steps done</Badge>}>
      <div className="space-y-4">
        {lines.map((l) => (
          <div key={l.order_line_id}>
            <div className="mb-2 text-sm font-semibold">{pcs(l.line_qty)} × {l.line_description}</div>
            <ol className="flex flex-wrap gap-2">
              {rows.filter((r) => r.order_line_id === l.order_line_id).map((r) => {
                const tone = STEP_TONE[r.step_status] || 'neutral';
                const inner = (
                  <div className={`min-w-[8.5rem] rounded-ms border px-3 py-2 text-xs ${tone === 'ok' ? 'border-ms-ok/40 bg-ms-ok/5' : tone === 'warn' ? 'border-ms-warn/50 bg-ms-warn/5' : tone === 'accent' ? 'border-ms-accent/40' : 'border-ms-line'}`}>
                    <div className="font-semibold text-ms-ink">{r.seq}. {r.work_centre_name}</div>
                    <div className="text-ms-muted">{STEP_STATUS[r.step_status] || r.step_status}
                      {r.mode === 'in_house' && r.card_id && r.step_status !== 'done' ? ` · ${pcs(r.done_qty)}/${pcs(l.line_qty)}` : ''}
                      {r.mode === 'job_work' && r.step_status === 'at_vendor' && r.due_back ? ` · back ${shortDate(r.due_back)}` : ''}
                    </div>
                    {r.working_now && <div className="text-ms-warn">{r.working_now}</div>}
                  </div>
                );
                return <li key={r.route_step_id}>{linkCards && r.card_id ? <Link href={`/production/cards/${r.card_id}`} className="block hover:opacity-80">{inner}</Link> : inner}</li>;
              })}
            </ol>
          </div>
        ))}
      </div>
    </Card>
  );
}
