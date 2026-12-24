'use client';

// One quote request. The salesperson listens to the voice note to the end and ticks every point to confirm they
// understood it, or asks a question. Only then can they make the quote, which starts with everything filled in.
import Link from 'next/link';
import { useParams, useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { CheckCircle2, Headphones, MessageCircleQuestion } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ago, isOverdue, rpcError, when } from '@/lib/sales';
import { BRIEF_STATUS, type Brief, briefPoints } from '@/lib/quoteBrief';

export default function Page() { return <Suspense><RequestPage /></Suspense>; }

function RequestPage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const justSent = useSearchParams().get('sent') === '1';
  const [b, setB] = useState<Brief | null>(null);
  const [err, setErr] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [ticks, setTicks] = useState<Set<string>>(new Set());
  const [voiceUrl, setVoiceUrl] = useState('');
  const [heard, setHeard] = useState(false);
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_quote_brief_get', { p_id: id });
    if (error) return setErr(rpcError(error));
    setB(data as Brief);
  }, [id]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (!b?.has_voice) return;
    (async () => {
      const { data: s } = await supabase.auth.getSession();
      const r = await fetch(`/api/os/quote-brief/voice?id=${b.id}`, { headers: { authorization: `Bearer ${s.session?.access_token || ''}` } });
      const j = await r.json().catch(() => ({}));
      if (r.ok && j.url) setVoiceUrl(j.url);
    })();
  }, [b?.id, b?.has_voice]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return null; }
    setMsg({ tone: 'ok', text: ok }); setText(''); await load();
    return data ?? true;
  };

  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!b) return <p className="text-sm text-ms-muted">Loading…</p>;
  const points = briefPoints(b);
  const st = BRIEF_STATUS[b.status];
  const canTick = b.is_maker && (b.status === 'sent' || b.status === 'question');
  const allTicked = points.every((p) => ticks.has(p.key));
  const late = isOverdue(b.due_at) && ['sent', 'question', 'understood'].includes(b.status);
  const toggle = (k: string) => setTicks((t) => { const n = new Set(t); n.has(k) ? n.delete(k) : n.add(k); return n; });

  return (
    <>
      <PageHeader title={`Quote for ${b.customer_name || 'a customer'}`}
        subtitle={`Asked by ${b.asked_by_name || '—'}${b.recorded_by_name ? ` (noted by ${b.recorded_by_name})` : ''} for ${b.assigned_to_name || '—'} · ${ago(b.created_at)}`}
        actions={<div className="flex flex-wrap items-center gap-2">
          {b.urgent && <Badge tone="bad">Urgent</Badge>}
          <Badge tone={st.tone}>{st.label}</Badge>
          {b.is_asker && ['sent', 'question', 'understood'].includes(b.status) && <Link href={`/sales/quote-requests/new?id=${b.id}`}><Button size="sm" variant="ghost">Change</Button></Link>}
        </div>} />
      {justSent && b.status === 'sent' && <div className="mb-3"><Notice tone="ok">Sent to {b.assigned_to_name}. You will be told when they confirm they understood, or ask a question.</Notice></div>}
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <div className="grid gap-5 xl:grid-cols-[minmax(0,1fr)_340px]">
        <div className="space-y-4">
          <div className={`rounded-ms p-3 text-sm ${late ? 'bg-ms-bad-soft text-ms-bad' : 'bg-ms-surface-2'}`}>
            Quote needed by <b>{when(b.due_at)}</b>{late ? ' · late' : ''}
          </div>

          {b.has_voice && (
            <Card title="Voice note" subtitle={b.recorded_by_name ? `${b.recorded_by_name} noting what ${b.asked_by_name} asked. Listen to the end.` : `From ${b.asked_by_name}. Listen to the end; it is the full instruction.`} icon={<Headphones />}>
              {voiceUrl ? <audio controls src={voiceUrl} className="w-full" onEnded={() => setHeard(true)} /> : <p className="text-sm text-ms-muted">Loading the voice note…</p>}
              {b.transcript && (
                <details className="mt-2 text-sm"><summary className="cursor-pointer text-ms-accent">Words of the voice note</summary>
                  <p className="mt-1 whitespace-pre-line text-ms-muted">{b.transcript}</p></details>
              )}
            </Card>
          )}

          <Card title={canTick ? 'Tick each point you understood' : 'What was asked'}
            subtitle={canTick ? 'Read each one carefully. If anything is unclear, ask below instead of guessing.' : undefined}>
            <ul className="space-y-2">
              {points.map((p, i) => {
                const disabled = !canTick || (p.voice && !heard && !!voiceUrl);
                const done = ticks.has(p.key) || (!canTick && !!b.understood_at);
                return (
                  <li key={p.key}>
                    <label className={`flex items-start gap-3 rounded-ms border p-3 ${done ? 'border-ms-ok bg-ms-ok-soft' : 'border-ms-line'} ${canTick && !disabled ? 'cursor-pointer' : ''}`}>
                      {canTick ? <input type="checkbox" className="mt-1 h-5 w-5" disabled={disabled} checked={ticks.has(p.key)} onChange={() => toggle(p.key)} />
                        : <span className="mt-0.5 text-xs font-bold text-ms-muted">{i + 1}</span>}
                      <span className={`text-sm ${p.strong ? 'font-semibold' : ''}`}>{p.text}
                        {p.voice && canTick && !heard && voiceUrl && <span className="block text-xs font-normal text-ms-muted">Play the voice note above to the end first.</span>}</span>
                    </label>
                  </li>
                );
              })}
            </ul>
            {canTick && (
              <Button className="mt-4 w-full" disabled={busy || !allTicked}
                onClick={() => run('os_quote_brief_understood', { p_id: b.id, p_points: [...ticks] }, `${b.asked_by_name} will see that you understood.`)}>
                <CheckCircle2 className="h-4 w-4" /> {allTicked ? 'I understood everything' : `Tick all ${points.length} points first (${ticks.size} done)`}
              </Button>
            )}
            {b.is_maker && b.status === 'understood' && (
              <Button className="mt-4 w-full" variant="accent" disabled={busy} onClick={async () => {
                const q = await run('os_quote_brief_start', { p_id: b.id }, 'Quote made from the request.');
                if (typeof q === 'string') router.push(`/sales/quotes/${q}`);
              }}>Make the quote now</Button>
            )}
            {b.quote_id && <Link href={`/sales/quotes/${b.quote_id}`}><Button className="mt-4 w-full" variant="ghost">Open quote {b.quote_number}</Button></Link>}
            {!b.is_maker && b.understood_at && <p className="mt-3 text-sm text-ms-ok">{b.assigned_to_name} confirmed they understood every point · {ago(b.understood_at)}</p>}
          </Card>
        </div>

        <div className="space-y-4">
          <Card title="Questions and answers" icon={<MessageCircleQuestion />}>
            <ul className="space-y-2">
              {b.events.filter((e) => ['question', 'answer', 'changed', 'cancelled'].includes(e.kind)).map((e, i) => (
                <li key={i} className={`rounded-ms p-2 text-sm ${e.kind === 'question' ? 'bg-ms-warn-soft' : 'bg-ms-surface-2'}`}>
                  <span className="text-xs font-semibold text-ms-muted">{e.by} · {e.kind === 'question' ? 'asked' : e.kind === 'answer' ? 'answered' : e.kind === 'changed' ? 'changed the request' : 'cancelled'} · {ago(e.at)}</span>
                  {e.body && <p className="whitespace-pre-line">{e.body}</p>}
                </li>
              ))}
            </ul>
            {(b.is_maker || b.is_asker) && !['done', 'cancelled'].includes(b.status) && (
              <div className="mt-3 space-y-2">
                <Input placeholder={b.is_maker ? 'Ask a question…' : 'Answer or add a point…'} value={text} onChange={(e) => setText(e.target.value)} />
                <Button size="sm" disabled={busy || !text.trim()} onClick={() => b.is_maker
                  ? run('os_quote_brief_ask', { p_id: b.id, p_text: text }, `Asked ${b.asked_by_name}. You will be told when they answer.`)
                  : run('os_quote_brief_answer', { p_id: b.id, p_text: text }, `Sent to ${b.assigned_to_name}.`)}>{b.is_maker ? 'Ask' : 'Send'}</Button>
              </div>
            )}
          </Card>
          <Card title="History">
            <ul className="space-y-1 text-xs text-ms-muted">
              {b.events.map((e, i) => <li key={i}>{when(e.at)} · {e.by} · {({ created: 'asked for the quote', changed: 'changed the request', question: 'asked a question', answer: 'answered',
                understood: 'confirmed they understood', quote_made: `made the quote ${e.body || ''}`, sent: `sent the quote ${e.body || ''}`, cancelled: 'cancelled' } as Record<string, string>)[e.kind] || e.kind}</li>)}
            </ul>
          </Card>
          {b.is_asker && ['sent', 'question', 'understood'].includes(b.status) && (
            <Button variant="ghost" className="w-full text-ms-bad" disabled={busy}
              onClick={() => { if (confirm('Cancel this quote request?')) run('os_quote_brief_cancel', { p_id: b.id, p_note: null }, 'Cancelled.'); }}>Cancel the request</Button>
          )}
        </div>
      </div>
    </>
  );
}
