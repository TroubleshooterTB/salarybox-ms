'use client';

// Requests for help: answer the ones asked to you, see answers to yours, and the discussions you were tagged in.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState } from '@ms/ui/components';
import { AtSign, CheckCircle2, LifeBuoy } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ago, rpcError } from '@/lib/sales';
import { type HelpRow, HELP_TOPIC } from '@/components/sales/AskHelp';

const target = (r: HelpRow) => r.order_id ? { href: `/orders/${r.order_id}`, label: r.order_number || 'Order' }
  : r.quote_id ? { href: `/sales/quotes/${r.quote_id}`, label: r.quote_number || 'Quote' }
  : r.lead_id ? { href: `/sales/leads/${r.lead_id}`, label: r.lead_title || 'Enquiry' } : null;

export function HelpRequests({ mode, limit }: { mode: 'for_me' | 'mine'; limit?: number }) {
  const [rows, setRows] = useState<HelpRow[] | null>(null);
  const [answer, setAnswer] = useState<Record<string, string>>({});
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    let q = supabase.from('help_request_list').select('*').eq(mode, true).order('status').order('created_at', { ascending: false });
    q = mode === 'for_me' ? q.neq('status', 'closed') : q.neq('status', 'closed');
    const { data } = await q.limit(limit || 50);
    setRows((data as HelpRow[]) || []);
  }, [mode, limit]);
  useEffect(() => { load(); }, [load]);
  const reply = async (id: string, close: boolean) => {
    setErr('');
    const { error } = await supabase.rpc('os_help_answer', { p_id: id, p_answer: answer[id] || '', p_close: close });
    if (error) return setErr(rpcError(error));
    setAnswer({ ...answer, [id]: '' }); load();
  };
  const close = async (id: string) => { await supabase.rpc('os_help_close', { p_id: id }); load(); };
  if (!rows) return <p className="text-sm text-ms-muted">Loading…</p>;
  if (!rows.length) return <EmptyState icon={<CheckCircle2 />} title={mode === 'for_me' ? 'Nobody is waiting for you' : 'No open requests'}>
    {mode === 'for_me' ? 'When a salesperson asks you for help, it shows here and on your My day.' : 'Use "Ask for help" on an enquiry, quote or order.'}</EmptyState>;
  return (
    <ul className="space-y-3">
      {err && <li className="text-xs text-ms-bad">{err}</li>}
      {rows.map((r) => {
        const t = target(r);
        return (
          <li key={r.id} className="rounded-[12px] border border-ms-line/70 p-3">
            <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-ms-muted">
              <span><span className="font-semibold text-ms-ink">{mode === 'for_me' ? r.asked_by_name : `To ${r.asked_to_name}`}</span> · {HELP_TOPIC[r.topic] || r.topic} · {ago(r.created_at)}
                {t && <> · <Link href={t.href} className="font-semibold text-ms-accent hover:underline">{t.label}</Link></>}</span>
              <Badge tone={r.status === 'open' ? 'warn' : 'ok'}>{r.status === 'open' ? 'Waiting' : 'Answered'}</Badge>
            </div>
            <p className="mt-1 text-sm">{r.message}</p>
            {r.answer && <p className="mt-2 rounded bg-ms-ok-soft px-2 py-1 text-sm"><span className="font-semibold">{r.answered_by_name}:</span> {r.answer}</p>}
            {mode === 'for_me' && (
              <div className="mt-2">
                <textarea rows={2} value={answer[r.id] || ''} onChange={(e) => setAnswer({ ...answer, [r.id]: e.target.value })}
                  placeholder={r.answer ? 'Add more…' : 'Your answer, e.g. Go up to 25%, I will approve. Or: I will call the client at 5 pm.'}
                  className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
                <div className="mt-1 flex gap-2">
                  <Button size="sm" onClick={() => reply(r.id, false)} disabled={!(answer[r.id] || '').trim()}>Send answer</Button>
                  <Button size="sm" variant="ghost" onClick={() => reply(r.id, true)} disabled={!(answer[r.id] || '').trim()}>Answer and close</Button>
                </div>
              </div>
            )}
            {mode === 'mine' && r.status === 'answered' && <button className="mt-1 text-xs text-ms-muted hover:text-ms-ink" onClick={() => close(r.id)}>Done, close it</button>}
          </li>
        );
      })}
    </ul>
  );
}

interface Tag { id: string; lead_id: string; lead_title: string; body: string; by_name: string | null; created_at: string }
export function TaggedDiscussions({ limit = 20 }: { limit?: number }) {
  const [rows, setRows] = useState<Tag[] | null>(null);
  useEffect(() => {
    supabase.from('lead_comment_list').select('id, lead_id, lead_title, body, by_name, created_at').eq('mentions_me', true)
      .order('created_at', { ascending: false }).limit(limit).then(({ data }) => setRows((data as Tag[]) || []));
  }, [limit]);
  if (!rows) return null;
  if (!rows.length) return <p className="text-sm text-ms-muted">Nobody has tagged you yet.</p>;
  return (
    <ul className="divide-y divide-ms-line/70">
      {rows.map((r) => (
        <li key={r.id} className="py-2">
          <Link href={`/sales/leads/${r.lead_id}#discussion`} className="block">
            <div className="text-xs text-ms-muted"><span className="font-semibold text-ms-ink">{r.by_name}</span> on {r.lead_title} · {ago(r.created_at)}</div>
            <p className="line-clamp-2 text-sm">{r.body}</p>
          </Link>
        </li>
      ))}
    </ul>
  );
}

/** Small card for the Sales day: anything waiting between this person and their managers or colleagues. */
export function TeamAsksCard() {
  const [n, setN] = useState<{ forMe: number; answered: number; tags: number } | null>(null);
  useEffect(() => {
    const since = new Date(); since.setDate(since.getDate() - 3);
    Promise.all([
      supabase.from('help_request_list').select('id', { count: 'exact', head: true }).eq('for_me', true).eq('status', 'open'),
      supabase.from('help_request_list').select('id', { count: 'exact', head: true }).eq('mine', true).eq('status', 'answered'),
      supabase.from('lead_comment_list').select('id', { count: 'exact', head: true }).eq('mentions_me', true).gte('created_at', since.toISOString()),
    ]).then(([a, b, c]) => setN({ forMe: a.count || 0, answered: b.count || 0, tags: c.count || 0 }));
  }, []);
  if (!n || n.forMe + n.answered + n.tags === 0) return null;
  return (
    <Card title="Your team" subtitle="Help and discussions" icon={<LifeBuoy />}
      actions={<Link href="/sales/help" className="text-xs font-bold text-ms-accent hover:underline">Open</Link>}>
      <ul className="space-y-1.5 text-sm">
        {n.forMe > 0 && <li><Link href="/sales/help" className="font-semibold text-ms-bad hover:underline">{n.forMe} {n.forMe === 1 ? 'person is' : 'people are'} asking you for help</Link></li>}
        {n.answered > 0 && <li><Link href="/sales/help" className="font-semibold text-ms-ok hover:underline">{n.answered} {n.answered === 1 ? 'answer' : 'answers'} to your requests</Link></li>}
        {n.tags > 0 && <li className="flex items-center gap-1.5"><AtSign className="h-3.5 w-3.5 text-ms-accent" /><Link href="/sales/help#tagged" className="hover:underline">Tagged in {n.tags} {n.tags === 1 ? 'discussion' : 'discussions'}</Link></li>}
      </ul>
    </Card>
  );
}
