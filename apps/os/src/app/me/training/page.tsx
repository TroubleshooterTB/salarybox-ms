'use client';

// My training: the short videos and how-tos for my role. Must-watch ones first; tick each when done.
import Link from 'next/link';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { Badge, Button, Card, EmptyState, Notice, PageHeader } from '@ms/ui/components';
import { BookOpen, CheckCircle2, Circle, ExternalLink, PlayCircle } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { areaLabel, embedUrl, KIND } from '@/lib/training';

interface Item { id: string; title: string; kind: string; url: string | null; body: string | null; area: string | null; must: boolean; minutes: number | null; done_at: string | null }
interface Mine { role: string | null; role_name: string | null; has_role_guide: boolean; can_edit: boolean; items: Item[] }

export default function MyTraining() {
  const [d, setD] = useState<Mine | null>(null);
  const [open, setOpen] = useState<string | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_training_mine');
    if (error) return setErr(rpcError(error));
    setD(data as Mine);
  }, []);
  useEffect(() => { load(); }, [load]);
  const groups = useMemo(() => {
    const g = new Map<string, Item[]>();
    (d?.items || []).filter((i) => !i.must).forEach((i) => { const k = areaLabel(i.area); g.set(k, [...(g.get(k) || []), i]); });
    return [...g.entries()].sort((a, b) => a[0].localeCompare(b[0]));
  }, [d]);
  if (err) return <Notice tone="bad">{err}</Notice>;
  if (!d) return <p className="text-sm text-ms-muted">Loading…</p>;

  const must = d.items.filter((i) => i.must);
  const mustDone = must.filter((i) => i.done_at).length;
  const tick = async (i: Item) => {
    const { error } = await supabase.rpc('os_training_done_set', { p_item: i.id, p_done: !i.done_at });
    if (error) return setErr(rpcError(error));
    load();
  };
  const row = (i: Item) => {
    const emb = embedUrl(i.url);
    const isOpen = open === i.id;
    return (
      <li key={i.id} className="border-b border-ms-line/60 py-2 last:border-0">
        <div className="flex items-start gap-3">
          <button onClick={() => tick(i)} title={i.done_at ? 'Mark as not done' : 'Mark as done'} className="mt-0.5">
            {i.done_at ? <CheckCircle2 className="h-5 w-5 text-ms-ok" /> : <Circle className="h-5 w-5 text-ms-muted" />}
          </button>
          <div className="min-w-0 flex-1">
            <button className="text-left text-sm font-medium hover:underline" onClick={() => setOpen(isOpen ? null : i.id)}>{i.title}</button>
            <div className="text-xs text-ms-muted">{KIND[i.kind] || i.kind}{i.minutes ? ` · ${i.minutes} min` : ''}{i.area ? ` · ${areaLabel(i.area)}` : ''}</div>
            {isOpen && (
              <div className="mt-2 space-y-2">
                {emb && <div className="aspect-video w-full max-w-2xl overflow-hidden rounded-ms border border-ms-line"><iframe src={emb} className="h-full w-full" allow="autoplay; fullscreen" allowFullScreen title={i.title} /></div>}
                {i.body && <div className="whitespace-pre-wrap rounded-ms bg-ms-surface-2 p-3 text-sm">{i.body}</div>}
                <div className="flex flex-wrap gap-2">
                  {i.url && <a href={i.url} target="_blank" rel="noreferrer" className="inline-flex items-center gap-1 text-xs text-ms-accent hover:underline"><ExternalLink className="h-3 w-3" />Open {emb ? 'in a new tab' : 'the link'}</a>}
                  {i.area && i.area.startsWith('/') && <Link href={i.area} className="text-xs text-ms-accent hover:underline">Go to that screen</Link>}
                  {!i.done_at && <Button size="sm" variant="ghost" onClick={() => tick(i)}>Done, I&apos;ve watched it</Button>}
                </div>
              </div>
            )}
          </div>
          {i.kind === 'video' ? <PlayCircle className="h-4 w-4 shrink-0 text-ms-muted" /> : <BookOpen className="h-4 w-4 shrink-0 text-ms-muted" />}
        </div>
      </li>
    );
  };

  return (
    <>
      <PageHeader title="My training" subtitle={`Short videos and how-tos for ${d.role_name || 'your role'}. Tick each one when you have done it.`}
        actions={d.can_edit ? <Link href="/team/training"><Button size="sm" variant="ghost">Edit the library</Button></Link> : undefined} />
      {d.has_role_guide && <div className="mb-4"><Notice tone="neutral">Start with <Link className="font-medium text-ms-accent hover:underline" href="/me/role">My role</Link>: what your job is for, your daily work and how it is measured.</Notice></div>}
      {d.items.length === 0 ? (
        <EmptyState icon={<BookOpen />} title="Nothing here yet">HR is adding videos and how-tos. You will see the ones for your role here.</EmptyState>
      ) : (
        <div className="space-y-5">
          {must.length > 0 && (
            <Card title="Must watch" subtitle={`${mustDone} of ${must.length} done`}
              actions={<Badge tone={mustDone === must.length ? 'ok' : 'warn'}>{mustDone === must.length ? 'All done' : `${must.length - mustDone} left`}</Badge>}>
              <div className="mb-2 h-1.5 overflow-hidden rounded bg-ms-surface-2"><div className="h-full bg-ms-ok" style={{ width: `${Math.round((mustDone / must.length) * 100)}%` }} /></div>
              <ul>{must.map(row)}</ul>
            </Card>
          )}
          {groups.map(([g, items]) => <Card key={g} title={g}><ul>{items.map(row)}</ul></Card>)}
        </div>
      )}
    </>
  );
}
