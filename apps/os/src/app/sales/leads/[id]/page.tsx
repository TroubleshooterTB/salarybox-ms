'use client';

// One lead: contact (masked phone with a logged reveal), stage, follow-ups and activity log, quotes, files.

import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import Attachments from '@/components/os/Attachments';
import LeadPartnerPanel from '@/components/network/LeadPartnerPanel';
import LeadKitPanel from '@/components/sales/LeadKitPanel';
import LeadMarketingPanel from '@/components/sales/LeadMarketingPanel';
import {
  type LeadRow, type QuoteRow, QUOTE_STATE, QUOTE_TYPE, TEMP_TONE, ago, inDays, isOverdue, money, rpcError,
  telHref, toLocalInput, useSalesSettings, waHref, when,
} from '@/lib/sales';

interface Activity {
  id: string; kind: string; body: string | null; meta: Record<string, string | number | null>; created_at: string;
  author_name: string | null;
}
interface Person { id: string; full_name: string; job_title: string | null }

const KINDS = [
  ['call', 'Call'], ['whatsapp', 'WhatsApp'], ['visit', 'Site visit'], ['meeting', 'Showroom meeting'], ['email', 'Email'], ['note', 'Note'],
] as const;
const KIND_LABEL: Record<string, string> = {
  call: 'Call', whatsapp: 'WhatsApp', visit: 'Site visit', meeting: 'Meeting', email: 'Email', note: 'Note',
  stage: 'Stage', assign: 'Assigned', quote: 'Quote', enquiry: 'Enquiry',
};

export default function LeadPage() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const access = useWorkspaceAccess();
  const settings = useSalesSettings();
  const [lead, setLead] = useState<LeadRow | null>(null);
  const [acts, setActs] = useState<Activity[]>([]);
  const [tags, setTags] = useState<string[]>([]);
  const [quotes, setQuotes] = useState<QuoteRow[]>([]);
  const [revealed, setRevealed] = useState<{ phone: string | null; email: string | null } | null>(null);
  const [error, setError] = useState('');
  const [notFound, setNotFound] = useState(false);

  // activity form
  const [kind, setKind] = useState<string>('call');
  const [body, setBody] = useState('');
  const [next, setNext] = useState(toLocalInput(inDays(3)));
  const [saving, setSaving] = useState(false);
  // dialogs
  const [lostOpen, setLostOpen] = useState(false);
  const [lost, setLost] = useState({ reason: '', note: '' });
  const [editing, setEditing] = useState(false);
  const [edit, setEdit] = useState<Record<string, string>>({});
  const [people, setPeople] = useState<Person[]>([]);
  const [assignTo, setAssignTo] = useState('');

  const load = useCallback(async () => {
    const [l, a, q, t] = await Promise.all([
      supabase.from('sales_lead_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('lead_activity_list').select('*').eq('lead_id', id).order('created_at', { ascending: false }).limit(200),
      supabase.from('sales_quote_list').select('*').eq('lead_id', id).order('created_at', { ascending: false }),
      supabase.from('lead_tag_list').select('tags').eq('lead_id', id).maybeSingle(),
    ]);
    if (l.error) setError(l.error.message);
    if (!l.data) { setNotFound(true); return; }
    setLead(l.data as LeadRow);
    setActs((a.data as Activity[]) || []);
    setQuotes((q.data as QuoteRow[]) || []);
    setTags(((t.data as { tags: string[] } | null)?.tags) || []);
  }, [id]);
  useEffect(() => { load(); }, [load]);

  useEffect(() => {
    if (!access.can('sales.leads', 'approve')) return;
    supabase.rpc('os_sales_people').then(({ data }) => setPeople((data as Person[]) || []));
  }, [access]);

  if (notFound) return <Notice>This lead doesn&apos;t exist or you can&apos;t see it.</Notice>;
  if (!lead) return <p className="text-sm text-ms-muted">Loading…</p>;

  const stage = settings.stages.find((s) => s.code === lead.stage_code);
  const open = stage ? !stage.is_closed : true;
  const canEdit = access.can('sales.leads', 'edit');
  const phone = revealed?.phone ?? (lead.phone_visible ? lead.contact_phone : null);
  const email = revealed?.email ?? (lead.phone_visible ? lead.contact_email : null);

  const run = async (fn: () => PromiseLike<{ error: { message: string } | null }>) => {
    setError('');
    const { error: e } = await fn();
    if (e) { setError(rpcError(e)); return false; }
    await load();
    return true;
  };

  const logActivity = async () => {
    setSaving(true);
    const ok = await run(() => supabase.rpc('os_lead_log', {
      p_lead: lead.id, p_kind: kind, p_body: body, p_next_followup: open && next ? new Date(next).toISOString() : null,
    }));
    setSaving(false);
    if (ok) { setBody(''); setNext(toLocalInput(inDays(3))); }
  };

  const setStage = (code: string, extra: { reason?: string; note?: string } = {}) =>
    run(() => supabase.rpc('os_lead_set_stage', {
      p_lead: lead.id, p_stage: code, p_lost_reason: extra.reason || null, p_note: extra.note || null,
      p_next_followup: !lead.next_followup_at || isOverdue(lead.next_followup_at) ? inDays(2).toISOString() : null,
    }));

  const reveal = async () => {
    const { data, error: e } = await supabase.rpc('os_lead_reveal_contact', { p_lead: lead.id });
    if (e) return setError(rpcError(e));
    const r = (data as { phone: string | null; email: string | null }[])?.[0];
    setRevealed(r || { phone: null, email: null });
  };

  const startEdit = () => {
    setEdit({
      name: lead.contact_name || '', city: lead.city || '', brand_id: lead.brand_id || '', segment_code: lead.segment_code || '',
      source_code: lead.source_code || '', temperature: lead.temperature || '', product_interest: lead.product_interest || '',
      expected_value: lead.expected_value != null ? String(Math.round(lead.expected_value)) : '',
      phone: phone || '', email: email || '',
    });
    setEditing(true);
  };
  const saveEdit = async () => {
    const contact: Record<string, string> = { name: edit.name, city: edit.city };
    if (lead.phone_visible) { contact.phone = edit.phone; contact.email = edit.email; }
    const ok = await run(() => supabase.rpc('os_lead_save', {
      p_id: lead.id,
      p: {
        contact, city: edit.city, brand_id: edit.brand_id, segment_code: edit.segment_code, source_code: edit.source_code,
        temperature: edit.temperature, product_interest: edit.product_interest, expected_value: edit.expected_value,
      },
    }));
    if (ok) setEditing(false);
  };

  const newQuote = async (type: 'selection' | 'primary') => {
    const { data, error: e } = await supabase.rpc('os_quote_create', { p_lead: lead.id, p_type: type, p_brand: lead.brand_id });
    if (e) return setError(rpcError(e));
    router.push(`/sales/quotes/${data}`);
  };

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/sales/pipeline" className="hover:underline">Pipeline</Link> / Lead</div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{lead.contact_name || lead.title}
          {lead.temperature && <Badge tone={TEMP_TONE[lead.temperature]}>{lead.temperature}</Badge>}
          <Badge tone={lead.stage_code === 'won' ? 'ok' : lead.stage_code === 'lost' ? 'bad' : 'accent'}>{settings.stageName(lead.stage_code)}</Badge>
          {lead.archived && <Badge>archived</Badge>}
          {tags.map((t) => <Badge key={t}>{t}</Badge>)}</span>}
        subtitle={[lead.product_interest || lead.title, lead.brand_code, settings.segmentName(lead.segment_code),
          settings.sourceName(lead.source_code), lead.owner_name ? 'Owner: ' + lead.owner_name : 'Unassigned'].filter(Boolean).join(' · ')}
        actions={canEdit && !editing && <Button variant="ghost" onClick={startEdit}>Edit details</Button>}
      />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}

      {/* Stage strip */}
      {canEdit && (
        <div className="mb-5 flex flex-wrap gap-1.5">
          {settings.stages.map((s) => {
            const on = s.code === lead.stage_code;
            return (
              <button key={s.code} disabled={on}
                onClick={() => (s.code === 'lost' ? setLostOpen(true)
                  : s.code === 'won' ? confirm('Mark this lead as won?') && setStage('won') : setStage(s.code))}
                className={`rounded-ms border px-3 py-1.5 text-xs font-semibold transition ${on
                  ? s.code === 'lost' ? 'border-ms-bad bg-ms-bad text-white' : 'border-ms-ink bg-ms-primary text-ms-on-primary'
                  : 'border-ms-line bg-ms-surface text-ms-muted hover:text-ms-ink'}`}>
                {s.name}
              </button>
            );
          })}
        </div>
      )}
      {lostOpen && (
        <Card title="Why was it lost?" className="mb-5">
          <div className="grid gap-3 sm:grid-cols-[220px_1fr_auto] sm:items-end">
            <Field label="Reason *">
              <Select value={lost.reason} onChange={(e) => setLost({ ...lost, reason: e.target.value })}>
                <option value="">Choose…</option>
                {settings.lostReasons.map((r) => <option key={r.code} value={r.code}>{r.name}</option>)}
              </Select>
            </Field>
            <Field label="Note (competitor, price gap…)">
              <Input value={lost.note} onChange={(e) => setLost({ ...lost, note: e.target.value })} />
            </Field>
            <div className="flex gap-2">
              <Button variant="danger" onClick={async () => { if (await setStage('lost', lost)) setLostOpen(false); }}>Mark lost</Button>
              <Button variant="ghost" onClick={() => setLostOpen(false)}>Cancel</Button>
            </div>
          </div>
        </Card>
      )}

      <div className="grid gap-5 lg:grid-cols-[1fr_340px]">
        <div className="space-y-5">
          {editing && (
            <Card title="Edit details">
              <div className="grid gap-3 sm:grid-cols-2">
                <Field label="Customer name"><Input value={edit.name} onChange={(e) => setEdit({ ...edit, name: e.target.value })} /></Field>
                <Field label="City"><Input value={edit.city} onChange={(e) => setEdit({ ...edit, city: e.target.value })} /></Field>
                {lead.phone_visible && <>
                  <Field label="Mobile"><Input value={edit.phone} onChange={(e) => setEdit({ ...edit, phone: e.target.value })} /></Field>
                  <Field label="Email"><Input value={edit.email} onChange={(e) => setEdit({ ...edit, email: e.target.value })} /></Field>
                </>}
                <Field label="Brand">
                  <Select value={edit.brand_id} onChange={(e) => setEdit({ ...edit, brand_id: e.target.value })}>
                    <option value="">—</option>
                    {settings.brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}
                  </Select>
                </Field>
                <Field label="Segment">
                  <Select value={edit.segment_code} onChange={(e) => setEdit({ ...edit, segment_code: e.target.value })}>
                    <option value="">—</option>
                    {settings.segments.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
                  </Select>
                </Field>
                <Field label="Source">
                  <Select value={edit.source_code} onChange={(e) => setEdit({ ...edit, source_code: e.target.value })}>
                    <option value="">—</option>
                    {settings.sources.map((s) => <option key={s.code} value={s.code}>{s.name}</option>)}
                  </Select>
                </Field>
                <Field label="How hot?">
                  <Select value={edit.temperature} onChange={(e) => setEdit({ ...edit, temperature: e.target.value })}>
                    <option value="">Not sure</option><option value="hot">Hot</option><option value="warm">Warm</option><option value="cold">Cold</option>
                  </Select>
                </Field>
                <Field label="Interested in"><Input value={edit.product_interest} onChange={(e) => setEdit({ ...edit, product_interest: e.target.value })} /></Field>
                <Field label="Estimated value (₹)"><Input value={edit.expected_value} inputMode="numeric" onChange={(e) => setEdit({ ...edit, expected_value: e.target.value.replace(/\D/g, '') })} /></Field>
              </div>
              <div className="mt-4 flex gap-2">
                <Button onClick={saveEdit}>Save</Button>
                <Button variant="ghost" onClick={() => setEditing(false)}>Cancel</Button>
              </div>
            </Card>
          )}

          {canEdit && (
            <Card title="Log what happened">
              <div className="mb-3 flex flex-wrap gap-1.5">
                {KINDS.map(([k, label]) => (
                  <button key={k} onClick={() => setKind(k)}
                    className={`rounded-ms border px-3 py-1 text-xs font-semibold ${kind === k ? 'border-ms-ink bg-ms-primary text-ms-on-primary' : 'border-ms-line text-ms-muted hover:text-ms-ink'}`}>
                    {label}
                  </button>
                ))}
              </div>
              <textarea value={body} onChange={(e) => setBody(e.target.value)} rows={3} placeholder="What was discussed? Next step?"
                className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
              <div className="mt-3 flex flex-wrap items-end gap-3">
                {open && (
                  <Field label="Next follow-up *">
                    <Input type="datetime-local" value={next} onChange={(e) => setNext(e.target.value)} className="w-auto" />
                  </Field>
                )}
                {open && (
                  <div className="flex gap-1">
                    {[1, 3, 7].map((n) => (
                      <Button key={n} size="sm" variant="ghost" onClick={() => setNext(toLocalInput(inDays(n)))}>+{n}d</Button>
                    ))}
                  </div>
                )}
                <Button onClick={logActivity} disabled={saving}>{saving ? 'Saving…' : 'Save'}</Button>
              </div>
            </Card>
          )}

          <Card title="Activity">
            {acts.length === 0 ? <p className="text-sm text-ms-muted">Nothing logged yet.</p> : (
              <ol className="space-y-3">
                {acts.map((a) => (
                  <li key={a.id} className="flex gap-3">
                    <div className="mt-1.5 h-2 w-2 shrink-0 rounded-full bg-ms-line" />
                    <div className="min-w-0">
                      <div className="text-xs text-ms-muted">
                        <span className="font-semibold text-ms-ink">{KIND_LABEL[a.kind] || a.kind}</span>
                        {a.kind === 'stage' && a.meta?.to ? ` → ${settings.stageName(String(a.meta.to))}` : ''}
                        {a.kind === 'stage' && a.meta?.lost_reason ? ` (${settings.lostName(String(a.meta.lost_reason))})` : ''}
                        {' · '}{a.author_name || (a.meta?.author ? String(a.meta.author) : 'System')} · {ago(a.created_at)}
                        {a.meta?.source === 'odoo' && <span className="ml-1 rounded-ms bg-ms-surface-2 px-1">from Odoo</span>}
                        {a.meta?.planned ? <span className="ml-1 rounded-ms bg-ms-surface-2 px-1">planned</span> : null}
                      </div>
                      {a.body && <p className="mt-0.5 whitespace-pre-wrap text-sm">{a.body}</p>}
                    </div>
                  </li>
                ))}
              </ol>
            )}
            {lead.legacy_odoo_id && (
              <p className="mt-4 border-t border-ms-line pt-3 text-xs text-ms-muted">
                Imported from Odoo (stage there: {lead.legacy_stage || '—'}). Its Odoo notes, follow-ups and stage changes are in the activity above.
              </p>
            )}
          </Card>
        </div>

        <div className="space-y-5">
          <Card title="Customer">
            <div className="space-y-1.5 text-sm">
              <div className="font-semibold">{lead.contact_name || '—'}</div>
              <div className="flex items-center justify-between gap-2">
                <span className={phone ? '' : 'text-ms-muted'}>{phone || lead.contact_phone || 'No mobile'}</span>
                {!phone && lead.contact_phone && (
                  <Button size="sm" variant="ghost" onClick={reveal} title="Your view is logged">Show number</Button>
                )}
              </div>
              <div className="text-ms-muted">{email || lead.contact_email || 'No email'}</div>
              <div className="text-ms-muted">{lead.city || '—'}</div>
              {lead.architect_name && <div className="text-ms-muted">Architect / interior designer: {lead.architect_name}</div>}
            </div>
            {phone && (
              <div className="mt-3 flex gap-2">
                <a href={telHref(phone)} className="flex-1"><Button className="w-full" variant="ghost">Call</Button></a>
                <a href={waHref(phone, `Hello ${lead.contact_name || ''}, this is from Minimal Stroke.`)} target="_blank" rel="noreferrer" className="flex-1">
                  <Button className="w-full" variant="ghost">WhatsApp</Button>
                </a>
              </div>
            )}
          </Card>

          <Card title="Follow-up">
            <div className="space-y-1 text-sm">
              <div className={isOverdue(lead.next_followup_at) && open ? 'font-semibold text-ms-bad' : ''}>
                {open ? (lead.next_followup_at ? `Next: ${when(lead.next_followup_at)}` : 'No date set') : 'Closed ' + when(lead.closed_at, false)}
              </div>
              <div className="text-xs text-ms-muted">Last activity {ago(lead.last_activity_at)} · Created {when(lead.created_at, false)}</div>
              {lead.expected_value != null && <div className="text-xs text-ms-muted">Expected value {money(lead.expected_value)}</div>}
              {lead.stage_code === 'lost' && (
                <div className="text-xs text-ms-bad">Lost: {settings.lostName(lead.lost_reason_code)}{lead.lost_note ? ` · ${lead.lost_note}` : ''}</div>
              )}
            </div>
          </Card>

          <Card title={`Quotes (${quotes.length})`}
            actions={access.can('sales.quotes', 'create') && canEdit && (
              <>
                <Button size="sm" variant="ghost" onClick={() => newQuote('selection')}>+ Selection</Button>
                <Button size="sm" variant="ghost" onClick={() => newQuote('primary')}>+ Primary</Button>
                <Link href={`/sales/costing/new?lead=${lead.id}`}><Button size="sm" variant="ghost">Request costing</Button></Link>
              </>
            )}>
            {quotes.length === 0 ? <p className="text-sm text-ms-muted">No quotes yet.</p> : (
              <ul className="divide-y divide-ms-line">
                {quotes.map((q) => (
                  <li key={q.id} className="py-2">
                    <Link href={`/sales/quotes/${q.id}`} className="flex items-center justify-between gap-2">
                      <div className="min-w-0">
                        <div className="truncate text-sm font-semibold">{q.number || q.legacy_number}</div>
                        <div className="text-xs text-ms-muted">{QUOTE_TYPE[q.quote_type || ''] || 'Quote'} · {when(q.quote_date, false)}
                          {(q as QuoteRow & { order_ref?: string | null }).order_ref && <span className="font-semibold text-ms-ok"> · Order {(q as QuoteRow & { order_ref?: string | null }).order_ref}</span>}</div>
                      </div>
                      <div className="text-right">
                        <div className="text-sm">{money(q.amount_total)}</div>
                        <Badge tone={q.state === 'sent' ? 'accent' : q.state === 'confirmed' ? 'ok' : q.state === 'cancelled' ? 'bad' : 'neutral'}>{QUOTE_STATE[q.state]}</Badge>
                      </div>
                    </Link>
                  </li>
                ))}
              </ul>
            )}
          </Card>

          {open && <LeadPartnerPanel leadId={lead.id} />}
          {open && <LeadKitPanel leadId={lead.id} phone={phone} name={lead.contact_name || null} />}
          <LeadMarketingPanel leadId={lead.id} />

          {access.can('sales.leads', 'approve') && people.length > 0 && (
            <Card title="Reassign">
              <div className="flex gap-2">
                <Select value={assignTo} onChange={(e) => setAssignTo(e.target.value)}>
                  <option value="">Choose a person…</option>
                  {people.filter((p) => p.id !== lead.owner_id).map((p) => <option key={p.id} value={p.id}>{p.full_name}</option>)}
                </Select>
                <Button variant="ghost" disabled={!assignTo}
                  onClick={async () => { if (await run(() => supabase.rpc('os_lead_assign', { p_lead: lead.id, p_owner: assignTo, p_note: null }))) setAssignTo(''); }}>
                  Give
                </Button>
              </div>
            </Card>
          )}

          <Attachments entityType="lead" entityId={lead.id} canAdd={canEdit} canRemove={access.can('sales.leads', 'delete')} />

          {access.can('sales.leads', 'delete') && (
            <button className="text-xs text-ms-muted hover:text-ms-bad"
              onClick={async () => {
                if (!confirm('Delete this lead? It can be restored by an all-leads editor.')) return;
                if (await run(() => supabase.rpc('os_lead_delete', { p_lead: lead.id, p_restore: false }))) router.push('/sales/pipeline');
              }}>Delete lead</button>
          )}
        </div>
      </div>
    </>
  );
}
