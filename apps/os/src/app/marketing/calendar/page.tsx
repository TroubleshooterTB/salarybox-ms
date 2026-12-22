'use client';

// Post calendar: what goes out on which page and day. Marketing drafts, the GM approves, Marketing marks it posted.
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, useSalesSettings } from '@/lib/sales';
import { POST_CHANNEL, POST_STATUS, useMarketingRole } from '@/lib/marketing';

interface Post {
  id: string; brand_id: string | null; brand_name: string | null; channel: string; planned_for: string; title: string; caption: string | null;
  status: string; decision_note: string | null; published_url: string | null; owner_name: string | null; approved_by_name: string | null;
}

function iso(d: Date) { return d.toISOString().slice(0, 10); }
function mondayOf(d: Date) { const x = new Date(d); x.setHours(12, 0, 0, 0); x.setDate(x.getDate() - ((x.getDay() + 6) % 7)); return x; }

export default function CalendarPage() {
  const role = useMarketingRole();
  const settings = useSalesSettings();
  const [start, setStart] = useState(() => mondayOf(new Date()));
  const [posts, setPosts] = useState<Post[]>([]);
  const [edit, setEdit] = useState<Partial<Post> | null>(null);
  const [note, setNote] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const days = useMemo(() => Array.from({ length: 14 }, (_, i) => { const d = new Date(start); d.setDate(d.getDate() + i); return d; }), [start]);

  const load = useCallback(async () => {
    const { data } = await supabase.from('content_post_list').select('*').gte('planned_for', iso(days[0])).lte('planned_for', iso(days[13])).order('planned_for');
    setPosts((data as Post[]) || []);
  }, [days]);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string, after?: () => void) => {
    setMsg(null);
    const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); after?.(); load(); }
  };
  const move = (id: string, status: string, extra: Record<string, unknown> = {}, ok = 'Done.') =>
    run(() => supabase.rpc('os_post_move', { p_id: id, p_status: status, p_note: null, p_url: null, ...extra }), ok);
  const waiting = posts.filter((p) => p.status === 'to_approve');
  const shift = (n: number) => { const d = new Date(start); d.setDate(d.getDate() + n); setStart(d); };

  return (
    <>
      <PageHeader title="Post calendar" subtitle="What goes out on Instagram, Facebook, YouTube and the website, and on which day. The GM approves each post before it goes out." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-3 flex flex-wrap items-center gap-2">
        <Button size="sm" variant="ghost" onClick={() => shift(-14)}>← Earlier</Button>
        <Button size="sm" variant="ghost" onClick={() => setStart(mondayOf(new Date()))}>This week</Button>
        <Button size="sm" variant="ghost" onClick={() => shift(14)}>Later →</Button>
        <span className="text-sm text-ms-muted">{days[0].toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })} – {days[13].toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}</span>
        <span className="flex-1" />
        {role.staff && <Button size="sm" onClick={() => setEdit({ channel: 'instagram', planned_for: iso(new Date()) })}>New post</Button>}
      </div>

      {role.top && waiting.length > 0 && <div className="mb-3"><Notice tone="warn">{waiting.length} post{waiting.length === 1 ? '' : 's'} waiting for your approval.</Notice></div>}

      {edit && (
        <Card title={edit.id ? 'Change post' : 'New post'} className="mb-4">
          <div className="grid gap-3 sm:grid-cols-4">
            <Field label="Title"><Input value={edit.title || ''} placeholder="Diwali swing reel" onChange={(e) => setEdit({ ...edit, title: e.target.value })} /></Field>
            <Field label="Where"><Select value={edit.channel} onChange={(e) => setEdit({ ...edit, channel: e.target.value })}>{Object.entries(POST_CHANNEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Brand"><Select value={edit.brand_id || ''} onChange={(e) => setEdit({ ...edit, brand_id: e.target.value })}><option value="">All brands</option>{settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</Select></Field>
            <Field label="Day"><Input type="date" value={edit.planned_for || ''} onChange={(e) => setEdit({ ...edit, planned_for: e.target.value })} /></Field>
          </div>
          <Field label="Caption"><textarea className="mt-1 min-h-24 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" value={edit.caption || ''} onChange={(e) => setEdit({ ...edit, caption: e.target.value })} /></Field>
          <div className="mt-3 flex gap-2">
            <Button onClick={() => run(() => supabase.rpc('os_post_save', { p: edit }), edit.id ? 'Saved. An approved post goes back for approval when changed.' : 'Post added.', () => setEdit(null))}>Save</Button>
            <Button variant="ghost" onClick={() => setEdit(null)}>Close</Button>
          </div>
        </Card>
      )}

      <div className="grid gap-2 sm:grid-cols-7">
        {days.map((d) => {
          const day = iso(d); const list = posts.filter((p) => p.planned_for === day); const isToday = day === iso(new Date());
          return (
            <div key={day} className={`min-h-28 rounded-md border p-2 ${isToday ? 'border-ms-accent' : 'border-ms-line'} bg-ms-surface`}>
              <p className="mb-1 text-xs font-semibold text-ms-muted">{d.toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' })}</p>
              {list.map((p) => (
                <div key={p.id} className="mb-2 rounded border border-ms-line bg-ms-surface-2 p-2 text-xs">
                  <p className="font-semibold text-ms-ink">{p.title}</p>
                  <p className="text-ms-muted">{POST_CHANNEL[p.channel]}{p.brand_name ? ` · ${p.brand_name}` : ''}</p>
                  <div className="mt-1"><Badge tone={POST_STATUS[p.status]?.tone}>{POST_STATUS[p.status]?.label}</Badge></div>
                  {p.decision_note && p.status === 'changes' && <p className="mt-1 text-ms-bad">{p.decision_note}</p>}
                  {p.caption && <p className="mt-1 line-clamp-3 text-ms-muted">{p.caption}</p>}
                  <div className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1">
                    {role.staff && ['draft', 'changes', 'approved'].includes(p.status) && <button type="button" className="text-xs font-semibold text-ms-muted underline hover:text-ms-accent" onClick={() => setEdit(p)}>Change</button>}
                    {role.staff && ['draft', 'changes'].includes(p.status) && <button type="button" className="text-xs font-semibold text-ms-accent underline" onClick={() => move(p.id, 'to_approve', {}, 'Sent to the GM.')}>Send to GM</button>}
                    {role.top && p.status === 'to_approve' && <>
                      <Button size="sm" onClick={() => move(p.id, 'approved', {}, 'Approved.')}>Approve</Button>
                      <Input value={note[p.id] || ''} placeholder="What to change" onChange={(e) => setNote({ ...note, [p.id]: e.target.value })} />
                      <Button size="sm" variant="ghost" onClick={() => move(p.id, 'changes', { p_note: note[p.id] || '' }, 'Sent back.')}>Ask changes</Button>
                    </>}
                    {role.staff && p.status === 'approved' && <>
                      <Input value={note['u' + p.id] || ''} placeholder="Link to the post" onChange={(e) => setNote({ ...note, ['u' + p.id]: e.target.value })} />
                      <Button size="sm" variant="ghost" onClick={() => move(p.id, 'published', { p_url: note['u' + p.id] || null }, 'Marked posted.')}>Mark posted</Button>
                    </>}
                    {p.published_url && <a href={p.published_url} target="_blank" rel="noreferrer" className="text-ms-accent underline">Open post</a>}
                  </div>
                </div>
              ))}
            </div>
          );
        })}
      </div>
      <p className="mt-3 text-xs text-ms-muted">Posting itself is done in Instagram or Facebook; mark it posted here with the link so the calendar stays the record.</p>
    </>
  );
}
