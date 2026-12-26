'use client';

// Training library (HR, GM, MD): add a video link, a written how-to or any link, choose the roles it is for and whether
// it is must-watch. Each person sees theirs on My training; this page shows how many have finished each one.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { Plus, Trash2 } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { areaLabel, embedUrl, KIND } from '@/lib/training';

interface Item { id: string; title: string; kind: string; url: string | null; body: string | null; area: string | null; roles: string[]; must: boolean; minutes: number | null; sort: number; audience: number; done: number }
interface Lib { roles: { code: string; name: string }[]; items: Item[] }
type Form = { id: string; title: string; kind: string; url: string; body: string; area: string; roles: string[]; must: boolean; minutes: string; sort: string };
const blank: Form = { id: '', title: '', kind: 'video', url: '', body: '', area: '', roles: [], must: false, minutes: '', sort: '100' };

export default function TrainingLibrary() {
  const [lib, setLib] = useState<Lib | null>(null);
  const [f, setF] = useState<Form | null>(null);
  const [err, setErr] = useState('');
  const [msg, setMsg] = useState('');
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('os_training_library');
    if (error) return setErr(rpcError(error));
    setLib(data as Lib); setErr('');
  }, []);
  useEffect(() => { load(); }, [load]);
  if (err && !lib) return <Notice tone="bad">{err}</Notice>;
  if (!lib) return <p className="text-sm text-ms-muted">Loading…</p>;
  const roleName = (c: string) => lib.roles.find((r) => r.code === c)?.name || c;

  const save = async (p: Record<string, unknown>, ok: string) => {
    setErr(''); setMsg('');
    const { error } = await supabase.rpc('os_training_save', { p });
    if (error) return setErr(rpcError(error));
    setMsg(ok); setF(null); load();
  };

  return (
    <>
      <PageHeader title="Training library" subtitle="Videos, how-tos and links for each role. People see theirs on My training and tick them done."
        actions={!f ? <Button size="sm" onClick={() => setF({ ...blank })}><Plus className="h-3.5 w-3.5" /> Add</Button> : undefined} />
      {msg && <div className="mb-3"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}

      {f && (
        <Card title={f.id ? 'Change' : 'Add to the library'} className="mb-5">
          <div className="grid gap-3 md:grid-cols-3">
            <Field label="Title"><Input value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} placeholder="Making your first quote" /></Field>
            <Field label="Kind"><Select value={f.kind} onChange={(e) => setF({ ...f, kind: e.target.value })}><option value="video">Video</option><option value="guide">Written how-to</option><option value="link">Other link (PDF, page)</option></Select></Field>
            <Field label="Minutes (optional)"><Input inputMode="numeric" value={f.minutes} onChange={(e) => setF({ ...f, minutes: e.target.value })} /></Field>
            <div className="md:col-span-2"><Field label={f.kind === 'guide' ? 'Link (optional)' : 'Link'} hint="YouTube, Google Drive or Loom videos play inside the page"><Input value={f.url} onChange={(e) => setF({ ...f, url: e.target.value })} placeholder="https://…" /></Field></div>
            <Field label="Screen it is about (optional)" hint="e.g. /sales/quotes"><Input value={f.area} onChange={(e) => setF({ ...f, area: e.target.value })} /></Field>
          </div>
          {(f.kind === 'guide' || f.body) && <div className="mt-3"><Field label="Steps"><textarea className="min-h-32 w-full rounded-ms border border-ms-line bg-transparent p-2 text-sm" value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} placeholder={'1. Open Sales → New quotation\n2. …'} /></Field></div>}
          {f.url && embedUrl(f.url) && <p className="mt-2 text-xs text-ms-ok">This video will play inside the page.</p>}
          <div className="mt-3">
            <div className="mb-1 text-xs font-medium">For which roles <span className="font-normal text-ms-muted">(none ticked = everyone)</span></div>
            <div className="flex max-h-44 flex-wrap gap-1.5 overflow-y-auto">
              {lib.roles.map((r) => {
                const on = f.roles.includes(r.code);
                return <button key={r.code} onClick={() => setF({ ...f, roles: on ? f.roles.filter((x) => x !== r.code) : [...f.roles, r.code] })}
                  className={`rounded-full border px-2.5 py-0.5 text-xs ${on ? 'border-ms-ink bg-ms-ink text-white' : 'border-ms-line hover:bg-ms-surface-2'}`}>{r.name}</button>;
              })}
            </div>
          </div>
          <label className="mt-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={f.must} onChange={(e) => setF({ ...f, must: e.target.checked })} /> Must watch (reminded every Monday until done)</label>
          <div className="mt-3 flex gap-2">
            <Button size="sm" onClick={() => save({ ...f, must: String(f.must) }, 'Saved.')}>Save</Button>
            <Button size="sm" variant="ghost" onClick={() => setF(null)}>Cancel</Button>
          </div>
        </Card>
      )}

      {lib.items.length === 0 ? <p className="text-sm text-ms-muted">Nothing in the library yet. Add the first video or how-to.</p> : (
        <div className="overflow-x-auto rounded-ms border border-ms-line">
          <table className="w-full text-sm">
            <thead className="bg-ms-surface-2 text-left text-xs text-ms-muted"><tr><th className="p-2">Title</th><th className="p-2">For</th><th className="p-2">Finished</th><th className="p-2" /></tr></thead>
            <tbody>
              {lib.items.map((i) => (
                <tr key={i.id} className="border-t border-ms-line/70 align-top">
                  <td className="p-2 text-xs"><b>{i.title}</b> {i.must && <Badge tone="warn">Must watch</Badge>}
                    <div className="text-ms-muted">{KIND[i.kind] || i.kind}{i.minutes ? ` · ${i.minutes} min` : ''}{i.area ? ` · ${areaLabel(i.area)}` : ''}</div></td>
                  <td className="p-2 text-xs">{i.roles.length ? i.roles.map(roleName).join(', ') : 'Everyone'}</td>
                  <td className="p-2 text-xs"><Badge tone={i.audience && i.done >= i.audience ? 'ok' : 'neutral'}>{i.done} of {i.audience}</Badge></td>
                  <td className="whitespace-nowrap p-2 text-xs">
                    <button className="text-ms-accent hover:underline" onClick={() => setF({ id: i.id, title: i.title, kind: i.kind, url: i.url || '', body: i.body || '', area: i.area || '', roles: i.roles, must: i.must, minutes: i.minutes ? String(i.minutes) : '', sort: String(i.sort) })}>Edit</button>
                    <button className="ml-2" title="Remove" onClick={() => { if (confirm(`Remove "${i.title}" from the library?`)) save({ id: i.id, remove: 'true' }, 'Removed.'); }}><Trash2 className="inline h-3.5 w-3.5 text-ms-muted" /></button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  );
}
