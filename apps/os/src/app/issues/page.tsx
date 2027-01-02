'use client';

// Issues: anyone raises a problem; it goes to their head, then the GM, then the MD. Each person sees what they raised and what
// they handle; the GM and MD see all of it, and how well each head solves problems before they reach the MD.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Table } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { ago, rpcError } from '@/lib/sales';
import useStore from '@/store';
import { AREAS, LEVELS, areaName, levelTone, type IssueRow } from '@/lib/issues';

type Score = { owner_id: string | null; owner_name: string; raised: number; solved_l1: number; solved_l2: number; reached_md: number; open_now: number; buffer_pct: number | null };

export default function IssuesPage() {
  const me = useStore((s) => s.session?.user?.id);
  const [rows, setRows] = useState<IssueRow[] | null>(null);
  const [scores, setScores] = useState<Score[] | null>(null);
  const [tab, setTab] = useState<'mine' | 'raised' | 'all' | 'solved'>('mine');
  const [f, setF] = useState({ title: '', body: '', area: 'factory', level: '1' });
  const [open, setOpen] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, s] = await Promise.all([
      supabase.from('issue_list').select('*').order('raised_at', { ascending: false }).limit(500),
      supabase.rpc('os_issue_scores'),
    ]);
    if (a.error) setMsg({ tone: 'bad', text: rpcError(a.error) });
    setRows((a.data as IssueRow[]) || []);
    setScores(s.error ? null : ((s.data as Score[]) || []));
  }, []);
  useEffect(() => { load(); }, [load]);

  const raise = async () => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_issue_raise', { p: { title: f.title, body: f.body, area: f.area, level: Number(f.level) } });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: 'Raised. The person handling it is told now.' });
    setF({ title: '', body: '', area: f.area, level: '1' }); setOpen(false); load();
  };

  if (!rows) return <p className="text-sm text-ms-muted">Loading…</p>;
  const openRows = rows.filter((r) => r.status === 'open');
  const lists = {
    mine: openRows.filter((r) => r.can_handle),
    raised: rows.filter((r) => r.raised_by === me && r.status === 'open'),
    all: openRows,
    solved: rows.filter((r) => r.status === 'resolved'),
  };
  const shown = lists[tab];
  const top = scores !== null;

  return (
    <>
      <PageHeader title="Issues" subtitle="Raise a problem you cannot solve yourself. It goes to your head first, then the GM, then the MD, and moves up by itself if nobody acts."
        actions={<Button onClick={() => setOpen(!open)}>{open ? 'Close' : 'Raise an issue'}</Button>} />
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {open && (
        <div className="mb-4"><Card title="Raise an issue" subtitle="Say what is wrong and what you already tried. Keep it to one problem.">
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="The problem, in one line"><Input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} placeholder="e.g. Welding gas runs out every Friday" /></Field>
            <Field label="Area"><Select value={f.area} onChange={(e) => setF({ ...f, area: e.target.value })}>{AREAS.map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select></Field>
            <Field label="More detail" hint="What happened, since when, what you tried"><Input value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} /></Field>
            <Field label="Send it to"><Select value={f.level} onChange={(e) => setF({ ...f, level: e.target.value })}>
              <option value="1">My head (level 1)</option><option value="2">The GM (level 2)</option>
              {top && <><option value="3">The MD (level 3)</option><option value="4">The MD and the board (level 4)</option></>}
            </Select></Field>
          </div>
          <div className="mt-3"><Button disabled={busy || !f.title.trim()} onClick={raise}>Raise it</Button></div>
        </Card></div>
      )}
      <div className="mb-4 flex flex-wrap gap-2">
        {([['mine', 'For me to handle'], ['raised', 'I raised'], ['all', 'All open'], ['solved', 'Solved']] as const).map(([k, v]) => (
          <Button key={k} size="sm" variant={tab === k ? 'primary' : 'ghost'} onClick={() => setTab(k)}>{v} ({lists[k].length})</Button>
        ))}
      </div>
      <Card>
        {shown.length === 0 ? <p className="text-sm text-ms-muted">{tab === 'mine' ? 'Nothing waiting for you.' : 'Nothing here.'}</p> : (
          <ul className="divide-y divide-ms-line">
            {shown.map((r) => (
              <li key={r.id} className="flex flex-wrap items-center gap-3 py-3">
                <div className="min-w-0 flex-1 basis-64">
                  <Link href={`/issues/${r.id}`} className="font-semibold hover:underline">{r.title}</Link>
                  <div className="text-xs text-ms-muted">{r.number} · {areaName(r.area)}{r.order_number ? ` · ${r.order_number}` : ''} · raised by {r.raised_by_name || '—'} {ago(r.raised_at)}{r.comments ? ` · ${r.comments} note${r.comments === 1 ? '' : 's'}` : ''}</div>
                </div>
                <div className="basis-44">{r.status === 'resolved'
                  ? <Badge tone="ok">Solved at level {r.resolved_level}</Badge>
                  : <><Badge tone={levelTone(r.level)}>{LEVELS[r.level]}</Badge><div className="mt-1 text-xs text-ms-muted">{r.handler_label} · {ago(r.level_since)}</div></>}</div>
                <Link href={`/issues/${r.id}`}><Button size="sm" variant={r.can_handle ? 'primary' : 'ghost'}>{r.can_handle ? 'Handle' : 'Open'}</Button></Link>
              </li>
            ))}
          </ul>
        )}
      </Card>
      {top && scores && scores.length > 0 && (
        <div className="mt-4"><Card title="How well problems are solved before the MD (this month)" subtitle="Share of solved issues settled by the head or the GM. Higher is better.">
          <Table head={['Head', 'Raised', 'Solved by the head', 'Solved by the GM', 'Reached the MD', 'Open', 'Solved before the MD']}>
            {scores.map((s) => (
              <tr key={s.owner_id || 'gm'} className="border-t border-ms-line">
                <td className="py-2 pr-3">{s.owner_name}</td><td className="py-2 pr-3">{s.raised}</td><td className="py-2 pr-3">{s.solved_l1}</td>
                <td className="py-2 pr-3">{s.solved_l2}</td><td className={`py-2 pr-3 ${s.reached_md ? 'text-ms-bad font-semibold' : ''}`}>{s.reached_md}</td>
                <td className="py-2 pr-3">{s.open_now}</td>
                <td className="py-2">{s.buffer_pct == null ? '—' : <Badge tone={s.buffer_pct >= 80 ? 'ok' : s.buffer_pct >= 50 ? 'warn' : 'bad'}>{s.buffer_pct}%</Badge>}</td>
              </tr>
            ))}
          </Table>
        </Card></div>
      )}
    </>
  );
}
