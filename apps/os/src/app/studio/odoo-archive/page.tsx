'use client';

// Odoo archive: what Odoo held that has no live place in the ERP — projects and their tasks (with their files),
// calendar meetings not tied to a lead, and notes written on contacts. Read-only, searchable. Lead notes are on each
// lead's activity log and quote notes on each quote, so they are not repeated here.
import { useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { errorText } from '@/lib/os';
import { when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';

interface Row { id: string; kind: string; title: string | null; body: string | null; stage: string | null; people: string | null;
  starts_at: string | null; ends_at: string | null; parent_id: string | null; contact_name: string | null; project_title: string | null }

const KINDS: Record<string, string> = { project: 'Projects', task: 'Tasks', meeting: 'Meetings', contact_note: 'Notes on contacts' };
const PAGE = 50;

export default function OdooArchivePage() {
  const [kind, setKind] = useState('task');
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<Row[]>([]);
  const [more, setMore] = useState(false);
  const [open, setOpen] = useState<string | null>(null);
  const [error, setError] = useState('');

  async function load(append = false) {
    let req = supabase.from('odoo_archive_list').select('id, kind, title, body, stage, people, starts_at, ends_at, parent_id, contact_name, project_title')
      .eq('kind', kind).order('starts_at', { ascending: false, nullsFirst: false }).range(append ? rows.length : 0, (append ? rows.length : 0) + PAGE - 1);
    const term = q.trim().replace(/[%,()]/g, ' ');
    if (term) req = req.or(`title.ilike.%${term}%,body.ilike.%${term}%,people.ilike.%${term}%,contact_name.ilike.%${term}%,project_title.ilike.%${term}%`);
    const { data, error: e } = await req;
    if (e) { setError(errorText(e)); return; }
    const got = (data as Row[]) || [];
    setRows(append ? [...rows, ...got] : got);
    setMore(got.length === PAGE);
  }
  useEffect(() => { load(); }, [kind]); // eslint-disable-line react-hooks/exhaustive-deps

  return (
    <div>
      <PageHeader title="Odoo archive" subtitle="Old projects, tasks, meetings and contact notes brought over from Odoo, to look things up. Nothing here can be changed." />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="mb-4 flex flex-wrap items-end gap-2">
        <Select value={kind} onChange={(e) => setKind(e.target.value)}>
          {Object.entries(KINDS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </Select>
        <Input placeholder="Search title, text, people, customer or project" value={q} onChange={(e) => setQ(e.target.value)}
          onKeyDown={(e) => { if (e.key === 'Enter') load(); }} className="min-w-72" />
        <Button variant="ghost" onClick={() => load()}>Search</Button>
      </div>
      {rows.length === 0 ? <p className="text-sm text-ms-muted">Nothing found.</p> : (
        <div className="space-y-2">
          {rows.map((r) => (
            <Card key={r.id}>
              <button type="button" className="w-full text-left" onClick={() => setOpen(open === r.id ? null : r.id)}>
                <div className="flex flex-wrap items-center gap-2">
                  <span className="font-semibold">{r.title || '(no title)'}</span>
                  {r.stage && <Badge>{r.stage}</Badge>}
                  {r.project_title && <span className="text-xs text-ms-muted">in {r.project_title}</span>}
                  {r.contact_name && <span className="text-xs text-ms-muted">· {r.contact_name}</span>}
                </div>
                <div className="text-xs text-ms-muted">
                  {r.starts_at ? when(r.starts_at) : 'No date'}{r.ends_at && r.kind === 'meeting' ? ` – ${when(r.ends_at)}` : ''}
                  {r.people ? ` · ${r.people}` : ''}
                </div>
              </button>
              {open === r.id && (
                <div className="mt-3 space-y-3 border-t border-ms-line pt-3">
                  {r.body ? <p className="whitespace-pre-wrap text-sm">{r.body}</p> : <p className="text-sm text-ms-muted">No text.</p>}
                  {r.kind === 'task' && <Attachments entityType="odoo_archive" entityId={r.id} canAdd={false} canRemove={false} title="Files on this task" emptyText="No files." />}
                </div>
              )}
            </Card>
          ))}
          {more && <Button variant="ghost" onClick={() => load(true)}>Show more</Button>}
        </div>
      )}
    </div>
  );
}
