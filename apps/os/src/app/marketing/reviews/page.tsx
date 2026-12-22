'use client';

// Google reviews: each review with a reply drafted from its stars; low ratings alert Marketing and Operations at once.
// Until Google Business Profile is connected, reviews are added here by hand and the reply is pasted into Google.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { copyText } from '@/lib/salesTools';
import { rpcError, useSalesSettings } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { stars, useMarketingRole } from '@/lib/marketing';

interface Review {
  id: string; reviewer: string; rating: number; body: string | null; reviewed_on: string; showroom_name: string | null; brand_name: string | null;
  customer_name: string | null; reply_draft: string | null; reply: string | null; status: string; replied_at: string | null;
}

export default function ReviewsPage() {
  const role = useMarketingRole();
  const settings = useSalesSettings();
  const [rows, setRows] = useState<Review[]>([]);
  const [showrooms, setShowrooms] = useState<{ id: string; name: string }[]>([]);
  const [tab, setTab] = useState<'new' | 'all'>('new');
  const [reply, setReply] = useState<Record<string, string>>({});
  const [f, setF] = useState<Record<string, string>>({ rating: '5' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const { data } = await supabase.from('google_review_list').select('*').order('reviewed_on', { ascending: false }).limit(300);
    setRows((data as Review[]) || []);
  }, []);
  useEffect(() => { load(); supabase.from('showroom_list').select('id, name').eq('active', true).order('name').then(({ data }) => setShowrooms(data || [])); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string, after?: () => void) => {
    setMsg(null);
    const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); after?.(); load(); }
  };
  const avg = rows.length ? rows.reduce((a, r) => a + r.rating, 0) / rows.length : 0;
  const recent = rows.filter((r) => Date.now() - new Date(r.reviewed_on).getTime() < 30 * 864e5);
  const list = rows.filter((r) => tab === 'all' || r.status === 'new');

  return (
    <>
      <PageHeader title="Google reviews" subtitle="Every review with a reply ready to paste into Google. Reviews of 3 stars or less alert Marketing and Operations straight away." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-4">
        <Stat label="Average rating" value={avg ? avg.toFixed(1) + ' ★' : '—'} note={`${rows.length} reviews`} />
        <Stat label="Last 30 days" value={String(recent.length)} note={recent.length ? `${(recent.reduce((a, r) => a + r.rating, 0) / recent.length).toFixed(1)} ★ average` : undefined} />
        <Stat label="To reply" value={String(rows.filter((r) => r.status === 'new').length)} />
        <Stat label="3 stars or less" value={String(rows.filter((r) => r.rating <= 3).length)} />
      </div>
      <div className="mb-3 flex gap-2">
        <Button size="sm" variant={tab === 'new' ? 'primary' : 'ghost'} onClick={() => setTab('new')}>To reply</Button>
        <Button size="sm" variant={tab === 'all' ? 'primary' : 'ghost'} onClick={() => setTab('all')}>All</Button>
      </div>
      {list.length === 0 ? <p className="text-sm text-ms-muted">Nothing to reply to.</p> : list.map((r) => (
        <Card key={r.id} className="mb-3" title={`${r.reviewer} · ${stars(r.rating)}`} actions={<span className="text-xs text-ms-muted">{shortDate(r.reviewed_on)}{r.showroom_name ? ` · ${r.showroom_name}` : ''}</span>}>
          {r.body && <p className="mb-2 text-sm">“{r.body}”</p>}
          {r.customer_name && <p className="mb-2 text-xs text-ms-muted">Looks like our customer {r.customer_name}.</p>}
          {r.status === 'replied' ? (
            <div className="rounded-md bg-ms-surface-2 p-2 text-sm"><p className="text-xs text-ms-muted">Our reply</p>{r.reply}</div>
          ) : r.status === 'ignored' ? <Badge>Left without a reply</Badge> : role.staff && (
            <>
              <textarea className="min-h-20 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" value={reply[r.id] ?? r.reply_draft ?? ''} onChange={(e) => setReply({ ...reply, [r.id]: e.target.value })} />
              <div className="mt-2 flex flex-wrap gap-2">
                <Button size="sm" variant="ghost" onClick={async () => { await copyText(reply[r.id] ?? r.reply_draft ?? ''); setMsg({ tone: 'ok', text: 'Reply copied. Paste it in Google.' }); }}>Copy reply</Button>
                <Button size="sm" onClick={() => run(() => supabase.rpc('os_review_reply', { p_id: r.id, p_reply: reply[r.id] ?? r.reply_draft ?? '', p_ignore: false }), 'Marked replied.')}>Mark replied</Button>
                <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_review_reply', { p_id: r.id, p_reply: null, p_ignore: true }), 'Left without a reply.')}>No reply needed</Button>
              </div>
            </>
          )}
        </Card>
      ))}

      {role.staff && (
        <Card title="Add a review" className="mt-4">
          <div className="grid gap-3 sm:grid-cols-4">
            <Field label="Name on Google"><Input value={f.reviewer || ''} onChange={(e) => setF({ ...f, reviewer: e.target.value })} /></Field>
            <Field label="Stars"><Select value={f.rating} onChange={(e) => setF({ ...f, rating: e.target.value })}>{[5, 4, 3, 2, 1].map((n) => <option key={n} value={n}>{stars(n)}</option>)}</Select></Field>
            <Field label="Showroom"><Select value={f.showroom_id || ''} onChange={(e) => setF({ ...f, showroom_id: e.target.value })}><option value="">—</option>{showrooms.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</Select></Field>
            <Field label="Brand"><Select value={f.brand_id || ''} onChange={(e) => setF({ ...f, brand_id: e.target.value })}><option value="">—</option>{settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
          </div>
          <Field label="What they wrote"><textarea className="mt-1 min-h-20 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" value={f.body || ''} onChange={(e) => setF({ ...f, body: e.target.value })} /></Field>
          <div className="mt-3"><Button onClick={() => run(() => supabase.rpc('os_review_add', { p: f }), 'Review added with a reply draft.', () => setF({ rating: '5' }))}>Add review</Button></div>
        </Card>
      )}
    </>
  );
}
