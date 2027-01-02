'use client';

// One issue: what it is, who has it now, the trail of notes and moves, and the actions open to this person.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { ago, rpcError, when } from '@/lib/sales';
import { EVENT_TEXT, LEVELS, areaName, levelTone, type IssueEvent, type IssueRow } from '@/lib/issues';

export default function IssuePage() {
  const { id } = useParams<{ id: string }>();
  const [row, setRow] = useState<IssueRow | null>(null);
  const [events, setEvents] = useState<IssueEvent[]>([]);
  const [loaded, setLoaded] = useState(false);
  const [text, setText] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('issue_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('issue_event_list').select('*').eq('issue_id', id).order('created_at'),
    ]);
    setRow(a.data as IssueRow | null); setEvents((b.data as IssueEvent[]) || []); setLoaded(true);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  const act = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setText(''); setMsg({ tone: 'ok', text: ok }); load();
  };

  if (!loaded) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!row) return <Notice>This issue was not found, or you cannot see it.</Notice>;
  const open = row.status === 'open';

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/issues" className="text-ms-muted hover:text-ms-ink">← Issues</Link></div>
      <PageHeader title={row.title}
        subtitle={`${row.number} · ${areaName(row.area)} · raised by ${row.raised_by_name || '—'} ${ago(row.raised_at)}${row.order_number ? ` · order ${row.order_number}` : ''}`} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 flex flex-wrap items-center gap-2">
        {open ? <><Badge tone={levelTone(row.level)}>{LEVELS[row.level]}</Badge>
          <span className="text-sm text-ms-muted">With {row.handler_label} for {ago(row.level_since).replace(' ago', '')}</span></>
          : <Badge tone="ok">Solved at level {row.resolved_level} by {row.resolved_by_name || '—'}</Badge>}
      </div>
      <div className="grid gap-4 lg:grid-cols-[2fr_1fr]">
        <div className="space-y-4">
          {row.body && <Card title="The problem"><p className="whitespace-pre-wrap text-sm">{row.body}</p></Card>}
          {!open && row.resolution && <Card title="How it was solved"><p className="whitespace-pre-wrap text-sm">{row.resolution}</p></Card>}
          <Card title="Trail">
            <ol className="space-y-3">
              {events.map((e) => (
                <li key={e.id} className="border-l-2 border-ms-line pl-3 text-sm">
                  <div className="flex flex-wrap items-center gap-2">
                    <span className="font-semibold">{EVENT_TEXT[e.kind] || e.kind}</span>
                    {e.kind === 'escalated' && e.level && <Badge tone={levelTone(e.level)}>{LEVELS[e.level]}</Badge>}
                    {e.auto && <Badge tone="warn">By itself: nobody acted in time</Badge>}
                    <span className="text-xs text-ms-muted">{e.created_by_name || 'The OS'} · {when(e.created_at)}</span>
                  </div>
                  {e.body && <p className="mt-1 whitespace-pre-wrap">{e.body}</p>}
                </li>
              ))}
            </ol>
          </Card>
        </div>
        <div className="space-y-4">
          {(open || row.can_reopen) && (
            <Card title={open ? 'What to do' : 'Not really solved?'}>
              <Field label={open ? (row.can_handle ? 'Note, how you solved it, or why it needs the next level' : 'Add a note') : 'Why it is not solved'}>
                <Input value={text} onChange={(e) => setText(e.target.value)} />
              </Field>
              <div className="mt-3 flex flex-wrap gap-2">
                {open && row.can_handle && <Button disabled={busy || !text.trim()} onClick={() => act('os_issue_resolve', { p_id: id, p_resolution: text }, 'Marked solved. The person who raised it is told.')}>Mark solved</Button>}
                {open && row.can_escalate && row.level < 4 && <Button variant="ghost" disabled={busy || !text.trim()} onClick={() => act('os_issue_escalate', { p_id: id, p_note: text }, 'Moved up to the next level.')}>Move up to {row.level === 1 ? 'the GM' : 'the MD'}</Button>}
                {open && <Button variant="ghost" disabled={busy || !text.trim()} onClick={() => act('os_issue_comment', { p_id: id, p_body: text }, 'Note added.')}>Add note</Button>}
                {!open && row.can_reopen && <Button disabled={busy || !text.trim()} onClick={() => act('os_issue_reopen', { p_id: id, p_note: text }, 'Opened again at the level it was solved.')}>Open again</Button>}
              </div>
              {open && !row.can_handle && !row.can_escalate && <p className="mt-3 text-xs text-ms-muted">It moves up by itself if {row.handler_label} does not act in time.</p>}
            </Card>
          )}
          <Card title="The ladder">
            <ol className="space-y-1 text-sm">
              {[1, 2, 3, 4].map((l) => (
                <li key={l} className={l === row.level && open ? 'font-bold text-ms-ink' : 'text-ms-muted'}>{l === row.level && open ? '▶ ' : ''}{LEVELS[l]}</li>
              ))}
            </ol>
          </Card>
        </div>
      </div>
    </>
  );
}
