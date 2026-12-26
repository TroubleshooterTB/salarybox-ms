'use client';

// One collaborator: contact, owner and meeting rhythm, every meeting logged, and the clients (enquiries and orders) they brought.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Stat } from '@ms/ui/components';
import { CalendarCheck, Handshake, Trophy, Users } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ago, money, moneyShort, rpcError, telHref, useSalesSettings, when } from '@/lib/sales';
import { type CollaboratorRow, COLLAB_KINDS, COLLAB_LABEL, TOUCH_KINDS, TOUCH_LABEL, collabName, meetText } from '@/lib/collab';
import WhatsAppSend from '@/components/sales/WhatsAppSend';
import { ContactExtrasCard, ProjectsCard, ReferClientCard } from '@/components/sales/ContactExtras';
import { LoyaltyCard } from '@/components/sales/Loyalty';
import AdminDelete from '@/components/os/AdminDelete';

interface Touch { id: string; kind: string; note: string | null; by_name: string | null; created_at: string }
interface Lead { id: string; contact_name: string | null; title: string; stage_code: string | null; expected_value: number | null; owner_name: string | null; created_at: string }
interface Person { id: string; full_name: string }

export default function CollaboratorPage() {
  const { id } = useParams<{ id: string }>();
  const settings = useSalesSettings();
  const [c, setC] = useState<CollaboratorRow | null>(null);
  const [touches, setTouches] = useState<Touch[]>([]);
  const [leads, setLeads] = useState<Lead[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [t, setT] = useState({ kind: 'visit', note: '', next: '' });
  const [edit, setEdit] = useState<Record<string, string> | null>(null);
  const [err, setErr] = useState('');
  const [missing, setMissing] = useState(false);

  const load = useCallback(async () => {
    const [a, b, l] = await Promise.all([
      supabase.from('collaborator_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('collaborator_touch_list').select('*').eq('contact_id', id).order('created_at', { ascending: false }).limit(50),
      supabase.from('sales_lead_list').select('id, contact_name, title, stage_code, expected_value, owner_name, created_at').eq('architect_contact_id', id)
        .is('deleted_at', null).order('created_at', { ascending: false }).limit(100),
    ]);
    if (!a.data) { setMissing(true); return; }
    setC(a.data as CollaboratorRow); setTouches((b.data as Touch[]) || []); setLeads((l.data as Lead[]) || []);
  }, [id]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => { supabase.rpc('os_sales_people', { p_module: 'sales.leads' }).then(({ data }) => setPeople((data as Person[]) || [])); }, []);

  if (missing) return <Notice>This collaborator does not exist or you cannot see them.</Notice>;
  if (!c) return <p className="text-sm text-ms-muted">Loading…</p>;
  const m = meetText(c);

  const logTouch = async () => {
    setErr('');
    const { error } = await supabase.rpc('os_collaborator_touch', { p_contact: c.id, p_kind: t.kind, p_note: t.note, p_next_on: t.next || null });
    if (error) return setErr(rpcError(error));
    setT({ kind: 'visit', note: '', next: '' }); load();
  };
  const saveEdit = async () => {
    setErr('');
    const { error } = await supabase.rpc('os_collaborator_save', { p: { id: c.id, ...edit } });
    if (error) return setErr(rpcError(error));
    setEdit(null); load();
  };

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/sales/collaborators" className="hover:underline">Collaborators</Link> / {c.name}</div>
      <PageHeader title={<span className="flex flex-wrap items-center gap-2">{collabName(c)} <Badge tone="accent">{COLLAB_LABEL[c.kind]}</Badge></span>}
        subtitle={[c.city, c.collaborator_name && `Works with ${c.collaborator_name}`, c.owner_name && `Looked after by ${c.owner_name}`].filter(Boolean).join(' · ')}
        actions={<>{!edit && <Button variant="ghost" onClick={() => setEdit({ kind: c.kind, salutation: c.salutation || '', name: c.name, city: c.city || '', notes: c.notes || '',
          owner_id: c.owner_id || '', meet_every_days: String(c.meet_every_days || 30), ...(c.phone_visible ? { phone: c.phone || '', email: c.email || '' } : {}) })}>Edit</Button>}<AdminDelete kind="contact" id={id} after="/sales/collaborators" /></>} />
      {err && <div className="mb-3"><Notice tone="bad">{err}</Notice></div>}

      <div className="mb-5 grid grid-cols-2 gap-3 lg:grid-cols-4">
        <Stat icon={<CalendarCheck />} tone={m.tone.includes('bad') ? 'bad' : m.tone.includes('warn') ? 'warn' : 'ok'} label="Next meeting" value={c.next_meet_on ? when(c.next_meet_on, false) : '—'} note={m.text} />
        <Stat icon={<Users />} label="Clients brought" value={c.enquiries} note={`${c.open_enquiries} still open`} />
        <Stat icon={<Trophy />} tone="ok" label="Orders from their clients" value={moneyShort(c.order_value)} note={`${c.orders} orders · ${moneyShort(c.order_value_fy)} this year`} />
        <Stat icon={<Handshake />} label="Meetings logged" value={c.touches} note={c.last_touch_at ? `Last ${ago(c.last_touch_at)}` : 'Never met yet'} />
      </div>

      {edit && (
        <Card title="Edit collaborator" className="mb-5">
          <div className="grid gap-3 sm:grid-cols-3">
            <Field label="Type"><Select value={edit.kind} onChange={(e) => setEdit({ ...edit, kind: e.target.value })}>{COLLAB_KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Title"><Input value={edit.salutation} onChange={(e) => setEdit({ ...edit, salutation: e.target.value })} /></Field>
            <Field label="Name"><Input value={edit.name} onChange={(e) => setEdit({ ...edit, name: e.target.value })} /></Field>
            {'phone' in edit && <Field label="Mobile"><Input value={edit.phone} onChange={(e) => setEdit({ ...edit, phone: e.target.value })} /></Field>}
            {'email' in edit && <Field label="Email"><Input value={edit.email} onChange={(e) => setEdit({ ...edit, email: e.target.value })} /></Field>}
            <Field label="City"><Input value={edit.city} onChange={(e) => setEdit({ ...edit, city: e.target.value })} /></Field>
            <Field label="Looked after by"><Select value={edit.owner_id} onChange={(e) => setEdit({ ...edit, owner_id: e.target.value })}>
              <option value="">Me</option>{people.map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}</Select></Field>
            <Field label="Meet every"><Select value={edit.meet_every_days} onChange={(e) => setEdit({ ...edit, meet_every_days: e.target.value })}>
              {[14, 21, 30, 45, 60, 90].map((n) => <option key={n} value={n}>{n} days</option>)}</Select></Field>
            <div className="sm:col-span-3"><Field label="Note"><Input value={edit.notes} onChange={(e) => setEdit({ ...edit, notes: e.target.value })} /></Field></div>
          </div>
          <div className="mt-3 flex gap-2"><Button onClick={saveEdit}>Save</Button><Button variant="ghost" onClick={() => setEdit(null)}>Cancel</Button></div>
        </Card>
      )}

      <div className="grid items-start gap-5 lg:grid-cols-[1fr_340px]">
        <div className="space-y-5">
          <Card title="Log a meeting" subtitle="The next meeting is set from their rhythm unless you pick a date">
            <div className="mb-2 flex flex-wrap gap-1.5">
              {TOUCH_KINDS.map(([k, l]) => (
                <button key={k} onClick={() => setT({ ...t, kind: k })} className={`rounded-ms border px-3 py-1 text-xs font-semibold ${t.kind === k ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>{l}</button>
              ))}
            </div>
            <textarea rows={2} value={t.note} onChange={(e) => setT({ ...t, note: e.target.value })} placeholder="What did you talk about? Any project coming up?"
              className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
            <div className="mt-2 flex flex-wrap items-end gap-3">
              <Field label="Next meeting (optional)"><Input type="date" value={t.next} onChange={(e) => setT({ ...t, next: e.target.value })} className="w-auto" /></Field>
              <Button onClick={logTouch}>Save</Button>
            </div>
          </Card>
          <LoyaltyCard contactId={c.id} />
          <ProjectsCard contactId={c.id} />
          <Card title={`Clients they brought (${leads.length})`} subtitle="Enquiries linked to this collaborator">
            {leads.length === 0 ? <p className="text-sm text-ms-muted">No clients linked yet. Link them on the enquiry under “Brought by”.</p> : (
              <ul className="divide-y divide-ms-line/70">
                {leads.map((l) => (
                  <li key={l.id} className="py-2"><Link href={`/sales/leads/${l.id}`} className="flex items-center justify-between gap-3">
                    <span className="min-w-0"><span className="block truncate text-sm font-semibold">{l.contact_name || l.title}</span>
                      <span className="text-xs text-ms-muted">{l.owner_name} · {when(l.created_at, false)}</span></span>
                    <span className="text-right"><Badge tone={l.stage_code === 'won' ? 'ok' : l.stage_code === 'lost' ? 'bad' : 'neutral'}>{settings.stageName(l.stage_code)}</Badge>
                      <span className="block text-xs">{money(l.expected_value)}</span></span>
                  </Link></li>
                ))}
              </ul>
            )}
          </Card>
        </div>
        <div className="space-y-5">
          <Card title="Contact">
            <div className="space-y-1 text-sm">
              <div>{c.phone || 'No mobile'}</div><div className="text-ms-muted">{c.email || 'No email'}</div>
              {c.notes && <p className="mt-2 text-ms-muted">{c.notes}</p>}
            </div>
            {c.phone_visible && c.phone && (
              <div className="mt-3 flex flex-wrap items-start gap-2">
                <a href={telHref(c.phone)} className="flex-1"><Button variant="ghost" className="w-full">Call</Button></a>
                <div className="flex-1"><WhatsAppSend phone={c.phone} name={c.name} collaboratorId={c.id} prefer="Collaborator catch-up" onSent={load} /></div>
              </div>
            )}
          </Card>
          <ContactExtrasCard contactId={c.id} title="Firm and other contacts" collaborator />
          <ReferClientCard collaboratorId={c.id} onLinked={load} />
          <Card title="Meetings">
            {touches.length === 0 ? <p className="text-sm text-ms-muted">Nothing logged yet.</p> : (
              <ol className="space-y-2">
                {touches.map((x) => (
                  <li key={x.id} className="text-sm"><div className="text-xs text-ms-muted"><span className="font-semibold text-ms-ink">{TOUCH_LABEL[x.kind] || x.kind}</span> · {x.by_name} · {ago(x.created_at)}</div>
                    {x.note && <p className="whitespace-pre-wrap">{x.note}</p>}</li>
                ))}
              </ol>
            )}
          </Card>
        </div>
      </div>
    </>
  );
}
