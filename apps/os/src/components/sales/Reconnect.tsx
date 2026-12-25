'use client';

// Reconnect: today's quiet contacts (architects, designers, builders, past buyers) with call, WhatsApp, email,
// "send the catalogue", and what happened. An enquiry made from one counts as a win-back when it becomes an order.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Input, Notice } from '@ms/ui/components';
import { CheckCircle2, HeartHandshake } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { money, moneyShort, rpcError, telHref, waHref } from '@/lib/sales';
import {
  type ReconnectRow, type ReconnectScore, KIND_LABEL, OUTCOMES, OUTCOME_LABEL, isCollaborator, reconnectMessage, reconnectName, reconnectWhy,
} from '@/lib/reconnect';

interface Book { id: string; title: string; edition: string | null; brand_name: string | null }

export function useBooks() {
  const [books, setBooks] = useState<Book[]>([]);
  useEffect(() => {
    supabase.from('catalogue_book_list').select('id, title, edition, brand_name, active').eq('active', true).order('title')
      .then(({ data }) => setBooks((data as Book[]) || []));
  }, []);
  return books;
}

export function useMyFirstName() {
  const { session } = useStore();
  const [name, setName] = useState('');
  useEffect(() => {
    const id = session?.user?.id; if (!id) return;
    supabase.from('profiles').select('full_name').eq('id', id).maybeSingle()
      .then(({ data }) => setName(((data?.full_name as string) || '').split(' ')[0]));
  }, [session?.user?.id]);
  return name;
}

/** One contact on the list: why they matter, ways to reach them, and what happened. */
export function ReconnectItem({ r, books, me, onDone }: { r: ReconnectRow; books: Book[]; me: string; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [kind, setKind] = useState<'call' | 'whatsapp' | 'email' | 'visit'>('call');
  const [outcome, setOutcome] = useState('');
  const [note, setNote] = useState('');
  const [next, setNext] = useState('');
  const [book, setBook] = useState(books[0]?.id || '');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const full = !!r.phone && !r.phone.includes('•');

  const shareLink = async () => {
    if (!book) return undefined;
    const { data, error } = await supabase.rpc('os_share_make', { p_kind: 'book', p_ref: book, p_lead: null });
    if (error) { setErr(rpcError(error)); return undefined; }
    return `${window.location.origin}/s/${data as string}`;
  };
  const sendWhatsApp = async () => {
    setErr('');
    const link = books.length ? await shareLink() : undefined;
    const href = waHref(r.phone, reconnectMessage(r, me, link));
    if (href) window.open(href, '_blank');
    setKind('whatsapp'); setOutcome('sent_info'); setOpen(true);
  };
  const sendEmail = async () => {
    setErr('');
    const link = books.length ? await shareLink() : undefined;
    const subject = isCollaborator(r.kind) ? 'New collections from Minimal Stroke' : 'Something new from Minimal Stroke';
    window.location.href = `mailto:${r.email}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(reconnectMessage(r, me, link))}`;
    setKind('email'); setOutcome('sent_info'); setOpen(true);
  };
  const save = async () => {
    setErr('');
    if (!outcome) return setErr('Choose what happened.');
    setBusy(true);
    const { error } = await supabase.rpc('os_reconnect_log', {
      p_target: r.id, p_kind: kind, p_outcome: outcome, p_note: note || null, p_next_on: next || null,
    });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    setOpen(false); setOutcome(''); setNote(''); setNext('');
    onDone();
  };

  const due = r.next_on && r.next_on <= new Date().toISOString().slice(0, 10);
  return (
    <li className="py-3">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-2">
            <span className="truncate text-sm font-bold text-ms-ink">{reconnectName(r)}</span>
            <Badge tone={isCollaborator(r.kind) ? 'accent' : 'neutral'}>{KIND_LABEL[r.kind] || 'Contact'}</Badge>
            {due && r.attempts > 0 && <Badge tone="warn">Promised call</Badge>}
            {r.status === 'talking' && <Badge tone="ok">Talking</Badge>}
          </div>
          <div className="truncate text-xs text-ms-muted">{[r.company, r.city].filter(Boolean).join(' · ')}</div>
          <div className="text-xs text-ms-muted">{reconnectWhy(r, moneyShort)}</div>
          {r.last_outcome && r.last_outcome !== 'assigned' && (
            <div className="text-xs text-ms-muted">Last time: {OUTCOME_LABEL[r.last_outcome] || r.last_outcome}{r.last_note ? ` — ${r.last_note}` : ''}</div>
          )}
        </div>
        <div className="flex shrink-0 flex-wrap gap-1.5">
          {full && <a href={telHref(r.phone)} onClick={() => { setKind('call'); setOpen(true); }}><Button size="sm" variant="ghost">Call</Button></a>}
          {full && <Button size="sm" variant="ghost" onClick={sendWhatsApp}>WhatsApp</Button>}
          {r.email && !r.email.includes('•') && <Button size="sm" variant="ghost" onClick={sendEmail}>Email</Button>}
          {!full && r.phone && <span className="text-xs text-ms-muted">{r.phone}</span>}
          <Button size="sm" variant="soft" onClick={() => setOpen((o) => !o)}>What happened?</Button>
        </div>
      </div>
      {open && (
        <div className="mt-2 space-y-2 rounded-ms border border-ms-line bg-ms-surface-2 p-3">
          {books.length > 1 && (
            <label className="flex items-center gap-2 text-xs text-ms-muted">Catalogue to send
              <select value={book} onChange={(e) => setBook(e.target.value)} className="rounded-ms border border-ms-line bg-ms-surface px-2 py-1 text-xs">
                {books.map((b) => <option key={b.id} value={b.id}>{b.title}{b.edition ? ` (${b.edition})` : ''}</option>)}
              </select>
            </label>
          )}
          <div className="flex flex-wrap gap-1.5">
            {(['call', 'whatsapp', 'email', 'visit'] as const).map((k) => (
              <button key={k} onClick={() => setKind(k)}
                className={`rounded-ms border px-2.5 py-1 text-xs font-semibold ${kind === k ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted'}`}>
                {k === 'call' ? 'Call' : k === 'whatsapp' ? 'WhatsApp' : k === 'email' ? 'Email' : 'Visit'}
              </button>
            ))}
          </div>
          <div className="flex flex-wrap gap-1.5">
            {OUTCOMES.map((o) => (
              <button key={o.code} onClick={() => setOutcome(o.code)} title={o.hint}
                className={`rounded-ms border px-2.5 py-1 text-xs font-semibold ${outcome === o.code ? 'border-ms-accent bg-ms-accent-soft text-ms-accent' : 'border-ms-line text-ms-muted'}`}>
                {o.label}
              </button>
            ))}
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="A short note (what they said)" className="min-w-[12rem] flex-1" />
            {(outcome === 'call_back' || outcome === 'interested' || outcome === 'sent_info') && (
              <Input type="date" value={next} min={new Date().toISOString().slice(0, 10)} onChange={(e) => setNext(e.target.value)} className="w-auto" />
            )}
            <Button size="sm" onClick={save} disabled={busy}>{busy ? 'Saving…' : 'Save'}</Button>
          </div>
          {outcome === 'interested' && (
            <p className="text-xs text-ms-muted">
              Have a real requirement? <Link href={`/sales/leads/new?reconnect=${r.id}`} className="font-semibold text-ms-accent hover:underline">Make the enquiry</Link>.
              It goes to your pipeline as a normal enquiry and counts for the win-back bonus when it becomes an order.
            </p>
          )}
          {err && <p className="text-xs text-ms-bad">{err}</p>}
        </div>
      )}
    </li>
  );
}

export function ScoreLine({ s }: { s: ReconnectScore }) {
  return (
    <div className="grid grid-cols-4 gap-2 rounded-ms bg-ms-surface-2 p-2 text-center">
      {[
        ['Contacted', String(s.contacted)], ['Enquiries', String(s.enquiries)], ['Won back', String(s.wins)], ['Bonus', money(s.bonus)],
      ].map(([l, v]) => (
        <div key={l}><div className="text-sm font-bold text-ms-ink">{v}</div><div className="text-[11px] text-ms-muted">{l}</div></div>
      ))}
    </div>
  );
}

/** Sales day card: today's Reconnect contacts and this month's score. */
export default function ReconnectCard() {
  const books = useBooks();
  const me = useMyFirstName();
  const [rows, setRows] = useState<ReconnectRow[] | null>(null);
  const [done, setDone] = useState(0);
  const [per, setPer] = useState(5);
  const [score, setScore] = useState<ReconnectScore | null>(null);
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    const [r, s] = await Promise.all([supabase.rpc('os_reconnect_rows'), supabase.rpc('os_reconnect_score')]);
    if (r.error) { setError(rpcError(r.error)); setRows([]); return; }
    const d = r.data as { rows: ReconnectRow[]; done_today: number; per_day: number };
    setRows(d.rows); setDone(d.done_today); setPer(d.per_day);
    if (!s.error) setScore(s.data as ReconnectScore);
  }, []);
  useEffect(() => { load(); }, [load]);
  if (rows === null) return null;
  if (!error && rows.length === 0 && !score?.on_list && !score?.wins) return null;
  return (
    <Card title="Reconnect: win back quiet clients" icon={<HeartHandshake />}
      subtitle={score ? `${done} of ${per} done today · ₹${(score.bonus_each || 1000).toLocaleString('en-IN')} for each win-back order of ${moneyShort(score.bonus_min_order)}+` : undefined}
      actions={<Link href="/sales/reconnect" className="text-xs font-bold text-ms-accent hover:underline">My full list</Link>}>
      {error && <Notice tone="bad">{error}</Notice>}
      {score && <ScoreLine s={score} />}
      {rows.length === 0 ? (
        <EmptyState icon={<CheckCircle2 />} title="Today's Reconnect calls are done">New names come tomorrow. Well done.</EmptyState>
      ) : (
        <ul className="divide-y divide-ms-line/70">
          {rows.map((r) => <ReconnectItem key={r.id} r={r} books={books} me={me} onDone={load} />)}
        </ul>
      )}
      {books.length === 0 && rows.length > 0 && (
        <p className="mt-2 text-xs text-ms-muted">Tip: once Marketing uploads the catalogues and company profile in the Sales kit, WhatsApp and email include a link to them.</p>
      )}
    </Card>
  );
}
