'use client';

// Announcements: post to everyone or chosen departments and branches, in English, Hindi or Marathi. Policies can ask for
// "I have read and agree". HR sees who has not read it yet.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';

interface Ann { id: string; title: string; body: string; language: string; departments: string[]; branches: string[]; needs_agree: boolean; posted_by: string | null; created_at: string; audience: number | null; reads: number | null; agreed: number | null }

export default function AnnouncementsPage() {
  const [rows, setRows] = useState<Ann[]>([]);
  const [f, setF] = useState<{ title: string; body: string; language: string; departments: string; branches: string; needs_agree: boolean }>({ title: '', body: '', language: 'en', departments: '', branches: '', needs_agree: false });
  const [unread, setUnread] = useState<Record<string, { full_name: string; department: string | null }[]>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => { const { data } = await supabase.from('announcement_list').select('*').order('created_at', { ascending: false }).limit(100); setRows((data as Ann[]) || []); }, []);
  useEffect(() => { load(); }, [load]);
  const split = (s: string) => s.split(',').map((x) => x.trim()).filter(Boolean);
  const post = async () => {
    setMsg(null);
    const { data, error } = await supabase.rpc('os_announcement_post', { p: { ...f, departments: split(f.departments), branches: split(f.branches) } });
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: `Sent to ${data} people.` }); setF({ title: '', body: '', language: 'en', departments: '', branches: '', needs_agree: false }); load();
  };
  const showUnread = async (id: string) => {
    if (unread[id]) { const u = { ...unread }; delete u[id]; setUnread(u); return; }
    const { data } = await supabase.rpc('os_announcement_unread', { p_id: id });
    setUnread({ ...unread, [id]: (data as { full_name: string; department: string | null }[]) || [] });
  };
  return (
    <>
      <PageHeader title="Announcements" subtitle="Tell everyone, or chosen departments and branches. Each person gets an alert and a card on My page until they read it; policies can ask them to agree." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card title="New announcement" className="mb-4">
        <div className="grid gap-2">
          <div className="grid items-end gap-2 sm:grid-cols-4">
            <Field label="Title"><Input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} /></Field>
            <Field label="Language"><Select value={f.language} onChange={(e) => setF({ ...f, language: e.target.value })}><option value="en">English</option><option value="hi">Hindi</option><option value="mr">Marathi</option></Select></Field>
            <Field label="Departments" hint="Comma separated; empty = everyone"><Input value={f.departments} placeholder="Sales, Factory" onChange={(e) => setF({ ...f, departments: e.target.value })} /></Field>
            <Field label="Branches" hint="Comma separated; empty = all"><Input value={f.branches} onChange={(e) => setF({ ...f, branches: e.target.value })} /></Field>
          </div>
          <textarea className="min-h-28 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" placeholder="Message" value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} />
          <div className="flex items-center gap-4"><Toggle checked={f.needs_agree} onChange={(v) => setF({ ...f, needs_agree: v })} label="Ask people to agree (for policies)" /><Button onClick={post}>Send</Button></div>
        </div>
      </Card>
      <Card title="Sent">
        {rows.length === 0 && <p className="text-sm text-ms-muted">Nothing sent yet.</p>}
        {rows.map((a) => (
          <div key={a.id} className="border-b border-ms-line py-2 last:border-0">
            <div className="flex flex-wrap items-center gap-2">
              <div className="min-w-56 flex-1"><p className="font-medium">{a.title}</p><p className="text-xs text-ms-muted">{[a.posted_by, when(a.created_at), a.departments.length ? a.departments.join(', ') : 'Everyone', a.branches.join(', ')].filter(Boolean).join(' · ')}</p></div>
              {a.needs_agree && <Badge tone="accent">Needs agreement</Badge>}
              {a.audience != null && <span className="text-sm">{a.needs_agree ? a.agreed : a.reads} of {a.audience} {a.needs_agree ? 'agreed' : 'read'}</span>}
              <Button size="sm" variant="ghost" onClick={() => showUnread(a.id)}>{unread[a.id] ? 'Hide' : 'Who has not'}</Button>
            </div>
            <p className="mt-1 whitespace-pre-line text-sm text-ms-muted">{a.body}</p>
            {unread[a.id] && <p className="mt-1 text-sm">{unread[a.id].length === 0 ? 'Everyone has.' : unread[a.id].map((p) => p.full_name).join(', ')}</p>}
          </div>
        ))}
      </Card>
    </>
  );
}
