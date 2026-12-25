'use client';

// Ready for promotion: everyone checked against the promotion rule (scorecards, attendance, time with us, yearly
// ratings). The rule only flags; the GM / MD decide and record it here. HR, the GM and the MD see this page.

import { Fragment, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { Award, Settings } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { CheckList, type PromoCheck } from '@/components/hr/PromotionChecks';

interface Person {
  user_id: string; full_name: string; job_title: string | null; department: string | null; role_name: string | null;
  check: PromoCheck; decision: string | null; decision_note: string | null; decided_at: string | null; ready_since: string | null;
}
interface Rule { min_avg_score: number; min_month_score: number; months: number; min_months_scored: number; min_attendance: number;
  min_months_with_us: number; min_year_rating: number; years: number }

const DECISION: Record<string, { label: string; tone: 'ok' | 'warn' | 'neutral' }> = {
  promoted: { label: 'Promoted', tone: 'ok' }, not_yet: { label: 'Not yet', tone: 'warn' }, later: { label: 'Look again later', tone: 'neutral' },
};

export default function PromotionsPage() {
  const [people, setPeople] = useState<Person[] | null>(null);
  const [rule, setRule] = useState<Rule | null>(null);
  const [canDecide, setCanDecide] = useState(false);
  const [open, setOpen] = useState<string | null>(null);
  const [note, setNote] = useState('');
  const [msg, setMsg] = useState('');
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc('os_promotion_board');
    if (e) { setError(rpcError(e)); setPeople([]); return; }
    const d = data as { people: Person[]; rule: Rule; can_decide: boolean };
    setPeople(d.people); setRule((r) => r || d.rule); setCanDecide(d.can_decide);
  }, []);
  useEffect(() => { load(); }, [load]);

  const act = async (p: PromiseLike<{ error: { message: string } | null }>, ok: string) => {
    setMsg(''); setError('');
    const { error: e } = await p;
    if (e) return setError(rpcError(e));
    setMsg(ok); setNote(''); load();
  };
  const ready = (people || []).filter((p) => p.check.ready);

  return (
    <>
      <PageHeader title="Ready for promotion"
        subtitle="Everyone checked against the promotion rule. The rule only points people out; the GM or MD decide, and the decision is kept on the person's file." />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {msg && <div className="mb-4"><Notice tone="ok">{msg}</Notice></div>}
      {rule && (
        <div className="mb-5"><Notice>
          Ready means: over the last {rule.months} months, approved scorecards average {rule.min_avg_score}+ with no month below {rule.min_month_score}
          {' '}(at least {rule.min_months_scored} months scored), attendance {rule.min_attendance}%+, {rule.min_months_with_us}+ months with us,
          {' '}and the last {rule.years} yearly ratings {rule.min_year_rating} or 5.
        </Notice></div>
      )}

      <div className="grid items-start gap-5 xl:grid-cols-[1.6fr_1fr]">
        <Card title={`${ready.length} ready now`} icon={<Award />} subtitle="Tap a person to see each check">
          {people === null ? <p className="text-sm text-ms-muted">Loading…</p> : (
            <Table head={['Person', 'Role', 'Checks met', 'Decision', '']}>
              {people.map((p) => (
                <Fragment key={p.user_id}>
                  <tr onClick={() => setOpen(open === p.user_id ? null : p.user_id)} className="cursor-pointer">
                    <td className="font-semibold">{p.full_name}</td>
                    <td className="text-ms-muted">{p.role_name || p.job_title || '—'}</td>
                    <td>{p.check.ready ? <Badge tone="ok">Ready</Badge> : `${p.check.met} of ${p.check.of}`}</td>
                    <td>{p.decision ? <Badge tone={DECISION[p.decision].tone}>{DECISION[p.decision].label}</Badge> : '—'}</td>
                    <td className="text-xs text-ms-muted">{p.ready_since ? `since ${new Date(p.ready_since).toLocaleDateString('en-IN')}` : ''}</td>
                  </tr>
                  {open === p.user_id && (
                    <tr><td colSpan={5} className="bg-ms-surface-2">
                      <CheckList c={p.check} />
                      {p.decision_note && <p className="mt-2 text-xs text-ms-muted">Last decision: {p.decision_note}</p>}
                      {canDecide && (
                        <div className="mt-3 flex flex-wrap items-center gap-2">
                          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note for the file (needed for not yet / later)" className="min-w-[14rem] flex-1" />
                          <Button size="sm" onClick={() => act(supabase.rpc('os_promotion_decide', { p_user: p.user_id, p_decision: 'promoted', p_note: note }), 'Recorded as promoted. Change the role and salary as usual.')}>Promoted</Button>
                          <Button size="sm" variant="ghost" onClick={() => act(supabase.rpc('os_promotion_decide', { p_user: p.user_id, p_decision: 'not_yet', p_note: note }), 'Recorded.')}>Not yet</Button>
                          <Button size="sm" variant="ghost" onClick={() => act(supabase.rpc('os_promotion_decide', { p_user: p.user_id, p_decision: 'later', p_note: note }), 'Recorded.')}>Look again later</Button>
                        </div>
                      )}
                    </td></tr>
                  )}
                </Fragment>
              ))}
            </Table>
          )}
          <div className="mt-3">
            <Button size="sm" variant="ghost" onClick={() => act(supabase.rpc('os_promotion_sweep'), 'Checked everyone again.')}>Check everyone again now</Button>
          </div>
        </Card>

        {canDecide && rule && (
          <Card title="The promotion rule" icon={<Settings />} subtitle="GM or MD only">
            <div className="grid grid-cols-2 gap-3">
              {([
                ['months', 'Months looked at'], ['min_avg_score', 'Average score'], ['min_month_score', 'No month below'],
                ['min_months_scored', 'Months scored at least'], ['min_attendance', 'Attendance %'], ['min_months_with_us', 'Months with us'],
                ['min_year_rating', 'Yearly rating'], ['years', 'Last yearly reviews'],
              ] as [keyof Rule, string][]).map(([k, l]) => (
                <Field key={k} label={l}><Input type="number" value={rule[k]} onChange={(e) => setRule({ ...rule, [k]: Number(e.target.value) })} /></Field>
              ))}
            </div>
            <div className="mt-3"><Button size="sm" onClick={() => act(supabase.rpc('os_promotion_rule_save', { p: rule }), 'Rule saved. Everyone is checked against it from the next check.')}>Save</Button></div>
          </Card>
        )}
      </div>
    </>
  );
}
