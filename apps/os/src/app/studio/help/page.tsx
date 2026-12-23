'use client';

// Help videos: paste a short video link (YouTube, Google Drive…) for a screen. It shows in that screen's Help panel,
// and on every page under it, e.g. /sales covers all Sales screens unless a screen has its own.
import { useEffect, useState } from 'react';
import { Button, Card, Input, Notice, PageHeader } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';

type V = Record<string, { title?: string; url: string }>;
const SUGGEST = ['/home', '/sales', '/sales/leads/new', '/sales/quotes', '/orders', '/production', '/stores', '/dispatch', '/approvals', '/me'];

export default function HelpVideos() {
  const [v, setV] = useState<V>({});
  const [row, setRow] = useState({ path: '', title: '', url: '' });
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  useEffect(() => { supabase.from('os_settings').select('value').eq('key', 'help.videos').maybeSingle().then(({ data }) => setV((data?.value as V) || {})); }, []);
  const save = async (next: V) => {
    const { data: u } = await supabase.auth.getUser();
    const { error } = await supabase.from('os_settings').update({ value: next, updated_at: new Date().toISOString(), updated_by: u.user?.id ?? null }).eq('key', 'help.videos');
    if (error) return setMsg({ tone: 'bad', text: error.message });
    setV(next); setMsg({ tone: 'ok', text: 'Saved' });
  };
  const add = () => {
    const path = '/' + row.path.trim().replace(/^https?:\/\/[^/]+/, '').replace(/^\/+|\/+$/g, '');
    if (path === '/' || !/^https?:\/\//.test(row.url.trim())) return setMsg({ tone: 'bad', text: 'Enter the screen (e.g. /sales) and a full video link starting with https://' });
    save({ ...v, [path]: { title: row.title.trim() || undefined, url: row.url.trim() } }); setRow({ path: '', title: '', url: '' });
  };
  return (
    <>
      <PageHeader title="Help videos" subtitle="A one-minute video per screen, shown when people tap Help on that screen." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card title="Add a video" className="mb-5">
        <div className="grid gap-3 sm:grid-cols-[1fr_1fr_2fr_auto]">
          <Input list="help-paths" value={row.path} onChange={(e) => setRow({ ...row, path: e.target.value })} placeholder="Screen, e.g. /sales" />
          <datalist id="help-paths">{SUGGEST.map((p) => <option key={p} value={p} />)}</datalist>
          <Input value={row.title} onChange={(e) => setRow({ ...row, title: e.target.value })} placeholder="Title (optional)" />
          <Input value={row.url} onChange={(e) => setRow({ ...row, url: e.target.value })} placeholder="https://…" />
          <Button onClick={add}>Add</Button>
        </div>
      </Card>
      <Card title={`Videos (${Object.keys(v).length})`}>
        {Object.keys(v).length === 0 ? <p className="text-sm text-ms-muted">No videos yet. Record a short screen video on a phone, upload it to YouTube (unlisted) or Google Drive, and paste the link here.</p> : (
          <ul className="divide-y divide-ms-line/70">
            {Object.entries(v).sort().map(([k, x]) => (
              <li key={k} className="flex items-center justify-between gap-3 py-2 text-sm">
                <span className="min-w-0"><span className="font-semibold">{k}</span> <span className="text-ms-muted">· {x.title || 'How this screen works'}</span>
                  <a href={x.url} target="_blank" rel="noreferrer" className="block truncate text-xs text-ms-accent">{x.url}</a></span>
                <Button size="sm" variant="ghost" onClick={() => { const n = { ...v }; delete n[k]; save(n); }}>Remove</Button>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </>
  );
}
