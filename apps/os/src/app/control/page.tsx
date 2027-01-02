'use client';

// The red zone: five signs that the business needs the MD now. Checked every day; the MD and GM are alerted when one turns red.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { ago, rpcError } from '@/lib/sales';

type Rule = { rule_key: string; label: string; area: string; value: number | null; threshold: number | null; unit: string | null;
  status: 'green' | 'yellow' | 'red' | 'no_data'; detail: string; link: string | null; since: string | null };

const TONE = { green: 'ok', yellow: 'warn', red: 'bad', no_data: 'neutral' } as const;
const WORD = { green: 'Fine', yellow: 'Watch', red: 'Red zone', no_data: 'No data yet' } as const;

export default function RedZonePage() {
  const [rules, setRules] = useState<Rule[] | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_redzone_rules');
    if (error) { setErr(rpcError(error)); setRules([]); return; }
    setRules((data as Rule[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);

  if (!rules) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (err) return <><PageHeader title="Red zone" /><Notice>{err}</Notice></>;
  const red = rules.filter((r) => r.status === 'red');

  return (
    <>
      <PageHeader title="Red zone" subtitle="The signs that need the MD now. Checked every morning; the MD and GM are alerted when one turns red and again when it clears."
        actions={<div className="flex gap-2"><Link href="/control/budgets"><Button variant="ghost">Budgets</Button></Link><Link href="/control/settings"><Button variant="ghost">Limits and alerts</Button></Link></div>} />
      <div className="mb-4">
        {red.length === 0 ? <Notice tone="ok">Nothing in the red zone right now.</Notice>
          : <Notice tone="bad"><b>{red.length} in the red zone:</b> {red.map((r) => r.label).join(', ')}.</Notice>}
      </div>
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-3">
        {rules.map((r) => (
          <Card key={r.rule_key} title={<span className="flex items-start justify-between gap-2"><span>{r.label}</span><span className="shrink-0 whitespace-nowrap"><Badge tone={TONE[r.status]}>{WORD[r.status]}</Badge></span></span>}
            className={r.status === 'red' ? 'border-ms-bad/50' : ''}>
            <p className="text-sm">{r.detail}</p>
            {r.threshold != null && <p className="mt-1 text-xs text-ms-muted">{r.threshold === 0 ? 'Red when any is open' : `Red when ${r.rule_key === 'sales' ? 'below' : 'above'} ${r.threshold}${r.unit?.startsWith('%') ? r.unit : r.unit ? ' ' + r.unit : ''}`}</p>}
            {r.status === 'red' && r.since && <p className="mt-1 text-xs text-ms-bad">Red since {ago(r.since)}</p>}
            {r.link && <div className="mt-3"><Link href={r.link} className="text-sm font-semibold text-ms-accent hover:underline">See the detail →</Link></div>}
          </Card>
        ))}
      </div>
    </>
  );
}
