'use client';

// One lead: contact (masked phone with a logged reveal), stage, follow-ups and activity log, quotes, files.

import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import Attachments from '@/components/os/Attachments';
import LeadPartnerPanel from '@/components/network/LeadPartnerPanel';
import LeadKitPanel from '@/components/sales/LeadKitPanel';
import ClosingGuide, { NEXT_STEPS } from '@/components/sales/ClosingGuide';
import LeadMarketingPanel from '@/components/sales/LeadMarketingPanel';
import LeadForecast from '@/components/sales/LeadForecast';
import CollaboratorLink from '@/components/sales/CollaboratorLink';
import LeadDiscussion from '@/components/sales/LeadDiscussion';
import AskHelp from '@/components/sales/AskHelp';
import WhatsAppSend from '@/components/sales/WhatsAppSend';
import { ContactExtrasCard, LeadSiteCard } from '@/components/sales/ContactExtras';
import { COLLAB_LABEL } from '@/lib/collab';
import VoiceButton from '@/components/os/VoiceButton';
import CopyQuote from '@/components/sales/CopyQuote';
import LeadPresentations from '@/components/presentation/LeadPresentations';
import ForgetCustomer from '@/components/privacy/ForgetCustomer';
import AdminDelete from '@/components/os/AdminDelete';
import {
  type LeadRow, type QuoteRow, QUOTE_STATE, QUOTE_TYPE, TEMP_TONE, ago, inDays, isOverdue, money, rpcError,
  telHref, toLocalInput, useSalesSettings, when,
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
  const [step, setStep] = useState('');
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
    if (open && kind !== 'note' && !step) { setError('Pick the next step you agreed with the customer (or "No next step agreed").'); return; }
    setSaving(true);
    const ok = await run(async () => {
      const r = await supabase.rpc('os_lead_log', {
        p_lead: lead.id, p_kind: kind, p_body: body, p_next_followup: open && next ? new Date(next).toISOString() : null,
      });
      if (r.error || !step || kind === 'note') return r;
      return supabase.rpc('os_lead_activity_next_step', { p_activity: r.data as string, p_step: step });
    });
    setSaving(false);
    if (ok) { setBody(''); setStep(''); setNext(toLocalInput(inDays(3))); }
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
      <div className="mb-2 text-xs text-ms-muted"><Link href="/sales/pipeline" className="hover:underline">Pipeline</Link> / Enquiry</div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{[lead.contact_salutation, lead.contact_name || lead.title].filter(Boolean).join(' ')}
          {lead.contact_kind && COLLAB_LABEL[lead.contact_kind] && <Badge tone="accent">{COLLAB_LABEL[lead.contact_kind]}</Badge>}
          {lead.temperature && <Badge tone={TEMP_TONE[lead.temperature]}>{lead.temperature}</Badge>}
          <Badge tone={lead.stage_code === 'won' ? 'ok' : lead.stage_code === 'lost' ? 'bad' : 'accent'}>{settings.stageName(lead.stage_code)}</Badge>
          {lead.archived && <Badge>archived</Badge>}
          {tags.map((t) => <Badge key={t}>{t}</Badge>)}</span>}
        subtitle={[lead.product_interest || lead.title, lead.brand_code, settings.segmentName(lead.segment_code),
          settings.sourceName(lead.source_code), lead.owner_name ? 'Owner: ' + lead.owner_name : 'Unassigned'].filter(Boolean).join(' · ')}
        actions={<>{canEdit && !editing && <Button variant="ghost" onClick={startEdit}>Edit details</Button>}<AdminDelete kind="lead" id={id} after="/sales/pipeline" /></>}
      />
      {error && <div className="mb-4"><Notice tone="bad">{error}</Notice></div>}

      {/* Journey: where this enquiry is, and the one next step */}
      {(() => {
        const flow = settings.stages.filter((x) => x.code !== 'lost');
        const idx = lead.stage_code === 'lost' ? -1 : flow.findIndex((x) => x.code === lead.stage_code);
        const won = lead.stage_code === 'won';
        const nextStage = idx >= 0 && idx < flow.length - 1 ? flow[idx + 1] : null;
        const order = quotes.find((q) => (q as QuoteRow & { order_id?: string | null }).order_id) as (QuoteRow & { order_id?: string | null; order_ref?: string | null }) | undefined;
        const tip = lead.stage_code === 'lost' ? `Lost: ${settings.lostName(lead.lost_reason_code)}${lead.lost_note ? ` · ${lead.lost_note}` : ''}`
          : won ? 'Order booked. Follow it on the order page.'
          : lead.stage_code === 'new' ? 'Call the customer and find out what they need'
          : quotes.length === 0 ? 'Make a Selection quote with the options the customer liked'
          : lead.stage_code === 'negotiation' ? 'Agree the price, take the advance and book the order from the quote'
          : lead.stage_code === 'quote_sent' ? 'Follow up on the quote and agree the final price'
          : lead.stage_code === 'site_visit' ? 'Send the quote after the visit'
          : 'Book a site visit or showroom meeting, then send the quote';
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            {idx >= 0 && <Steps steps={flow.map((x) => x.name)} current={won ? flow.length : idx} />}
            <div className={`${idx >= 0 ? 'mt-4' : ''} flex flex-wrap items-center gap-3 rounded-[12px] px-4 py-3 ${lead.stage_code === 'lost' ? 'bg-ms-bad-soft' : 'bg-ms-accent-soft'}`}>
              <span className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-full text-white ${lead.stage_code === 'lost' ? 'bg-ms-bad' : 'bg-ms-accent'}`}><ArrowRight className="h-4 w-4" /></span>
              <div className="min-w-[200px] flex-1 text-sm"><span className={`font-bold ${lead.stage_code === 'lost' ? 'text-ms-bad' : 'text-ms-accent'}`}>{lead.stage_code === 'lost' ? '' : 'Next step: '}</span>
                <span className="font-semibold text-ms-ink">{tip}</span></div>
              {won && order?.order_id && <Link href={`/orders/${order.order_id}`}><Button size="sm" variant="accent">Open order {order.order_ref}</Button></Link>}
              {canEdit && !won && lead.stage_code !== 'lost' && (
                <div className="flex flex-wrap items-center gap-2">
                  {nextStage && nextStage.code !== 'won' && <Button size="sm" variant="accent" onClick={() => setStage(nextStage.code)}>Move to {nextStage.name}</Button>}
                  <Button size="sm" variant="ghost" onClick={() => setLostOpen(true)}>Mark lost</Button>
                  <Select className="h-8 w-auto text-xs" value="" onChange={(e) => {
                    const c = e.target.value; if (!c) return;
                    if (c === 'lost') setLostOpen(true); else if (c === 'won') { if (confirm('Mark this enquiry as won?')) setStage('won'); } else setStage(c);
                  }}>
                    <option value="">Other stage…</option>
                    {settings.stages.filter((x) => x.code !== lead.stage_code).map((x) => <option key={x.code} value={x.code}>{x.name}</option>)}
                  </Select>
                </div>
              )}
              {canEdit && (won || lead.stage_code === 'lost') && (
                <Select className="h-8 w-auto text-xs" value="" onChange={(e) => e.target.value && setStage(e.target.value)}>
                  <option value="">Reopen at…</option>
                  {settings.stages.filter((x) => !['won', 'lost'].includes(x.code)).map((x) => <option key={x.code} value={x.code}>{x.name}</option>)}
                </Select>
              )}
            </div>
          </div>
        );
      })()}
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

          {open && <ClosingGuide leadId={lead.id} />}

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
              <div className="mb-1.5"><VoiceButton onText={(t) => setBody((x) => (x ? `${x} ${t}` : t))} /></div>
              <textarea value={body} onChange={(e) => setBody(e.target.value)} rows={3} placeholder="What was discussed? What did they agree to?"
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
                {open && kind !== 'note' && (
                  <Field label="Next step agreed *">
                    <Select value={step} onChange={(e) => setStep(e.target.value)} className="w-auto">
                      <option value="">Choose…</option>
                      {NEXT_STEPS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
                    </Select>
                  </Field>
                )}
                <Button onClick={logActivity} disabled={saving}>{saving ? 'Saving…' : 'Save'}</Button>
              </div>
            </Card>
          )}

          <LeadDiscussion leadId={lead.id} />
          {open && <AskHelp leadId={lead.id} compact />}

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
                        {a.meta?.next_step ? <span className="ml-1 rounded-ms bg-ms-surface-2 px-1">next: {(NEXT_STEPS.find(([k]) => k === a.meta.next_step)?.[1] || String(a.meta.next_step)).toLowerCase()}</span> : null}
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
          <Card title="Customer and follow-up">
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
            </div>
            <div className="mt-3 border-t border-ms-line/70 pt-3"><div className="space-y-1 text-sm">
              <div className={isOverdue(lead.next_followup_at) && open ? 'font-semibold text-ms-bad' : ''}>
                {open ? (lead.next_followup_at ? `Next: ${when(lead.next_followup_at)}` : 'No date set') : 'Closed ' + when(lead.closed_at, false)}
              </div>
              <div className="text-xs text-ms-muted">Last activity {ago(lead.last_activity_at)} · Created {when(lead.created_at, false)}</div>
              {lead.expected_value != null && <div className="text-xs text-ms-muted">Expected value {money(lead.expected_value)}</div>}
              {lead.stage_code === 'lost' && (
                <div className="text-xs text-ms-bad">Lost: {settings.lostName(lead.lost_reason_code)}{lead.lost_note ? ` · ${lead.lost_note}` : ''}</div>
              )}
            </div>
            </div>
            {phone && (
              <div className="mt-3 flex flex-wrap items-start gap-2">
                <a href={telHref(phone)} className="flex-1"><Button className="w-full" variant="ghost">Call</Button></a>
                <div className="flex-1"><WhatsAppSend phone={phone} name={lead.contact_name} leadId={canEdit ? lead.id : undefined}
                  prefer={lead.stage_code === 'new' ? 'First hello' : 'Follow-up'} onSent={load} /></div>
              </div>
            )}
          </Card>

          {open && <LeadForecast leadId={lead.id} confidence={lead.confidence_pct} deadline={lead.deadline} expected={lead.expected_value}
            canEdit={canEdit} onSaved={load} key={`${lead.confidence_pct}-${lead.deadline}`} />}
          <CollaboratorLink leadId={lead.id} collaboratorId={lead.architect_contact_id} name={lead.architect_name} kind={lead.architect_kind}
            canEdit={canEdit} onSaved={load} />
          <LeadSiteCard leadId={lead.id} collaboratorId={lead.architect_contact_id} canEdit={canEdit} key={`site-${lead.architect_contact_id}`} />
          {lead.contact_id && <ContactExtrasCard contactId={lead.contact_id} />}

          <Card title={`Quotes (${quotes.length})`}>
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
            {access.can('sales.quotes', 'create') && canEdit && open && (
              <div className="mt-3 flex flex-wrap gap-2 border-t border-ms-line/70 pt-3">
                <Button size="sm" variant="accent" onClick={() => newQuote('selection')}>+ Selection quote</Button>
                <Button size="sm" variant="ghost" onClick={() => newQuote('primary')}>+ Final quote</Button>
                <CopyQuote leadId={lead.id} />
                <Link href={`/sales/costing/new?lead=${lead.id}`}><Button size="sm" variant="ghost">Ask for a price</Button></Link>
              </div>
            )}
          </Card>

          <LeadPresentations leadId={lead.id} canAdd={canEdit && open} />

          {open && <LeadKitPanel leadId={lead.id} phone={phone} name={lead.contact_name || null} />}

          <details className="group rounded-ms border border-ms-line/70 bg-ms-surface shadow-ms">
            <summary className="flex cursor-pointer list-none items-center gap-2 px-5 py-4 text-[15px] font-bold">
              <MoreHorizontal className="h-4 w-4 text-ms-muted" /> More for this enquiry
            </summary>
            <div className="space-y-4 px-3 pb-3">
          {open && <LeadPartnerPanel leadId={lead.id} />}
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
              }}>Delete this enquiry</button>
          )}
          {lead.contact_id && <ForgetCustomer contactId={lead.contact_id} />}
            </div>
          </details>
        </div>
      </div>
    </>
  );
}
