'use client';

// The promotion rule's checks for one person: what each needs, the value, and whether it is met.

import { useEffect, useState } from 'react';
import { Badge, Card } from '@ms/ui/components';
import { Award } from 'lucide-react';
import { supabase } from '@/lib/supabase';

export interface Check { key: string; label: string; value: number | string | null; need: number | string; met: boolean }
export interface PromoCheck { ready: boolean; met: number; of: number; checks: Check[]; period: { from: string; to: string } }
export function CheckList({ c }: { c: PromoCheck }) {
  return (
    <ul className="grid gap-1 text-sm sm:grid-cols-2">
      {c.checks.map((k) => (
        <li key={k.key} className="flex items-center gap-2">
          <span className={k.met ? 'text-ms-ok' : 'text-ms-muted'}>{k.met ? '✓' : '○'}</span>
          <span>{k.label}: <b>{k.value === null || k.value === '' ? '—' : String(k.value)}</b> <span className="text-ms-muted">(need {String(k.need)})</span></span>
        </li>
      ))}
    </ul>
  );
}


/** On My page: my own progress against the promotion rule. */
export function MyPromotionCard() {
  const [c, setC] = useState<PromoCheck | null>(null);
  useEffect(() => { supabase.rpc('os_my_promotion').then(({ data }) => setC((data as PromoCheck) || null)); }, []);
  if (!c) return null;
  return (
    <Card title="My path to promotion" icon={<Award />} subtitle={c.ready ? undefined : `${c.met} of ${c.of} checks met`}
      actions={c.ready ? <Badge tone="ok">You meet the rule</Badge> : undefined}>
      <CheckList c={c} />
      <p className="mt-2 text-xs text-ms-muted">Based on your approved monthly scorecards, attendance and yearly reviews. Meeting the rule puts your name in front of the GM and MD; they decide.</p>
    </Card>
  );
}
