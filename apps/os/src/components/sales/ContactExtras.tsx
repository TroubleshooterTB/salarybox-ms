'use client';

// Contact extras (GM, 23 Dec 2026): GSTIN for companies, more people to contact at a company or firm, the site
// supervisor on an enquiry, projects run by a PMC / builder / developer / company, and a picker that links a costing
// request to a client or an order.

import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import { Building2, HardHat, Plus, Users } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { money, rpcError, telHref } from '@/lib/sales';

export const GSTIN_RE = /^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/;
export const gstinProblem = (g: string) => (g.trim() && !GSTIN_RE.test(g.trim().toUpperCase()) ? 'A GSTIN has 15 letters and numbers, e.g. 27AATCM4621P1ZP' : '');

export interface Person { name: string; role: string; phone: string; email: string }
export const emptyPerson = (): Person => ({ name: '', role: '', phone: '', email: '' });
const ROLES = ['Owner', 'Partner', 'Purchase', 'Accounts', 'Site engineer', 'Designer', 'Assistant', 'Other'];

/** Up to 3 more people to contact. */
export function PeopleEditor({ value, onChange, max = 3 }: { value: Person[]; onChange: (p: Person[]) => void; max?: number }) {
  const set = (i: number, k: keyof Person, v: string) => onChange(value.map((p, j) => (j === i ? { ...p, [k]: v } : p)));
  return (
    <div className="space-y-2">
      {value.map((p, i) => (
        <div key={i} className="grid gap-2 rounded-ms border border-ms-line/70 p-2 sm:grid-cols-[1.2fr_1fr_1fr_auto]">
          <Input placeholder={`${i === 0 ? 'Second' : i === 1 ? 'Third' : 'Next'} person's name`} value={p.name} onChange={(e) => set(i, 'name', e.target.value)} />
          <Select value={p.role} onChange={(e) => set(i, 'role', e.target.value)}>
            <option value="">Their role</option>{ROLES.map((r) => <option key={r}>{r}</option>)}
          </Select>
          <Input placeholder="Mobile" inputMode="tel" value={p.phone} onChange={(e) => set(i, 'phone', e.target.value)} />
          <button type="button" className="px-2 text-xs text-ms-muted hover:text-ms-bad" onClick={() => onChange(value.filter((_, j) => j !== i))}>Remove</button>
        </div>
      ))}
      {value.length < max && (
        <Button size="sm" variant="ghost" onClick={() => onChange([...value, emptyPerson()])}><Plus className="h-3.5 w-3.5" /> Add a person to contact</Button>
      )}
    </div>
  );
}

/** Saves GSTIN / company tick and the other people for a contact. Returns an error message or ''. */
export async function saveContactExtras(contactId: string, x: { gstin?: string; is_company?: boolean; people?: Person[] }) {
  const d: Record<string, unknown> = {};
  if (x.gstin !== undefined) d.gstin = x.gstin.trim().toUpperCase();
  if (x.is_company !== undefined) d.is_company = x.is_company;
  if (Object.keys(d).length) {
    const { error } = await supabase.rpc('os_contact_details_save', { p_contact: contactId, p: d });
    if (error) return rpcError(error);
  }
  if (x.people) {
    const { error } = await supabase.rpc('os_contact_people_save', { p_contact: contactId, p_people: x.people.filter((p) => p.name.trim()) });
    if (error) return rpcError(error);
  }
  return '';
}

interface Extra { id: string; gstin: string | null; is_company: boolean; kind: string; collaborator_id: string | null; collaborator_name: string | null; collaborator_salutation: string | null; can_edit: boolean }
interface PersonRow { id: string; name: string; role: string | null; phone: string | null; email: string | null }

/** Company details and other people to contact, for a lead's customer or a collaborator. */
export function ContactExtrasCard({ contactId, title = 'Other contacts', collaborator = false }: { contactId: string; title?: string; collaborator?: boolean }) {
  const [x, setX] = useState<Extra | null>(null);
  const [people, setPeople] = useState<PersonRow[]>([]);
  const [edit, setEdit] = useState<{ gstin: string; is_company: boolean; people: Person[] } | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('contact_extra_list').select('*').eq('id', contactId).maybeSingle(),
      supabase.from('contact_people_list').select('id, name, role, phone, email').eq('contact_id', contactId).order('sort'),
    ]);
    setX(a.data as Extra | null); setPeople((b.data as PersonRow[]) || []);
  }, [contactId]);
  useEffect(() => { load(); }, [load]);
  if (!x) return null;
  const save = async () => {
    if (!edit) return;
    const g = gstinProblem(edit.gstin); if (g) return setErr(g);
    const e = await saveContactExtras(contactId, edit);
    if (e) return setErr(e);
    setErr(''); setEdit(null); load();
  };
  const showGst = x.is_company || collaborator || !!x.gstin;
  return (
    <Card icon={<Building2 />} title={title}
      actions={x.can_edit && !edit ? <Button size="sm" variant="ghost" onClick={() => setEdit({ gstin: x.gstin || '', is_company: x.is_company,
        people: people.map((p) => ({ name: p.name, role: p.role || '', phone: p.phone || '', email: p.email || '' })) })}>Edit</Button> : undefined}>
      {edit ? (
        <div className="space-y-3">
          <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={edit.is_company} onChange={(e) => setEdit({ ...edit, is_company: e.target.checked })} /> This is a company or firm</label>
          <Field label="GSTIN" hint="For companies and firms; printed on their quotes and invoices">
            <Input value={edit.gstin} onChange={(e) => setEdit({ ...edit, gstin: e.target.value.toUpperCase() })} maxLength={15} placeholder="27AATCM4621P1ZP" />
          </Field>
          <div><div className="mb-1.5 text-xs font-semibold text-ms-muted">Other people to contact</div>
            <PeopleEditor value={edit.people} onChange={(p) => setEdit({ ...edit, people: p })} max={5} /></div>
          {err && <Notice tone="bad">{err}</Notice>}
          <div className="flex gap-2"><Button size="sm" onClick={save}>Save</Button><Button size="sm" variant="ghost" onClick={() => { setEdit(null); setErr(''); }}>Cancel</Button></div>
        </div>
      ) : (
        <div className="space-y-2 text-sm">
          {showGst && <div><span className="text-ms-muted">GSTIN </span><span className="font-semibold">{x.gstin || '—'}</span></div>}
          {people.length === 0 ? <p className="text-ms-muted">No other people yet.{x.can_edit ? ' Add a second or third person to contact.' : ''}</p> : (
            <ul className="space-y-1.5">
              {people.map((p) => (
                <li key={p.id} className="flex items-center justify-between gap-2">
                  <span className="min-w-0"><span className="font-semibold">{p.name}</span>{p.role && <span className="text-ms-muted"> · {p.role}</span>}</span>
                  {p.phone && (p.phone.includes('•') ? <span className="text-xs text-ms-muted">{p.phone}</span>
                    : <a href={telHref(p.phone)} className="text-xs font-semibold text-ms-accent">{p.phone}</a>)}
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </Card>
  );
}

export interface ProjectRow {
  id: string; name: string; contact_id: string; contact_name: string; end_client_id: string | null; end_client_name: string | null;
  city: string | null; site_address: string | null; status: string; notes: string | null; site_supervisor_name: string | null;
  site_supervisor_phone: string | null; owner_name: string | null; enquiries: number; open_enquiries: number; open_value: number;
  orders: number; order_value: number;
}
const STATUS: Record<string, [string, 'ok' | 'warn' | 'neutral']> = { active: ['On-going', 'ok'], on_hold: ['On hold', 'warn'], done: ['Finished', 'neutral'] };

/** Projects run by this PMC, builder, developer, company or architect. */
export function ProjectsCard({ contactId, canEdit = true }: { contactId: string; canEdit?: boolean }) {
  const [rows, setRows] = useState<ProjectRow[]>([]);
  const [edit, setEdit] = useState<Record<string, string> | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('client_project_list').select('*').eq('contact_id', contactId).order('status').order('created_at', { ascending: false });
    setRows((data as ProjectRow[]) || []);
  }, [contactId]);
  useEffect(() => { load(); }, [load]);
  const save = async () => {
    setErr('');
    const { error } = await supabase.rpc('os_project_save', { p: { ...edit, contact_id: contactId } });
    if (error) return setErr(rpcError(error));
    setEdit(null); load();
  };
  const blank = { name: '', city: '', site_address: '', site_supervisor_name: '', site_supervisor_phone: '', status: 'active', notes: '' };
  return (
    <Card icon={<HardHat />} title={`Projects (${rows.length})`}
      subtitle="Sites they are running. Link each enquiry to its project."
      actions={canEdit && !edit ? <Button size="sm" variant="ghost" onClick={() => setEdit(blank)}><Plus className="h-3.5 w-3.5" /> New project</Button> : undefined}>
      {edit && (
        <div className="mb-4 space-y-3 rounded-ms border border-ms-line/70 p-3">
          <div className="grid gap-3 sm:grid-cols-2">
            <Field label="Project name *"><Input value={edit.name} onChange={(e) => setEdit({ ...edit, name: e.target.value })} placeholder="e.g. Skyline Towers, Baner" /></Field>
            <Field label="City"><Input value={edit.city} onChange={(e) => setEdit({ ...edit, city: e.target.value })} /></Field>
            <div className="sm:col-span-2"><Field label="Site address"><Input value={edit.site_address} onChange={(e) => setEdit({ ...edit, site_address: e.target.value })} /></Field></div>
            <Field label="Site supervisor"><Input value={edit.site_supervisor_name} onChange={(e) => setEdit({ ...edit, site_supervisor_name: e.target.value })} /></Field>
            <Field label="Supervisor's mobile"><Input inputMode="tel" value={edit.site_supervisor_phone} onChange={(e) => setEdit({ ...edit, site_supervisor_phone: e.target.value })} /></Field>
            <Field label="Status"><Select value={edit.status} onChange={(e) => setEdit({ ...edit, status: e.target.value })}>
              {Object.entries(STATUS).map(([k, [l]]) => <option key={k} value={k}>{l}</option>)}</Select></Field>
            <Field label="Note"><Input value={edit.notes} onChange={(e) => setEdit({ ...edit, notes: e.target.value })} placeholder="e.g. 120 flats, possession March" /></Field>
          </div>
          {err && <Notice tone="bad">{err}</Notice>}
          <div className="flex gap-2"><Button size="sm" onClick={save}>Save project</Button><Button size="sm" variant="ghost" onClick={() => { setEdit(null); setErr(''); }}>Cancel</Button></div>
        </div>
      )}
      {rows.length === 0 && !edit ? <p className="text-sm text-ms-muted">No projects yet.</p> : (
        <ul className="divide-y divide-ms-line/70">
          {rows.map((p) => (
            <li key={p.id} className="py-2.5">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="flex flex-wrap items-center gap-2 text-sm font-semibold">{p.name}<Badge tone={STATUS[p.status]?.[1] || 'neutral'}>{STATUS[p.status]?.[0] || p.status}</Badge></div>
                  <div className="text-xs text-ms-muted">{[p.city, p.site_supervisor_name && `Supervisor ${p.site_supervisor_name}${p.site_supervisor_phone ? ' · ' + p.site_supervisor_phone : ''}`].filter(Boolean).join(' · ') || '—'}</div>
                  {p.notes && <div className="text-xs text-ms-muted">{p.notes}</div>}
                </div>
                <div className="shrink-0 text-right text-xs">
                  <div>{p.enquiries ? `${p.open_enquiries} open of ${p.enquiries} enquir${p.enquiries === 1 ? 'y' : 'ies'}` : 'No enquiries yet'}</div>
                  <div className="text-ms-muted">{p.orders} orders · {money(p.order_value)}</div>
                  {canEdit && <button className="mt-1 text-ms-accent hover:underline" onClick={() => setEdit({ id: p.id, name: p.name, city: p.city || '', site_address: p.site_address || '',
                    site_supervisor_name: p.site_supervisor_name || '', site_supervisor_phone: p.site_supervisor_phone || '', status: p.status, notes: p.notes || '' })}>Edit</button>}
                </div>
              </div>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}

/** Pick a project of one collaborator / company, or add a new one by name. */
export function ProjectPicker({ ownerId, value, onChange }: { ownerId: string | null; value: string; onChange: (v: string, newName?: string) => void }) {
  const [rows, setRows] = useState<{ id: string; name: string; contact_name: string }[]>([]);
  const [adding, setAdding] = useState(false);
  const [name, setName] = useState('');
  useEffect(() => {
    if (!ownerId) { setRows([]); return; }
    supabase.from('client_project_list').select('id, name, contact_name').eq('contact_id', ownerId).neq('status', 'done').order('name')
      .then(({ data }) => setRows((data as { id: string; name: string; contact_name: string }[]) || []));
  }, [ownerId]);
  if (!ownerId) return <p className="text-xs text-ms-muted">Pick who brought the enquiry first; their projects show here.</p>;
  if (adding) return (
    <div className="flex gap-2">
      <Input autoFocus value={name} onChange={(e) => { setName(e.target.value); onChange('', e.target.value); }} placeholder="New project name, e.g. Skyline Villas, Wakad" />
      <Button size="sm" variant="ghost" onClick={() => { setAdding(false); setName(''); onChange(''); }}>Cancel</Button>
    </div>
  );
  return (
    <Select value={value} onChange={(e) => (e.target.value === '__new' ? setAdding(true) : onChange(e.target.value))}>
      <option value="">No project</option>
      {rows.map((r) => <option key={r.id} value={r.id}>{r.name}</option>)}
      <option value="__new">+ New project…</option>
    </Select>
  );
}

interface Site { lead_id: string; project_id: string | null; project_name: string | null; project_contact_id: string | null; site_supervisor_name: string | null; site_supervisor_phone: string | null }

/** Site supervisor and project of one enquiry. */
export function LeadSiteCard({ leadId, collaboratorId, canEdit }: { leadId: string; collaboratorId: string | null; canEdit: boolean }) {
  const [s, setS] = useState<Site | null>(null);
  const [edit, setEdit] = useState<{ name: string; phone: string; project: string; newProject: string } | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('lead_site_list').select('*').eq('lead_id', leadId).maybeSingle();
    setS(data as Site | null);
  }, [leadId]);
  useEffect(() => { load(); }, [load]);
  if (!s) return null;
  const owner = s.project_contact_id || collaboratorId;
  const save = async () => {
    if (!edit) return;
    setErr('');
    let project = edit.project;
    if (!project && edit.newProject.trim() && owner) {
      const { data, error } = await supabase.rpc('os_project_save', { p: { name: edit.newProject, contact_id: owner, site_supervisor_name: edit.name, site_supervisor_phone: edit.phone } });
      if (error) return setErr(rpcError(error));
      project = data as string;
    }
    const { error } = await supabase.rpc('os_lead_site_save', { p_lead: leadId, p: { site_supervisor_name: edit.name, site_supervisor_phone: edit.phone, project_id: project || null } });
    if (error) return setErr(rpcError(error));
    setEdit(null); load();
  };
  const phoneMasked = (s.site_supervisor_phone || '').includes('•');
  return (
    <Card icon={<HardHat />} title="Site and project"
      actions={canEdit && !edit ? <Button size="sm" variant="ghost" onClick={() => setEdit({ name: s.site_supervisor_name || '',
        phone: phoneMasked ? '' : s.site_supervisor_phone || '', project: s.project_id || '', newProject: '' })}>Edit</Button> : undefined}>
      {edit ? (
        <div className="space-y-3">
          <Field label="Site supervisor"><Input value={edit.name} onChange={(e) => setEdit({ ...edit, name: e.target.value })} /></Field>
          <Field label="Supervisor's mobile" hint={phoneMasked ? 'Leave empty to keep the saved number' : undefined}><Input inputMode="tel" value={edit.phone} onChange={(e) => setEdit({ ...edit, phone: e.target.value })} /></Field>
          <Field label="Project" hint="For PMCs, builders, developers and companies running several sites">
            <ProjectPicker ownerId={owner} value={edit.project} onChange={(v, n) => setEdit({ ...edit, project: v, newProject: n || '' })} />
          </Field>
          {err && <Notice tone="bad">{err}</Notice>}
          <div className="flex gap-2"><Button size="sm" onClick={save}>Save</Button><Button size="sm" variant="ghost" onClick={() => { setEdit(null); setErr(''); }}>Cancel</Button></div>
        </div>
      ) : (
        <div className="space-y-1.5 text-sm">
          <div className="flex items-center justify-between gap-2">
            <span>{s.site_supervisor_name ? <><span className="text-ms-muted">Supervisor </span><span className="font-semibold">{s.site_supervisor_name}</span></> : <span className="text-ms-muted">No site supervisor yet</span>}</span>
            {s.site_supervisor_phone && (phoneMasked ? <span className="text-xs text-ms-muted">{s.site_supervisor_phone}</span>
              : <a href={telHref(s.site_supervisor_phone)} className="text-xs font-semibold text-ms-accent">{s.site_supervisor_phone}</a>)}
          </div>
          <div>{s.project_name ? <><span className="text-ms-muted">Project </span>{s.project_contact_id
            ? <Link href={`/sales/collaborators/${s.project_contact_id}`} className="font-semibold hover:underline">{s.project_name}</Link>
            : <span className="font-semibold">{s.project_name}</span>}</> : <span className="text-ms-muted">Not part of a project</span>}</div>
        </div>
      )}
    </Card>
  );
}

/** Link an existing client to the collaborator who referred them. */
export function ReferClientCard({ collaboratorId, onLinked }: { collaboratorId: string; onLinked?: () => void }) {
  const [q, setQ] = useState('');
  const [hits, setHits] = useState<{ id: string; contact_id: string; contact_name: string | null; title: string; architect_contact_id: string | null }[]>([]);
  const [msg, setMsg] = useState('');
  const [err, setErr] = useState('');
  useEffect(() => {
    const t = q.trim().replace(/[%,()]/g, ' ');
    if (t.length < 2) { setHits([]); return; }
    const h = setTimeout(async () => {
      const { data } = await supabase.from('sales_lead_list').select('id, contact_id, contact_name, title, architect_contact_id')
        .or(`contact_name.ilike.%${t}%,title.ilike.%${t}%`).is('deleted_at', null).order('created_at', { ascending: false }).limit(8);
      setHits(((data as typeof hits) || []).filter((x) => x.contact_id && x.contact_id !== collaboratorId));
    }, 250);
    return () => clearTimeout(h);
  }, [q, collaboratorId]);
  const link = async (contactId: string, name: string | null) => {
    setErr(''); setMsg('');
    const { data, error } = await supabase.rpc('os_contact_link_collaborator', { p_client: contactId, p_collaborator: collaboratorId });
    if (error) return setErr(rpcError(error));
    setMsg(`${name || 'Client'} linked${Number(data) ? `; ${data} open enquir${Number(data) === 1 ? 'y' : 'ies'} now show here` : ''}.`);
    setQ(''); setHits([]); onLinked?.();
  };
  return (
    <Card icon={<Users />} title="Link a client they referred"
      subtitle="For a client already in the system. New enquiries are linked on the enquiry form.">
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder="Search the client's name" />
      {hits.length > 0 && (
        <ul className="mt-2 divide-y divide-ms-line/70 rounded-ms border border-ms-line">
          {hits.map((h) => (
            <li key={h.id} className="flex items-center justify-between gap-2 px-3 py-2 text-sm">
              <span className="min-w-0 truncate"><span className="font-semibold">{h.contact_name || h.title}</span>
                {h.architect_contact_id === collaboratorId && <span className="text-xs text-ms-muted"> · already theirs</span>}</span>
              <Button size="sm" variant="ghost" onClick={() => link(h.contact_id, h.contact_name)}>Link</Button>
            </li>
          ))}
        </ul>
      )}
      {msg && <div className="mt-2"><Notice tone="ok">{msg}</Notice></div>}
      {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
    </Card>
  );
}

export interface ClientPick { kind: 'lead' | 'order'; id: string; label: string; sub: string }

/** Search enquiries and orders by client name or order number. */
export function ClientOrderPicker({ onPick, placeholder = 'Client name or order number' }: { onPick: (p: ClientPick) => void; placeholder?: string }) {
  const [q, setQ] = useState('');
  const [hits, setHits] = useState<ClientPick[]>([]);
  useEffect(() => {
    const t = q.trim().replace(/[%,()]/g, ' ');
    if (t.length < 2) { setHits([]); return; }
    const h = setTimeout(async () => {
      const [o, l] = await Promise.all([
        supabase.from('sales_order_list').select('id, number, contact_name, status').or(`number.ilike.%${t}%,contact_name.ilike.%${t}%`)
          .neq('status', 'cancelled').order('created_at', { ascending: false }).limit(5),
        supabase.from('sales_lead_list').select('id, contact_name, title, city').or(`contact_name.ilike.%${t}%,title.ilike.%${t}%`)
          .is('deleted_at', null).order('created_at', { ascending: false }).limit(5),
      ]);
      setHits([
        ...((o.data as { id: string; number: string; contact_name: string | null }[]) || []).map((x) => ({ kind: 'order' as const, id: x.id, label: x.contact_name || x.number, sub: `Order ${x.number}` })),
        ...((l.data as { id: string; contact_name: string | null; title: string; city: string | null }[]) || []).map((x) => ({ kind: 'lead' as const, id: x.id, label: x.contact_name || x.title, sub: ['Enquiry', x.city].filter(Boolean).join(' · ') })),
      ]);
    }, 250);
    return () => clearTimeout(h);
  }, [q]);
  return (
    <div>
      <Input value={q} onChange={(e) => setQ(e.target.value)} placeholder={placeholder} />
      {hits.length > 0 && (
        <ul className="mt-1 divide-y divide-ms-line/70 rounded-ms border border-ms-line bg-ms-surface">
          {hits.map((h) => (
            <li key={h.kind + h.id}><button type="button" className="flex w-full items-center justify-between gap-2 px-3 py-2 text-left text-sm hover:bg-ms-surface-2"
              onClick={() => { onPick(h); setQ(''); setHits([]); }}>
              <span className="truncate font-semibold">{h.label}</span><Badge tone={h.kind === 'order' ? 'ok' : 'neutral'}>{h.sub}</Badge></button></li>
          ))}
        </ul>
      )}
    </div>
  );
}

interface LinkRow { id: string; contact_id: string | null; client_name: string | null; order_id: string | null; order_number: string | null; lead_id: string | null }

/** The client and order a costing request is for; Sales or Costing can change it. */
export function CostingLinkCard({ requestId, canEdit, sales = true }: { requestId: string; canEdit: boolean; sales?: boolean }) {
  const [r, setR] = useState<LinkRow | null>(null);
  const [picking, setPicking] = useState(false);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.from('costing_request_link_list').select('*').eq('id', requestId).maybeSingle();
    setR(data as LinkRow | null);
  }, [requestId]);
  useEffect(() => { load(); }, [load]);
  if (!r) return null;
  const pick = async (p: ClientPick | null) => {
    setErr('');
    const { error } = await supabase.rpc('os_costing_request_link', { p_request: requestId,
      p: p ? (p.kind === 'order' ? { order_id: p.id } : { lead_id: p.id, order_id: null }) : { lead_id: null, order_id: null, contact_id: null } });
    if (error) return setErr(rpcError(error));
    setPicking(false); load();
  };
  return (
    <Card title="Client and order" actions={canEdit && !picking ? <Button size="sm" variant="ghost" onClick={() => setPicking(true)}>{r.client_name || r.order_number ? 'Change' : 'Link'}</Button> : undefined}>
      {picking ? (
        <div className="space-y-2">
          <ClientOrderPicker onPick={pick} />
          <div className="flex gap-2">
            {(r.client_name || r.order_number) && <Button size="sm" variant="ghost" onClick={() => pick(null)}>Remove the link</Button>}
            <Button size="sm" variant="ghost" onClick={() => setPicking(false)}>Cancel</Button>
          </div>
        </div>
      ) : (
        <div className="space-y-1 text-sm">
          <div>{r.client_name ? <><span className="text-ms-muted">Client </span>{sales && r.lead_id
            ? <Link href={`/sales/leads/${r.lead_id}`} className="font-semibold hover:underline">{r.client_name}</Link>
            : <span className="font-semibold">{r.client_name}</span>}</> : <span className="text-ms-muted">No client linked</span>}</div>
          {r.order_number && <div><span className="text-ms-muted">Order </span><Link href={`/orders/${r.order_id}`} className="font-semibold hover:underline">{r.order_number}</Link></div>}
        </div>
      )}
      {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
    </Card>
  );
}
