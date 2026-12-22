'use client';

// Letters: requests from staff (salary certificate, employment, address proof, experience) and letters HR raises
// itself (confirmation, increment, relieving). Issuing gives a number and writes the text from the person's details.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { LETTER, usePeople } from '@/lib/hr';

interface Letter { id: string; profile_id: string; person: string; department: string | null; kind: string; purpose: string | null; status: string; number: string | null; body: string | null; decision_note: string | null; created_at: string; issued_at: string | null }

export default function LettersPage() {
  const people = usePeople();
  const [rows, setRows] = useState<Letter[]>([]);
  const [edit, setEdit] = useState<Record<string, string>>({});
  const [open, setOpen] = useState<string | null>(null);
  const [nf, setNf] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.from('hr_letter_list').select('*').order('created_at', { ascending: false }).limit(200);
    setRows((data as Letter[]) || []);
  }, []);
  useEffect(() => { load(); }, [load]);
  const run = async (fn: () => PromiseLike<{ error: { message?: string } | null }>, ok: string) => {
    setMsg(null); const { error } = await fn();
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: ok }); load(); }
  };
  const waiting = rows.filter((r) => r.status === 'requested');
  const done = rows.filter((r) => r.status !== 'requested');

  return (
    <>
      <PageHeader title="Letters" subtitle="Salary certificates, experience, relieving, confirmation and increment letters. Issuing numbers the letter and writes it from the person's details; you can change the text first." />
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card title={`Waiting (${waiting.length})`} className="mb-4" actions={<Button size="sm" variant="ghost" onClick={() => setOpen(open === 'new' ? null : 'new')}>{open === 'new' ? 'Close' : 'Raise a letter'}</Button>}>
        {open === 'new' && (
          <div className="mb-3 grid items-end gap-2 sm:grid-cols-4">
            <Field label="For"><Select value={nf.profile_id || ''} onChange={(e) => setNf({ ...nf, profile_id: e.target.value })}><option value="">—</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>
            <Field label="Letter"><Select value={nf.kind || 'relieving'} onChange={(e) => setNf({ ...nf, kind: e.target.value })}>{['relieving', 'experience', 'employment', 'salary_certificate'].map((k) => <option key={k} value={k}>{LETTER[k]}</option>)}</Select></Field>
            <Button onClick={async () => {
              const { error } = await supabase.rpc('os_hr_letter_raise', { p_profile: nf.profile_id || null, p_kind: nf.kind || 'relieving' });
              if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: 'Added to the waiting list.' }); setNf({}); setOpen(null); load(); }
            }}>Add</Button>
          </div>
        )}
        {waiting.length === 0 && <p className="text-sm text-ms-muted">Nothing waiting.</p>}
        {waiting.map((r) => (
          <div key={r.id} className="border-b border-ms-line py-2 last:border-0">
            <div className="flex flex-wrap items-center gap-2">
              <div className="min-w-56 flex-1"><p className="font-medium">{LETTER[r.kind]} · {r.person}</p><p className="text-xs text-ms-muted">{[r.department, r.purpose, `asked ${shortDate(r.created_at)}`].filter(Boolean).join(' · ')}</p></div>
              <Button size="sm" variant="ghost" onClick={() => setOpen(open === r.id ? null : r.id)}>Change text</Button>
              <Button size="sm" onClick={() => run(() => supabase.rpc('os_letter_issue', { p_id: r.id, p_body: edit[r.id] || null, p_decline: null }), 'Issued. The person can download it from My page.')}>Issue</Button>
              <Button size="sm" variant="ghost" onClick={() => { const n = prompt('Why not?'); if (n) run(() => supabase.rpc('os_letter_issue', { p_id: r.id, p_body: null, p_decline: n }), 'Declined.'); }}>Decline</Button>
            </div>
            {open === r.id && <textarea className="mt-2 min-h-32 w-full rounded-md border border-ms-line bg-ms-surface p-2 text-sm" placeholder="Leave empty to use the standard text" value={edit[r.id] || ''} onChange={(e) => setEdit({ ...edit, [r.id]: e.target.value })} />}
          </div>
        ))}
      </Card>
      <Card title="Issued">
        {done.length === 0 && <p className="text-sm text-ms-muted">None yet.</p>}
        {done.map((r) => (
          <div key={r.id} className="flex flex-wrap items-center gap-2 border-b border-ms-line py-2 last:border-0">
            <div className="min-w-56 flex-1"><p className="font-medium">{LETTER[r.kind]} · {r.person}</p><p className="text-xs text-ms-muted">{r.number || r.decision_note} · {shortDate(r.issued_at)}</p></div>
            {r.status === 'issued' ? <Link className="text-sm text-ms-accent" href={`/me/letters/${r.id}`}>Open</Link> : <Badge tone="bad">Declined</Badge>}
          </div>
        ))}
      </Card>
    </>
  );
}
