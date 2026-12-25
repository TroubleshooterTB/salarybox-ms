'use client';

// Closing guide: for each situation on an enquiry, the goal of the follow-up, what to say instead of "just checking on
// the status", the questions that move it to a decision, and answers to objections. The Sales Head, GM and MD edit it.
// Below: how often each person's follow-ups end with a next step agreed (last 7 days).

import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Table } from '@ms/ui/components';
import { Printer, Target, TrendingUp } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';

interface Playbook {
  code: string; title: string; when_text: string; goal: string; opener: string; questions: string[];
  objections: { if: string; say: string }[]; avoid: string | null; active: boolean;
}
interface Stat { user_id: string; full_name: string; follow_ups: number; with_next_step: number; pct: number | null }

const pretty = (t: string) => t.replace(/\{(\w+)\}/g, (_m, k) => ({
  name: 'Mr. Shah', me: 'your name', brand: 'Minimal Stroke', interest: 'the sofa set', city: 'Baner', collaborator: 'Ar. Mehta',
  valid_until: 'the quote end date', delivery: 'the promised date', fabric: 'Agora fabric', warranty: '5-year',
} as Record<string, string>)[k] || k);

export default function ClosingGuidePage() {
  const [books, setBooks] = useState<Playbook[]>([]);
  const [stats, setStats] = useState<Stat[]>([]);
  const [manager, setManager] = useState(false);
  const [edit, setEdit] = useState<Playbook | null>(null);
  const [msg, setMsg] = useState('');
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    const [b, s, m] = await Promise.all([supabase.rpc('os_closing_playbooks'), supabase.rpc('os_closing_stats', { p_days: 7 }), supabase.rpc('os_reconnect_manager')]);
    if (b.error) setError(rpcError(b.error)); else setBooks(b.data as Playbook[]);
    if (!s.error) setStats(s.data as Stat[]);
    setManager(!!m.data);
  }, []);
  useEffect(() => { load(); }, [load]);

  const save = async () => {
    if (!edit) return;
    setError(''); setMsg('');
    const { error: e } = await supabase.rpc('os_closing_playbook_save', { p: {
      code: edit.code, title: edit.title, when_text: edit.when_text, goal: edit.goal, opener: edit.opener, questions: edit.questions,
      objections: edit.objections.filter((o) => o.if.trim() && o.say.trim()), avoid: edit.avoid, active: edit.active,
    } });
    if (e) return setError(rpcError(e));
    setEdit(null); setMsg('Saved. Everyone sees the new script on their enquiries.'); load();
  };

  return (
    <>
      <PageHeader title="Closing guide"
        subtitle="Every follow-up should move the customer one step closer to an order. This shows the goal, what to say and how to answer. It also appears on each enquiry, matched to where that enquiry stands."
        actions={<Button size="sm" variant="ghost" onClick={() => window.print()}><Printer className="mr-1 h-4 w-4" />Print the guide</Button>} />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}
      {msg && <div className="mb-4"><Notice tone="ok">{msg}</Notice></div>}

      <div className="mb-5">
        <Card title="Five rules for every follow-up" icon={<Target />}>
          <ol className="list-decimal space-y-1 pl-5 text-sm">
            <li><b>Know the goal before you dial.</b> A visit, a fabric selection, a decision date or the advance — one thing.</li>
            <li><b>Never open with &ldquo;just checking on the status&rdquo;.</b> Bring something new: a photo, a sample, a date, a better option.</li>
            <li><b>Ask a question that needs a decision.</b> &ldquo;A or B?&rdquo;, &ldquo;Thursday or Saturday?&rdquo;, &ldquo;Shall I send the payment link?&rdquo;</li>
            <li><b>Use a real reason to decide now.</b> Quote end date, festive delivery cut-off, running offer, production slot. Never invent one.</li>
            <li><b>End every call with a next step agreed</b>, and log it. If there is none, ask what is stopping them.</li>
          </ol>
        </Card>
      </div>

      <div className="grid items-start gap-5 xl:grid-cols-[1.5fr_1fr]">
        <div className="space-y-5">
          {books.map((b) => edit?.code === b.code ? (
            <Card key={b.code} title={`Edit: ${b.title}`}>
              <div className="space-y-3">
                <Field label="Title"><Input value={edit.title} onChange={(e) => setEdit({ ...edit, title: e.target.value })} /></Field>
                <Field label="When"><Input value={edit.when_text} onChange={(e) => setEdit({ ...edit, when_text: e.target.value })} /></Field>
                <Field label="Goal of the call"><Input value={edit.goal} onChange={(e) => setEdit({ ...edit, goal: e.target.value })} /></Field>
                <Field label="What to say" hint="{name}, {me}, {interest}, {valid_until}, {collaborator}, {city} are filled in for each enquiry">
                  <textarea rows={3} value={edit.opener} onChange={(e) => setEdit({ ...edit, opener: e.target.value })} className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm" />
                </Field>
                <Field label="Questions (one per line)">
                  <textarea rows={4} value={edit.questions.join('\n')} onChange={(e) => setEdit({ ...edit, questions: e.target.value.split('\n') })} className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm" />
                </Field>
                <div className="space-y-2">
                  <div className="text-xs font-semibold text-ms-muted">If they say… → answer</div>
                  {edit.objections.map((o, i) => (
                    <div key={i} className="grid gap-2 md:grid-cols-[1fr_2fr_auto]">
                      <Input value={o.if} placeholder="They say" onChange={(e) => setEdit({ ...edit, objections: edit.objections.map((x, k) => k === i ? { ...x, if: e.target.value } : x) })} />
                      <Input value={o.say} placeholder="You answer" onChange={(e) => setEdit({ ...edit, objections: edit.objections.map((x, k) => k === i ? { ...x, say: e.target.value } : x) })} />
                      <Button size="sm" variant="ghost" onClick={() => setEdit({ ...edit, objections: edit.objections.filter((_, k) => k !== i) })}>✕</Button>
                    </div>
                  ))}
                  <Button size="sm" variant="ghost" onClick={() => setEdit({ ...edit, objections: [...edit.objections, { if: '', say: '' }] })}>Add an answer</Button>
                </div>
                <Field label="Avoid"><Input value={edit.avoid || ''} onChange={(e) => setEdit({ ...edit, avoid: e.target.value })} /></Field>
                <div className="flex gap-2"><Button size="sm" onClick={save}>Save</Button><Button size="sm" variant="ghost" onClick={() => setEdit(null)}>Cancel</Button></div>
              </div>
            </Card>
          ) : (
            <Card key={b.code} title={b.title} subtitle={b.when_text}
              actions={manager ? <button onClick={() => setEdit({ ...b, questions: [...b.questions], objections: [...b.objections] })} className="text-xs font-bold text-ms-accent hover:underline print:hidden">Edit</button> : undefined}>
              <div className="space-y-2 text-sm">
                <p><Badge tone="accent">Goal</Badge> <span className="font-semibold">{b.goal}</span></p>
                <p className="rounded-ms bg-ms-surface-2 p-2 italic">&ldquo;{pretty(b.opener)}&rdquo;</p>
                <ul className="list-disc space-y-0.5 pl-5">{b.questions.map((q) => <li key={q}>{pretty(q)}</li>)}</ul>
                {b.objections.length > 0 && (
                  <ul className="space-y-1">{b.objections.map((o) => <li key={o.if}><b>&ldquo;{o.if}&rdquo;</b> → <span className="text-ms-muted">{pretty(o.say)}</span></li>)}</ul>
                )}
                {b.avoid && <p className="text-xs text-ms-warn"><b>Avoid:</b> {b.avoid}</p>}
              </div>
            </Card>
          ))}
        </div>
        <Card title="Follow-ups with a next step agreed" subtitle="Last 7 days. Aim for 8 in 10." icon={<TrendingUp />}>
          {stats.length === 0 ? <p className="text-sm text-ms-muted">No follow-ups logged in the last 7 days.</p> : (
            <Table head={['Person', 'Follow-ups', 'With a next step', '%']}>
              {stats.map((s) => (
                <tr key={s.user_id}><td className="font-semibold">{s.full_name}</td><td>{s.follow_ups}</td><td>{s.with_next_step}</td>
                  <td><Badge tone={s.pct == null ? 'neutral' : s.pct >= 80 ? 'ok' : s.pct >= 50 ? 'warn' : 'bad'}>{s.pct == null ? '—' : `${s.pct}%`}</Badge></td></tr>
              ))}
            </Table>
          )}
          <p className="mt-2 text-xs text-ms-muted">Counted from calls, WhatsApp, visits, meetings and emails logged on enquiries. A follow-up counts once a next step is picked when it is logged.</p>
        </Card>
      </div>
    </>
  );
}
