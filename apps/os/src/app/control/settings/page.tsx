'use client';

// Limits and alerts for the GM and MD: who signs off by value, budget zones, credit note limits, red zone lines,
// how fast issues move up, and the MD's "only the red zone" switch (the MD's own choice).
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice, PageHeader, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

type Num = { key: string; label: string; hint?: string; unit: string };
const GROUPS: { title: string; subtitle: string; items: Num[] }[] = [
  { title: 'Sign-off by value', subtitle: 'Above these, the GM or MD signs after the usual approver.', items: [
    { key: 'approval.gm_above', label: 'GM signs above', unit: '₹' },
    { key: 'approval.md_above', label: 'MD signs above', unit: '₹', hint: 'At or above the GM limit' },
    { key: 'budget.yellow_pct', label: 'Yellow zone: over budget by up to', unit: '%', hint: 'Over budget needs the GM; more than this needs the MD' },
  ] },
  { title: 'Credit notes and refunds', subtitle: 'Accounts issues small ones, the GM bigger, the MD the biggest.', items: [
    { key: 'credit_note.self_limit', label: 'Accounts issues up to', unit: '₹' },
    { key: 'credit_note.md_above', label: 'MD approves above', unit: '₹' },
  ] },
  { title: 'Red zone', subtitle: 'When each sign turns red. Checked every morning.', items: [
    { key: 'redzone.sales_pct', label: 'Bookings below this share of target', unit: '%' },
    { key: 'redzone.sales_days', label: '… over the last', unit: 'days' },
    { key: 'redzone.late_orders', label: 'Late high-value orders more than', unit: 'orders' },
    { key: 'redzone.high_value_order', label: 'A high-value order is', unit: '₹ or more' },
    { key: 'redzone.overspend_pct', label: 'Month spend over budget by more than', unit: '%' },
    { key: 'redzone.reject_pct', label: 'Pieces failing the check more than', unit: '%' },
    { key: 'redzone.reject_days', label: '… over the last', unit: 'days' },
  ] },
];

export default function ControlSettingsPage() {
  const [vals, setVals] = useState<Record<string, unknown> | null>(null);
  const [edit, setEdit] = useState<Record<string, string>>({});
  const [hours, setHours] = useState({ '1': '48', '2': '48' });
  const [isMd, setIsMd] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [err, setErr] = useState('');

  const load = useCallback(async () => {
    const [a, m] = await Promise.all([supabase.rpc('os_control_settings'), supabase.rpc('os_is_md')]);
    if (a.error) { setErr(rpcError(a.error)); return; }
    const v = (a.data as Record<string, unknown>) || {};
    setVals(v); setIsMd(!!m.data);
    setEdit(Object.fromEntries(GROUPS.flatMap((g) => g.items).map((i) => [i.key, v[i.key] == null ? '' : String(v[i.key])])));
    const h = (v['issues.escalate_hours'] as Record<string, number>) || {};
    setHours({ '1': String(h['1'] ?? 48), '2': String(h['2'] ?? 48) });
  }, []);
  useEffect(() => { load(); }, [load]);

  const save = async (p: Record<string, unknown>, ok: string) => {
    setMsg(null);
    const { error } = await supabase.rpc('os_control_settings_save', { p });
    setMsg(error ? { tone: 'bad', text: rpcError(error) } : { tone: 'ok', text: ok });
    if (!error) load();
  };
  const saveNumbers = (items: Num[]) => {
    const p: Record<string, number> = {};
    for (const i of items) { const n = Number(String(edit[i.key] || '').replace(/[,\s₹]/g, '')); if (!Number.isFinite(n)) { setMsg({ tone: 'bad', text: `Give a number for “${i.label}”` }); return; } p[i.key] = n; }
    save(p, 'Saved. It applies from the next approval or check.');
  };

  if (err) return <><PageHeader title="Limits and alerts" /><Notice>{err}</Notice></>;
  if (!vals) return <p className="text-sm text-ms-muted">Loading…</p>;
  const quiet = vals['md.only_red_zone'] === true;

  return (
    <>
      <PageHeader title="Limits and alerts" subtitle="The numbers behind sign-offs, budgets, the red zone and the issue ladder. Every change is recorded." />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="grid gap-4 lg:grid-cols-2">
        {GROUPS.map((g) => (
          <Card key={g.title} title={g.title} subtitle={g.subtitle}>
            <div className="grid gap-3 sm:grid-cols-2">
              {g.items.map((i) => (
                <Field key={i.key} label={`${i.label} (${i.unit})`} hint={i.hint}>
                  <Input inputMode="numeric" value={edit[i.key] || ''} onChange={(e) => setEdit({ ...edit, [i.key]: e.target.value })} />
                </Field>
              ))}
            </div>
            <div className="mt-3"><Button size="sm" onClick={() => saveNumbers(g.items)}>Save</Button></div>
          </Card>
        ))}
        <Card title="Issue ladder" subtitle="How long an issue may sit before it moves up by itself.">
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="With the head (hours)"><Input inputMode="numeric" value={hours['1']} onChange={(e) => setHours({ ...hours, '1': e.target.value })} /></Field>
            <Field label="With the GM (hours)"><Input inputMode="numeric" value={hours['2']} onChange={(e) => setHours({ ...hours, '2': e.target.value })} /></Field>
          </div>
          <div className="mt-3"><Button size="sm" onClick={() => save({ 'issues.escalate_hours': { '1': Number(hours['1']), '2': Number(hours['2']) } }, 'Saved.')}>Save</Button></div>
        </Card>
        <Card title="MD: only the red zone" subtitle="Fewer alerts for the MD. The GM still gets everything.">
          <p className="mb-3 text-sm text-ms-muted">When on, the MD gets only red zone alerts, issues at the MD's level, MD sign-offs and the morning brief.</p>
          <Toggle checked={quiet} label={quiet ? 'On: only the red zone' : 'Off: all alerts as usual'}
            onChange={(v) => save({ 'md.only_red_zone': v }, v ? 'The MD now gets only the red zone.' : 'The MD gets all alerts again.')} />
          {!isMd && <p className="mt-2 text-xs text-ms-muted">Only the MD or the Super Admin can switch this.</p>}
        </Card>
      </div>
    </>
  );
}
