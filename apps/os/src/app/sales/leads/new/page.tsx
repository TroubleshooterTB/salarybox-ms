'use client';

// New enquiry: the short form (name, mobile, city, brand, segment, source, interest, value, owner, follow-up),
// with a "possible duplicate" warning that never blocks.

import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { type ReconnectRow, isCollaborator, reconnectName } from '@/lib/reconnect';
import { Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import { inDays, rpcError, toLocalInput, useSalesSettings } from '@/lib/sales';
import { ForecastPicker } from '@/components/sales/LeadForecast';
import { CollaboratorSearch } from '@/components/sales/CollaboratorLink';
import { COLLAB_KINDS, collabName, isCollabKind } from '@/lib/collab';
import VoiceButton from '@/components/os/VoiceButton';
import { readPhoto } from '@/lib/readPhoto';
import { Camera } from 'lucide-react';
import { PeopleEditor, ProjectPicker, gstinProblem, saveContactExtras, type Person as ContactPerson } from '@/components/sales/ContactExtras';

const WHO: { key: string; label: string; kind: string; salutation: string }[] = [
  { key: 'mr', label: 'Mr.', kind: 'customer', salutation: 'Mr.' }, { key: 'mrs', label: 'Mrs.', kind: 'customer', salutation: 'Mrs.' },
  { key: 'ms', label: 'Ms.', kind: 'customer', salutation: 'Ms.' }, { key: 'dr', label: 'Dr.', kind: 'customer', salutation: 'Dr.' },
  ...COLLAB_KINDS.map(([k, l]) => ({ key: k, label: l, kind: k, salutation: k === 'architect' ? 'Ar.' : k === 'interior_designer' ? 'ID' : '' })),
];

interface Dup { contact_id: string; contact_name: string; lead_id: string | null; lead_title: string | null; owner_name: string | null; stage_code: string | null; match: string }
interface Person { id: string; full_name: string }

export default function NewLead() {
  const router = useRouter();
  const { session } = useStore();
  const me = session?.user?.id;
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [f, setF] = useState({
    name: '', phone: '', email: '', city: '', is_company: false, brand_id: '', segment_code: 'showroom', source_code: '',
    product_interest: '', expected_value: '', temperature: '', owner_id: '', note: '', next: toLocalInput(inDays(1)),
  });
  const [who, setWho] = useState('');
  const [collab, setCollab] = useState<{ id: string; name: string; salutation: string | null } | null>(null);
  const [conf, setConf] = useState<number | null>(null);
  const [month, setMonth] = useState('');
  const [gstin, setGstin] = useState('');
  const [people, setPeople] = useState<Person[]>([]);
  const [site, setSite] = useState({ name: '', phone: '' });
  const [project, setProject] = useState({ id: '', newName: '' });
  const [dups, setDups] = useState<Dup[]>([]);
  const [others, setOthers] = useState<ContactPerson[]>([]);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const set = (k: keyof typeof f, v: string | boolean) => setF((x) => ({ ...x, [k]: v }));
  const [paste, setPaste] = useState('');
  // Opened from Reconnect (?reconnect=<id>): fill in the contact, mark the source, and link the enquiry after saving
  const [reconnect, setReconnect] = useState<{ id: string; name: string } | null>(null);
  useEffect(() => {
    const id = new URLSearchParams(window.location.search).get('reconnect');
    if (!id) return;
    supabase.rpc('os_reconnect_rows', { p_today_only: false }).then(({ data }) => {
      const r = ((data as { rows?: ReconnectRow[] } | null)?.rows || []).find((x) => x.id === id);
      if (!r) return;
      setReconnect({ id, name: reconnectName(r) });
      const collabKind = isCollaborator(r.kind);
      if (collabKind) setCollab({ id: r.contact_id, name: r.name, salutation: r.salutation });
      setF((x) => ({
        ...x, source_code: 'reconnect',
        ...(collabKind ? {} : { name: r.name, phone: r.phone && !r.phone.includes('•') ? r.phone : '', email: r.email && !r.email.includes('•') ? r.email : '', city: r.city || '' }),
      }));
    });
  }, []);
  // Opened from Projects to follow (?project=<id>): the collaborator and the project are filled in
  useEffect(() => {
    const pid = new URLSearchParams(window.location.search).get('project');
    if (!pid) return;
    supabase.from('client_project_list').select('id, name, contact_id, contact_name, contact_salutation, contact_kind').eq('id', pid).maybeSingle().then(({ data }) => {
      const r = data as { id: string; name: string; contact_id: string; contact_name: string; contact_salutation: string | null; contact_kind: string } | null;
      if (!r) return;
      if (isCollaborator(r.contact_kind)) setCollab({ id: r.contact_id, name: r.contact_name, salutation: r.contact_salutation });
      setProject({ id: r.id, newName: '' });
    });
  }, []);
  const [filled, setFilled] = useState('');

  // "Paste a message": pick the name, number, city and requirement out of a forwarded chat or email
  const fillFromPaste = async () => {
    setFilled('');
    if (!paste.trim()) return;
    const { data, error: e } = await supabase.rpc('os_inbox_parse', { p_text: paste });
    if (e) return setError(rpcError(e));
    const p = (data || {}) as Record<string, string>;
    const brand = p.brand_code ? settings.brands.find((b) => b.code === p.brand_code)?.id : undefined;
    const got: string[] = [];
    const n = { ...f };
    const put = (k: 'name' | 'phone' | 'email' | 'city' | 'product_interest', v: string | undefined, label: string) => {
      if (v && !f[k].trim()) { n[k] = v; got.push(label); }
    };
    put('name', p.name, 'name');
    put('phone', p.phone ? p.phone.replace(/\D/g, '').slice(-10) : undefined, 'mobile');
    put('email', p.email, 'email');
    put('city', p.city, 'city');
    put('product_interest', p.product_interest, 'interest');
    if (brand) { n.brand_id = brand; got.push('brand'); }
    n.note = [f.note, paste.trim()].filter(Boolean).join('\n\n').slice(0, 4000);
    setF(n);
    setFilled(got.length ? `Filled in: ${got.join(', ')}. The message is kept in the note.` : 'Nothing recognised; the message is kept in the note.');
  };

  // "Scan a visiting card": a photo of the card fills the name, firm, phone, email, city and GSTIN
  const [scan, setScan] = useState('');
  const scanCard = async (file: File | undefined) => {
    if (!file) return;
    setScan('Reading the card…');
    const r = await readPhoto<Record<string, string | null>>(file, 'card');
    if (!r.fields) return setScan(r.error || 'Could not read the card. Please type the details.');
    const c = r.fields; const got: string[] = [];
    const kind = c.kind && isCollabKind(c.kind) ? c.kind : '';
    const firm = !!(c.company && (kind || c.kind === 'company'));
    const n = { ...f };
    const put = (k: 'name' | 'phone' | 'email' | 'city', v: string | null | undefined, label: string) => { if (v && !f[k].trim()) { n[k] = v; got.push(label); } };
    put('name', firm ? c.company : c.name || c.company, firm ? 'firm' : 'name');
    put('phone', c.phone ? c.phone.replace(/\D/g, '').slice(-10) : null, 'mobile');
    put('email', c.email, 'email'); put('city', c.city, 'city');
    if (firm) { n.is_company = true; if (c.name) setOthers((o) => o.length ? o : [{ name: c.name!, role: c.role || '', phone: (c.phone2 || c.phone || '').replace(/\D/g, '').slice(-10), email: c.email || '' }]); got.push('contact person'); }
    if (c.gstin && !gstin) { setGstin(c.gstin.toUpperCase()); got.push('GSTIN'); }
    if (kind && !who) { setWho(kind); got.push(COLLAB_KINDS.find(([k]) => k === kind)?.[1].toLowerCase() || kind); }
    if (c.address) n.note = [f.note, `Address on card: ${c.address}`].filter(Boolean).join('\n');
    setF(n);
    setScan(got.length ? `Filled in from the card: ${got.join(', ')}. Please check before saving.` : 'Nothing could be read. Please type the details.');
  };

  useEffect(() => {
    if (!f.brand_id && settings.brands.length) set('brand_id', settings.brands[0].id);
  }, [settings.brands, f.brand_id]);

  // Team members this person may give leads to
  useEffect(() => {
    if (!access.can('sales.leads', 'approve')) return;
    (async () => {
      const { data } = await supabase.rpc('os_sales_people', { p_module: 'sales.leads' });
      setPeople((data as Person[]) || []);
    })();
  }, [access]);

  // Duplicate check as they type the phone or email
  useEffect(() => {
    const phone = f.phone.replace(/\D/g, '');
    const email = f.email.trim();
    if (phone.length < 10 && !/^\S+@\S+\.\S+$/.test(email)) { setDups([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.rpc('os_contact_duplicates', { p_phone: phone.length >= 10 ? phone : null, p_email: email || null });
      setDups((data as Dup[]) || []);
    }, 400);
    return () => clearTimeout(t);
  }, [f.phone, f.email]);

  const business = f.is_company || isCollabKind(WHO.find((x) => x.key === who)?.kind);
  const save = async () => {
    setError('');
    if (!f.name.trim()) return setError('Enter the customer name.');
    if (f.phone.replace(/\D/g, '').length < 10 && !f.email.trim()) return setError('Enter a 10-digit mobile number or an email.');
    if (!f.source_code) return setError('Choose where the enquiry came from.');
    const g = gstinProblem(gstin); if (g) return setError(g);
    setSaving(true);
    const { data, error: e } = await supabase.rpc('os_lead_save', {
      p_id: null,
      p: {
        contact: { name: f.name, phone: f.phone, email: f.email, city: f.city, is_company: business },
        brand_id: f.brand_id || null, segment_code: f.segment_code, source_code: f.source_code,
        product_interest: f.product_interest, expected_value: f.expected_value || null, temperature: f.temperature || null,
        owner_id: f.owner_id || null, note: f.note, next_followup_at: new Date(f.next).toISOString(),
        architect_contact_id: collab?.id || null,
      },
    });
    if (e) { setSaving(false); return setError(rpcError(e)); }
    // Who the client is (Mr./Mrs. or an architect, ID, PMC…) and the salesperson's forecast
    const w = WHO.find((x) => x.key === who);
    const { data: l } = await supabase.from('sales_lead_list').select('contact_id').eq('id', data).maybeSingle();
    const contactId = (l?.contact_id as string | undefined) || null;
    const later: string[] = [];
    if (w && contactId) await supabase.rpc('os_contact_set_kind', { p_contact: contactId, p_kind: w.kind, p_salutation: w.salutation || null });
    // GSTIN and the second / third person to contact
    if (contactId && (gstin.trim() || others.some((p) => p.name.trim()))) {
      const e2 = await saveContactExtras(contactId, { gstin, people: others });
      if (e2) later.push(e2);
    }
    // Site supervisor and project (a new project belongs to the collaborator, or to this client when it is a PMC / builder / company)
    let projectId = project.id;
    const projectOwner = collab?.id || (business ? contactId : null);
    if (!projectId && project.newName.trim() && projectOwner) {
      const { data: pid, error: pe } = await supabase.rpc('os_project_save', { p: { name: project.newName, contact_id: projectOwner, city: f.city,
        site_supervisor_name: site.name, site_supervisor_phone: site.phone } });
      if (pe) later.push(rpcError(pe)); else projectId = pid as string;
    }
    if (site.name.trim() || site.phone.trim() || projectId) {
      const { error: se } = await supabase.rpc('os_lead_site_save', { p_lead: data, p: { site_supervisor_name: site.name, site_supervisor_phone: site.phone, project_id: projectId || null } });
      if (se) later.push(rpcError(se));
    }
    if (later.length) { setSaving(false); setError(`The enquiry is saved, but: ${later.join('; ')}. Fix it on the enquiry page.`); setTimeout(() => router.push(`/sales/leads/${data}`), 3000); return; }
    if (conf != null || month) await supabase.rpc('os_lead_forecast', { p_lead: data, p_confidence: conf, p_close_month: month || null });
    if (reconnect) await supabase.rpc('os_reconnect_link_lead', { p_target: reconnect.id, p_lead: data });
    setSaving(false);
    router.push(`/sales/leads/${data}`);
  };

  return (
    <>
      <PageHeader title="New enquiry" subtitle="A few quick fields. The rest is optional and can be added later." />
      {reconnect && (
        <div className="mb-4"><Notice tone="ok">
          From Reconnect: {reconnect.name}. {collab ? 'They are set as the architect / designer on this enquiry; enter their client below.' : 'Their details are filled in.'} When this becomes an order, it counts as a win-back.
        </Notice></div>
      )}
      <div className="grid gap-5 lg:grid-cols-[1fr_320px]">
        <Card>
          <div className="mb-4 flex flex-wrap items-center gap-2">
            <label className="inline-flex cursor-pointer items-center gap-1.5 rounded-full bg-ms-accent-soft px-3 py-2 text-xs font-semibold text-ms-accent hover:bg-ms-accent hover:text-white">
              <Camera className="h-3.5 w-3.5" /> Scan a visiting card
              <input type="file" accept="image/*" capture="environment" className="hidden" onChange={(e) => { scanCard(e.target.files?.[0]); e.target.value = ''; }} />
            </label>
            {scan && <span className="text-xs text-ms-muted">{scan}</span>}
          </div>
          <details className="mb-4 rounded-ms border border-ms-line p-3" open={!!paste}>
            <summary className="cursor-pointer text-sm font-semibold">Paste a message or speak it</summary>
            <p className="mt-1 text-xs text-ms-muted">A forwarded WhatsApp chat or email, or say it: “Mrs Sharma from Baner, 98xxxxxxxx, wants a swing and a 3-seater”. The name, number, city and requirement are picked out for you.</p>
            <div className="mt-2"><VoiceButton onText={(t) => setPaste((x) => (x ? `${x} ${t}` : t))} /></div>
            <textarea value={paste} onChange={(e) => setPaste(e.target.value)} rows={4}
              className="mt-2 w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
            <div className="mt-2 flex items-center gap-3">
              <Button size="sm" onClick={fillFromPaste} disabled={!paste.trim()}>Fill in the form</Button>
              {filled && <span className="text-xs text-ms-muted">{filled}</span>}
            </div>
          </details>
          <div className="mb-4">
            <div className="mb-1.5 text-xs font-semibold text-ms-muted">Who is this?</div>
            <div className="flex flex-wrap gap-1.5">
              {WHO.map((w) => (
                <button key={w.key} type="button" onClick={() => setWho(who === w.key ? '' : w.key)}
                  className={`rounded-ms border px-3 py-1.5 text-xs font-semibold ${who === w.key ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
                  {w.label}</button>
              ))}
            </div>
          </div>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Customer or company name *">
              <Input value={f.name} onChange={(e) => set('name', e.target.value)} autoFocus />
            </Field>
            <Field label="Mobile *" hint="10-digit number; +91 is added automatically">
              <Input value={f.phone} onChange={(e) => set('phone', e.target.value)} inputMode="tel" />
            </Field>
            <Field label="City">
              <Input value={f.city} onChange={(e) => set('city', e.target.value)} />
            </Field>
            <Field label="Interested in">
              <Input value={f.product_interest} onChange={(e) => set('product_interest', e.target.value)} placeholder="e.g. 3+1+1 sofa set, swing" />
            </Field>
            <Field label="Segment *">
              <Select value={f.segment_code} onChange={(e) => set('segment_code', e.target.value)}>
                {settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
              </Select>
            </Field>
            <Field label="Source *">
              <Select value={f.source_code} onChange={(e) => set('source_code', e.target.value)}>
                <option value="">Choose…</option>
                {settings.sources.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
              </Select>
            </Field>
            <Field label="First follow-up *">
              <Input type="datetime-local" value={f.next} onChange={(e) => set('next', e.target.value)} />
            </Field>
            <Field label="Brought by an architect, ID, PMC or builder?" hint="Leave empty for a direct client">
              {collab ? (
                <div className="flex h-9 items-center justify-between rounded-ms border border-ms-line px-3 text-sm">
                  <span className="truncate font-semibold">{collabName(collab)}</span>
                  <button type="button" className="text-xs text-ms-muted hover:text-ms-bad" onClick={() => setCollab(null)}>Remove</button>
                </div>
              ) : <CollaboratorSearch onPick={(c) => setCollab(c)} placeholder="Search by name" />}
            </Field>
            <Field label="Site supervisor" hint="Optional: who to call at the site">
              <div className="grid grid-cols-2 gap-2">
                <Input value={site.name} onChange={(e) => setSite({ ...site, name: e.target.value })} placeholder="Name" />
                <Input value={site.phone} onChange={(e) => setSite({ ...site, phone: e.target.value })} placeholder="Mobile" inputMode="tel" />
              </div>
            </Field>
            {(collab || business) && (
              <Field label="Project" hint={collab ? `One of ${collabName(collab)}'s sites, or a new one` : 'Name the site if they run several projects'}>
                {collab ? <ProjectPicker ownerId={collab.id} value={project.id} onChange={(v, n) => setProject({ id: v, newName: n || '' })} />
                  : <Input value={project.newName} onChange={(e) => setProject({ id: '', newName: e.target.value })} placeholder="e.g. Skyline Towers, Baner" />}
              </Field>
            )}
          </div>
          <div className="mt-4 rounded-ms border border-ms-line/70 p-4">
            <label className="flex items-center gap-2 text-sm font-semibold">
              <input type="checkbox" checked={business} disabled={isCollabKind(WHO.find((x) => x.key === who)?.kind)} onChange={(e) => set('is_company', e.target.checked)} />
              A company or firm (B2B, architect, ID, PMC, builder…)
            </label>
            {business && (
              <div className="mt-3 space-y-3">
                <Field label="GSTIN" hint="Optional; printed on their quotes and invoices">
                  <Input value={gstin} onChange={(e) => setGstin(e.target.value.toUpperCase())} maxLength={15} placeholder="27AATCM4621P1ZP" className="sm:max-w-xs" />
                </Field>
                <div>
                  <div className="mb-1.5 text-xs font-semibold text-ms-muted">Second and third person to contact (optional)</div>
                  <PeopleEditor value={others} onChange={setOthers} />
                </div>
              </div>
            )}
          </div>
          <div className="mt-4 rounded-ms border border-ms-line/70 p-4">
            <ForecastPicker confidence={conf} month={month} onConfidence={setConf} onMonth={setMonth} />
          </div>
          <details className="group mt-5 rounded-ms border border-ms-line/70 bg-ms-surface-2/40">
            <summary className="cursor-pointer list-none px-4 py-3 text-sm font-bold text-ms-ink">
              <span className="mr-1 inline-block text-ms-accent transition group-open:rotate-90">›</span> More details <span className="font-semibold text-ms-muted">(optional: email, brand, value, how hot, note)</span>
            </summary>
            <div className="grid gap-4 px-4 pb-4 sm:grid-cols-2">
            <Field label="Email">
              <Input value={f.email} onChange={(e) => set('email', e.target.value)} type="email" />
            </Field>
            <Field label="Brand">
              <Select value={f.brand_id} onChange={(e) => set('brand_id', e.target.value)}>
                {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
              </Select>
            </Field>
            <Field label="Estimated value (₹)">
              <Input value={f.expected_value} onChange={(e) => set('expected_value', e.target.value.replace(/[^\d]/g, ''))} inputMode="numeric" />
            </Field>
            <Field label="How hot?">
              <Select value={f.temperature} onChange={(e) => set('temperature', e.target.value)}>
                <option value="">Not sure yet</option>
                <option value="hot">Hot: buying soon</option>
                <option value="warm">Warm</option>
                <option value="cold">Cold: just looking</option>
              </Select>
            </Field>
            {access.can('sales.leads', 'approve') && (
              <Field label="Owner" hint="Leave as yourself, or give it to someone in your team">
                <Select value={f.owner_id} onChange={(e) => set('owner_id', e.target.value)}>
                  <option value="">Me</option>
                  {people.filter((p) => p.id !== me).map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
                </Select>
              </Field>
            )}
            <div className="sm:col-span-2">
              <Field label="Note">
                <div className="mb-1.5"><VoiceButton onText={(t) => setF((x) => ({ ...x, note: x.note ? `${x.note} ${t}` : t }))} /></div>
                <textarea value={f.note} onChange={(e) => set('note', e.target.value)} rows={3}
                  className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
              </Field>
            </div>
            </div>
          </details>
          {error && <div className="mt-4"><Notice tone="bad">{error}</Notice></div>}
          <div className="mt-5 flex gap-2">
            <Button variant="accent" onClick={save} disabled={saving}>{saving ? 'Saving…' : 'Save enquiry'}</Button>
            <Link href="/sales/pipeline"><Button variant="ghost">Cancel</Button></Link>
          </div>
        </Card>
        <div className="space-y-4">
          {dups.length > 0 && (
            <Card title="Possible duplicate">
              <p className="mb-2 text-xs text-ms-muted">
                This {dups[0].match === 'phone' ? 'number' : 'email'} is already on file. You can still save. If two people claim the same customer, the Sales Head decides.
              </p>
              <ul className="space-y-2 text-sm">
                {dups.map((d) => (
                  <li key={d.contact_id} className="rounded-ms border border-ms-line p-2">
                    <div className="font-semibold">{d.contact_name}</div>
                    <div className="text-xs text-ms-muted">
                      {d.lead_title ? `${d.lead_title} · ${settings.stageName(d.stage_code)} · ${d.owner_name || 'Unassigned'}` : 'No lead yet'}
                    </div>
                  </li>
                ))}
              </ul>
            </Card>
          )}
          <Notice>
            The customer&apos;s number is visible only to you, your managers, Accounts and the Super Admin. Others see it masked.
          </Notice>
        </div>
      </div>
    </>
  );
}
