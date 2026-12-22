'use client';

// Job descriptions: one per role and version, signed in order by the person, their team leader, the GM and the MD.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { STEP, usePeople } from '@/lib/hr';

interface Doc { id: string; title: string; version: string; role_name: string | null; role_template_id: string | null; active: boolean; people: number; fully_signed: number; body: string | null }
interface Sign { jd_id: string; title: string; version: string; profile_id: string; person: string; department: string | null; complete: boolean; next_sig: string | null; next_step: string | null; steps: { id: string; step: string; signed_name: string | null; signed_at: string | null; signer: string | null }[] }

export default function JdPage() {
  const people = usePeople();
  const [docs, setDocs] = useState<Doc[]>([]);
  const [signs, setSigns] = useState<Sign[]>([]);
  const [roles, setRoles] = useState<{ id: string; name: string }[]>([]);
  const [hr, setHr] = useState(false);
  const [f, setF] = useState<Record<string, string>>({});
  const [show, setShow] = useState(false);
  const [who, setWho] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const load = useCallback(async () => {
    const [d, s, r, h] = await Promise.all([
      supabase.from('jd_document_list').select('*').order('title'),
      supabase.from('jd_signing_list').select('*').order('person'),
      supabase.from('role_templates').select('id, name').eq('is_active', true).eq('user_type', 'staff').order('name'),
      supabase.rpc('os_hr_staff', {}),
    ]);
    setDocs((d.data as Doc[]) || []); setSigns((s.data as Sign[]) || []); setRoles((r.data as { id: string; name: string }[]) || []); setHr(!!h.data);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };
  const pending = signs.filter((s) => !s.complete);

  return (
    <>
      <PageHeader title="Job descriptions" subtitle="Each role's duties and targets, signed in order by the person, their team leader, the GM and the MD. A signed version is never changed; make a new version instead." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="mb-4 grid gap-3 sm:grid-cols-3">
        <Stat label="Job descriptions" value={String(docs.filter((d) => d.active).length)} />
        <Stat label="Fully signed" value={String(signs.filter((s) => s.complete).length)} />
        <Stat label="Waiting for a signature" value={String(pending.length)} />
      </div>
      <Card title="Versions" className="mb-4" actions={hr ? <Button size="sm" variant="ghost" onClick={() => setShow(!show)}>{show ? 'Close' : 'Add a job description'}</Button> : undefined}>
        {show && (
          <div className="mb-3 grid gap-2">
            <div className="grid items-end gap-2 sm:grid-cols-3">
              <Field label="Title"><Input value={f.title || ''} placeholder="Field Sales Executive" onChange={(e) => setF({ ...f, title: e.target.value })} /></Field>
              <Field label="For the role"><Select value={f.role_template_id || ''} onChange={(e) => setF({ ...f, role_template_id: e.target.value })}><option value="">—</option>{roles.map((r) => <option key={r.id} value={r.id}>{r.name}</option>)}</Select></Field>
              <Field label="Version"><Input value={f.version || '1.0'} onChange={(e) => setF({ ...f, version: e.target.value })} /></Field>
            </div>
            <Field label="Text (purpose, duties, targets)" hint="Paste from the signed JD pack. A new version for the same role replaces the old one for new signings.">
              <textarea className="min-h-40 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" value={f.body || ''} onChange={(e) => setF({ ...f, body: e.target.value })} />
            </Field>
            <div><Button onClick={() => run(() => supabase.rpc('os_jd_save', { p: f }), 'Saved.').then(() => { setF({}); setShow(false); })}>Save</Button></div>
          </div>
        )}
        {docs.length === 0 && <p className="text-sm text-ms-muted">None yet.</p>}
        {docs.map((d) => (
          <div key={d.id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
            <div className="min-w-56 flex-1"><p className="font-medium">{d.title} <span className="text-xs text-ms-muted">v{d.version}</span></p><p className="text-xs text-ms-muted">{d.role_name || 'No role linked'} · {d.fully_signed} of {d.people} fully signed</p></div>
            {!d.active && <Badge>Old version</Badge>}
            {hr && d.active && (
              <>
                <Select value={who[d.id] || ''} onChange={(e) => setWho({ ...who, [d.id]: e.target.value })}><option value="">Send to a person…</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select>
                <Button size="sm" variant="ghost" onClick={() => run(() => supabase.rpc('os_jd_request', { p_profile: who[d.id] || null, p_jd: d.id }), 'Sent for signing.')}>Send</Button>
              </>
            )}
          </div>
        ))}
      </Card>
      <Card title="Signatures">
        {signs.length === 0 && <p className="text-sm text-ms-muted">Nothing sent for signing yet.</p>}
        {signs.map((s) => (
          <div key={s.jd_id + s.profile_id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
            <div className="min-w-48 flex-1"><p className="font-medium">{s.person}</p><p className="text-xs text-ms-muted">{s.title} v{s.version}</p></div>
            {s.steps.map((st) => (
              <span key={st.id} className={`rounded-md border px-2 py-1 text-xs ${st.signed_at ? 'border-ms-ok text-ms-ok' : st.step === s.next_step ? 'border-ms-warn text-ms-warn' : 'border-ms-line text-ms-muted'}`}>
                {STEP[st.step]}{st.signed_at ? ` ✓ ${shortDate(st.signed_at)}` : st.step === s.next_step ? ' — next' : ''}
              </span>
            ))}
          </div>
        ))}
        <p className="mt-2 text-xs text-ms-muted">Each person signs from My page; the next signer is told automatically.</p>
      </Card>
    </>
  );
}
