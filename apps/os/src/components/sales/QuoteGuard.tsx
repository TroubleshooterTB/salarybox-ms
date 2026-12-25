'use client';

// Pieces of the quote builder that keep a quotation right: the size boxes (with the catalogue size and hints),
// the "quote check" list, payment terms picked from set schedules, and the customer's approval of the final sizes.

import { useEffect, useMemo, useState } from 'react';
import { AlertTriangle, CheckCircle2, CircleAlert, Copy } from 'lucide-react';
import { Badge, Button, Card, Field, Input, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import {
  type Dims, type Issue, type TopRule, SIZE_LABEL, TOP_MATERIAL, fillTerms, num, ruleText, sizeKeys, sizeState, sizeText,
  topSuggest, topText, usesDia,
} from '@/lib/quoteGuard';

export interface Schedule { code: string; name: string; stages: { pct: number; label: string }[]; free: boolean; usual: boolean }
export interface SpecAnswer { approved: boolean; method: string; name: string | null; note: string | null; at: string; current: boolean }
export interface Guard {
  tolerance_pct: number; payment_schedule: string | null; terms_status: 'ok' | 'needed' | 'pending' | 'approved' | 'rejected';
  terms_request_note: string | null; terms_decision_note: string | null; terms_text: string | null; schedules: Schedule[];
  checks: Issue[]; spec_needed: boolean; spec_ok: boolean; spec_answers: SpecAnswer[]; spec_link_open: boolean;
}

const box = 'mt-0.5 h-8 w-full rounded-ms border bg-ms-surface px-2 text-sm text-ms-ink disabled:opacity-70';

/** Size boxes for one quote line, each with the catalogue size under it */
export function SizeBoxes({ cat, dims, rule, tol, editable, isCatalogue, onChange, costingHref, hideFar }: {
  cat?: Dims | null; dims: Record<string, string>; rule?: TopRule | null; tol: number; editable: boolean; isCatalogue: boolean;
  onChange: (d: Record<string, string>) => void; costingHref: string; hideFar?: boolean;
}) {
  const round = usesDia(cat, dims);
  const keys = isCatalogue ? sizeKeys(cat, dims) : round ? ['dia', 'h'] : ['l', 'w', 'h'];
  const states = sizeState({ cat, dims }, tol).filter((s) => keys.includes(s.key));
  const changed = states.some((s) => s.pct !== null);
  const far = states.some((s) => s.far);
  const set = (k: string, v: string) => onChange({ ...dims, [k]: v.replace(/[^\d.]/g, '') });
  const frame = { l: dims.l || cat?.l, w: dims.w || cat?.w, dia: dims.dia || cat?.dia } as Dims;
  const sug = rule ? topSuggest(rule, frame) : null;
  const topKeys = num(frame.dia) ? ['top_dia'] : num(frame.w) ? ['top_l', 'top_w'] : ['top_l'];
  const sugText = sug ? topText(sug, rule?.material).replace(/^.*: /, '') : '';
  const sugDiffers = sug && Object.entries(sug).some(([k, v]) => num(dims[k]) !== num(v));

  return (
    <div className="rounded-ms bg-ms-surface-2 p-2.5">
      <div className="mb-1 flex flex-wrap items-center gap-2 text-[11px] font-semibold uppercase tracking-wide text-ms-muted">
        Size in mm
        {!isCatalogue && editable && (
          <button className="font-semibold normal-case tracking-normal text-ms-accent hover:underline"
            onClick={() => onChange(round ? { ...dims, dia: '', l: dims.dia || '', w: '' } : { ...dims, l: '', w: '', dia: dims.l || '' })}>
            {round ? 'Square / rectangle' : 'Round (diameter)'}
          </button>
        )}
      </div>
      <div className="grid grid-cols-3 gap-2 sm:grid-cols-6">
        {keys.map((k) => {
          const s = states.find((x) => x.key === k);
          const tone = s?.hint ? 'border-ms-bad' : s?.far ? 'border-ms-bad' : s?.pct != null ? 'border-ms-warn' : 'border-ms-line';
          return (
            <label key={k} className="text-[11px] text-ms-muted">{SIZE_LABEL[k]}
              <input value={dims[k] ?? ''} placeholder={s?.cat ? String(s.cat) : ''} disabled={!editable} inputMode="decimal" onChange={(e) => set(k, e.target.value)} className={`${box} ${tone}`} />
              <span className={`block text-[10px] ${s?.pct != null ? 'font-semibold text-ms-warn' : ''}`}>
                {s?.cat ? (s.pct != null ? `catalogue ${s.cat} (${s.pct > 0 ? '+' : ''}${Math.round(s.pct)}%)` : 'as catalogue') : isCatalogue ? 'not in catalogue' : '\u00a0'}
              </span>
            </label>
          );
        })}
      </div>
      {states.filter((s) => s.hint).map((s) => (
        <p key={s.key} className="mt-1 flex flex-wrap items-center gap-2 text-xs font-semibold text-ms-bad">
          <AlertTriangle className="h-3.5 w-3.5" /> {SIZE_LABEL[s.key]} {s.value} {s.hint!.text}
          {editable && <button className="rounded border border-ms-bad px-1.5 py-0.5 text-[11px] hover:bg-ms-bad hover:text-white" onClick={() => set(s.key, String(s.hint!.fix))}>Use {s.hint!.fix}</button>}
        </p>
      ))}
      {changed && (
        <label className="mt-2 block text-[11px] text-ms-muted">Why is the size different from the catalogue? <span className="text-ms-bad">*</span>
          <input value={dims.why || ''} disabled={!editable} onChange={(e) => onChange({ ...dims, why: e.target.value })} spellCheck
            placeholder="Fits the customer's balcony, matches their sofa…" className={`${box} ${dims.why?.trim() ? 'border-ms-line' : 'border-ms-warn'}`} />
        </label>
      )}
      {far && !hideFar && (
        <p className="mt-1.5 text-xs text-ms-bad">More than {tol}% away from the catalogue: this is a new size, so Costing prices it first.{' '}
          <a href={costingHref} className="font-semibold underline">Ask Costing</a></p>
      )}
      {rule && (
        <div className="mt-2.5 border-t border-ms-line pt-2">
          <div className="mb-1 text-[11px] font-semibold uppercase tracking-wide text-ms-muted">{TOP_MATERIAL[rule.material] || 'Top'} top in mm</div>
          <div className="grid grid-cols-3 gap-2 sm:grid-cols-6">
            {topKeys.map((k) => (
              <label key={k} className="text-[11px] text-ms-muted">{SIZE_LABEL[k]}
                <input value={dims[k] ?? ''} disabled={!editable} inputMode="decimal" onChange={(e) => set(k, e.target.value)} className={`${box} border-ms-line`} />
              </label>
            ))}
          </div>
          <p className="mt-1 text-[11px] text-ms-muted">{ruleText(rule)}.{sug && <> For this frame: <b className="text-ms-ink">{sugText}</b>
            {editable && sugDiffers && <button className="ml-2 font-semibold text-ms-accent hover:underline" onClick={() => onChange({ ...dims, ...Object.fromEntries(Object.entries(sug).map(([k, v]) => [k, String(v)])) })}>Use it</button>}</>}</p>
        </div>
      )}
    </div>
  );
}

/** One line: what this item prints as, so there is never a second size */
export function PrintsAs({ name, dims, cat, rule, note }: { name: string; dims: Record<string, string>; cat?: Dims | null; rule?: TopRule | null; note: string }) {
  const own = Object.keys(dims).some((k) => k !== 'why' && dims[k] !== '');
  const size = sizeText(own ? dims : cat || {});
  const top = rule ? topText(dims, rule.material) : '';
  const parts = [name, size && `Size ${size}`, top, note && `Customisation: ${note}`].filter(Boolean);
  return <p className="truncate text-[11px] text-ms-muted" title={parts.join(' · ')}><span className="font-semibold">Customer sees:</span> {parts.join(' · ')}</p>;
}

/** The list of things to fix (stop) and to check (tick) before sending */
export function CheckPanel({ issues, ack, onAck, dirty, hasItems, onGo }: {
  issues: Issue[]; ack: Set<string>; onAck: (k: string, on: boolean) => void; dirty: boolean; hasItems: boolean; onGo: (item: number | null) => void;
}) {
  const stops = issues.filter((i) => i.level === 'stop');
  const checks = issues.filter((i) => i.level === 'check');
  const open = checks.filter((c) => !ack.has(issueKey(c)));
  const tone = stops.length ? 'border-ms-bad' : open.length ? 'border-ms-warn' : 'border-ms-ok';
  return (
    <section id="quote-check" className={`rounded-ms border-2 ${tone} bg-ms-surface p-4 shadow-ms`}>
      <div className="mb-2 flex items-center gap-2">
        {stops.length ? <CircleAlert className="h-5 w-5 text-ms-bad" /> : open.length ? <AlertTriangle className="h-5 w-5 text-ms-warn" /> : <CheckCircle2 className="h-5 w-5 text-ms-ok" />}
        <h3 className="text-[15px] font-bold">Quote check</h3>
      </div>
      {!hasItems ? <p className="text-sm text-ms-muted">Add items, then the check tells you what to fix before sending.</p>
        : stops.length === 0 && open.length === 0 ? <p className="text-sm font-semibold text-ms-ok">All clear. Ready to send.</p>
        : <p className="mb-2 text-sm">{[stops.length ? `${stops.length} to fix` : '', open.length ? `${open.length} to check` : ''].filter(Boolean).join(' · ')}</p>}
      {stops.length > 0 && (
        <ul className="space-y-1.5">
          {stops.map((s) => (
            <li key={issueKey(s)}>
              <button onClick={() => onGo(s.item)} className="w-full rounded-[10px] bg-ms-bad-soft px-2.5 py-1.5 text-left text-xs text-ms-ink hover:opacity-90">
                <span className="font-bold text-ms-bad">Fix: </span>{s.text}
              </button>
            </li>
          ))}
        </ul>
      )}
      {checks.length > 0 && (
        <ul className="mt-2 space-y-1.5">
          {checks.map((c) => {
            const k = issueKey(c);
            return (
              <li key={k} className="flex items-start gap-2 rounded-[10px] bg-ms-warn-soft px-2.5 py-1.5 text-xs">
                <input type="checkbox" className="mt-0.5" checked={ack.has(k)} onChange={(e) => onAck(k, e.target.checked)} aria-label="I checked this" />
                <button onClick={() => onGo(c.item)} className="text-left"><span className="font-bold text-ms-warn">Check: </span>{c.text}</button>
              </li>
            );
          })}
        </ul>
      )}
      {checks.length > 0 && <p className="mt-2 text-[11px] text-ms-muted">Tick each one when you have checked it. Ticks are kept with the quote.</p>}
      {dirty && hasItems && <p className="mt-2 text-[11px] font-semibold text-ms-warn">Unsaved changes. The quote is checked again when you save.</p>}
    </section>
  );
}
export const issueKey = (i: Issue) => `${i.code}|${i.item ?? ''}|${i.text}`;

/** Payment terms picked from set schedules, how long the quote is valid, and the terms the customer reads */
export function TermsCard({ quoteId, guard, editable, segmentName, usualDays, quoteDate, validUntil, onValid, terms, brand, gstIncl, onChanged }: {
  quoteId: string; guard: Guard; editable: boolean; segmentName: string; usualDays: number; quoteDate: string | null; validUntil: string;
  onValid: (d: string) => void; terms: string[]; brand: string; gstIncl: boolean; onChanged: (advance: number) => void;
}) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [reason, setReason] = useState('');
  const pick = async (s: Schedule) => {
    setBusy(true); setErr('');
    const { error } = await supabase.rpc('os_quote_terms_set', { p_quote: quoteId, p_code: s.code });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    onChanged(Number(s.stages[0]?.pct || 0));
  };
  const call = async (fn: string, args: Record<string, unknown>) => {
    setBusy(true); setErr('');
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) return setErr(rpcError(error));
    setReason('');
    onChanged(-1);
  };
  const base = quoteDate ? new Date(quoteDate) : new Date();
  const plus = (n: number) => { const d = new Date(base); d.setDate(d.getDate() + n); return d.toISOString().slice(0, 10); };
  const days = validUntil ? Math.round((+new Date(validUntil) - +base) / 864e5) : usualDays;
  const chosen = guard.schedules.find((s) => s.code === guard.payment_schedule);
  const filled = fillTerms(terms, {
    validUntil: validUntil ? new Date(validUntil).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' }) : '—',
    advancePct: Number(chosen?.stages[0]?.pct ?? 50), gstIncl, brand, validityDays: String(days), payment: guard.terms_text || '',
  });
  const locked = !editable || guard.terms_status === 'pending';
  return (
    <Card title="Payment terms" subtitle="Pick one. The printed quote and the order use exactly these.">
      {err && <div className="mb-2"><Notice tone="bad">{err}</Notice></div>}
      <div className="space-y-2">
        {guard.schedules.map((s) => {
          const on = s.code === guard.payment_schedule;
          return (
            <button key={s.code} disabled={locked || busy} onClick={() => !on && pick(s)}
              className={`w-full rounded-[12px] border p-2.5 text-left text-sm transition ${on ? 'border-ms-accent bg-ms-accent-soft' : 'border-ms-line hover:border-ms-ink'} disabled:cursor-default`}>
              <span className="flex items-center gap-2">
                <span className={`h-3.5 w-3.5 shrink-0 rounded-full border-2 ${on ? 'border-ms-accent bg-ms-accent' : 'border-ms-line'}`} />
                <span className="font-semibold">{s.name}</span>
              </span>
              <span className="mt-1 flex flex-wrap gap-1 pl-5">
                {s.usual && <Badge tone="ok">Usual for {segmentName}</Badge>}
                {!s.free && <Badge tone="warn">Needs Sales Head approval</Badge>}
              </span>
            </button>
          );
        })}
      </div>
      {guard.terms_status === 'needed' && editable && (
        <div className="mt-3 rounded-[12px] bg-ms-warn-soft p-2.5">
          <p className="mb-1.5 text-xs">These terms are not usual for {segmentName}. Ask the Sales Head, or pick the usual terms.</p>
          <Input placeholder="Reason (repeat customer, big project…)" value={reason} onChange={(e) => setReason(e.target.value)} />
          <Button size="sm" className="mt-2" disabled={busy || !reason.trim()} onClick={() => call('os_quote_terms_ask', { p_quote: quoteId, p_note: reason })}>Ask for approval</Button>
        </div>
      )}
      {guard.terms_status === 'pending' && (
        <div className="mt-3 rounded-[12px] bg-ms-warn-soft p-2.5 text-xs">
          Waiting for the Sales Head to approve{guard.terms_request_note ? ` (“${guard.terms_request_note}”)` : ''}.
          {editable !== undefined && <Button size="sm" variant="ghost" className="ml-2" disabled={busy} onClick={() => call('os_quote_terms_withdraw', { p_quote: quoteId })}>Withdraw</Button>}
        </div>
      )}
      {guard.terms_status === 'approved' && <p className="mt-2 text-xs text-ms-ok">Approved{guard.terms_decision_note ? `: “${guard.terms_decision_note}”` : ''}.</p>}
      {guard.terms_status === 'rejected' && <p className="mt-2 text-xs text-ms-bad">Declined{guard.terms_decision_note ? `: “${guard.terms_decision_note}”` : ''}. Pick other terms.</p>}

      <div className="mt-4 border-t border-ms-line pt-3">
        <p className="mb-1.5 text-xs font-semibold">Quote valid for</p>
        <div className="flex flex-wrap gap-1.5">
          {[...new Set([usualDays, 15, 30])].sort((a, b) => a - b).map((n) => (
            <button key={n} disabled={!editable} onClick={() => onValid(plus(n))}
              className={`rounded-full border px-2.5 py-1 text-xs ${days === n ? 'border-ms-accent bg-ms-accent-soft font-semibold' : 'border-ms-line hover:border-ms-ink'}`}>
              {n} days{n === usualDays ? ' (usual)' : ''}
            </button>
          ))}
        </div>
        <p className="mt-1 text-[11px] text-ms-muted">Valid till {validUntil ? when(validUntil, false) : '—'}{days > usualDays ? ` · longer than usual for ${segmentName}` : ''}</p>
      </div>
      <details className="mt-3 border-t border-ms-line pt-2">
        <summary className="cursor-pointer text-xs font-semibold text-ms-accent">Terms the customer reads</summary>
        <ol className="mt-2 list-decimal space-y-1 pl-4 text-[11px] text-ms-muted">{filled.map((t, i) => <li key={i}>{t}</li>)}</ol>
        <p className="mt-1 text-[11px] text-ms-muted">These come from the brand terms and fill in by themselves. Do not type terms into notes.</p>
      </details>
    </Card>
  );
}

/** The customer approves the final sizes and details (by link, or the salesperson records what they said) */
export function SpecApproval({ quoteId, leadId, guard, canEdit, dirty, onChanged }: {
  quoteId: string; leadId: string | null; guard: Guard; canEdit: boolean; dirty: boolean; onChanged: () => void;
}) {
  const [link, setLink] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [rec, setRec] = useState<{ method: string; name: string; note: string } | null>(null);
  const [phone, setPhone] = useState<string | null>(null);
  useEffect(() => {
    if (!leadId) return;
    supabase.from('sales_lead_list').select('contact_phone, phone_visible').eq('id', leadId).maybeSingle()
      .then(({ data }) => { const d = data as { contact_phone: string | null; phone_visible: boolean } | null; setPhone(d?.phone_visible ? d.contact_phone : null); });
  }, [leadId]);
  const last = guard.spec_answers[0];
  const make = async () => {
    setBusy(true); setErr('');
    const { data, error } = await supabase.rpc('os_share_make', { p_kind: 'quote', p_ref: quoteId, p_lead: leadId });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    setLink(`${window.location.origin}/s/${data}`);
    onChanged();
  };
  const record = async () => {
    if (!rec) return;
    setBusy(true); setErr('');
    const { error } = await supabase.rpc('os_quote_spec_record', { p_quote: quoteId, p: { method: rec.method, name: rec.name, note: rec.note, approve: true } });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    setRec(null); onChanged();
  };
  const wa = useMemo(() => {
    const text = `Please check the final sizes and details of your order and approve them here: ${link}`;
    let d = (phone || '').replace(/\D/g, ''); if (d.length === 10) d = '91' + d;
    return `https://wa.me/${d}?text=${encodeURIComponent(text)}`;
  }, [link, phone]);
  if (!guard.spec_needed && !guard.spec_answers.length) return null;
  return (
    <Card title="Customer approves the sizes" subtitle="Changed sizes and custom items are approved by the customer before the order is booked.">
      {err && <div className="mb-2"><Notice tone="bad">{err}</Notice></div>}
      {guard.spec_ok ? (
        <p className="flex items-center gap-1.5 text-sm text-ms-ok"><CheckCircle2 className="h-4 w-4" />
          Approved{last?.name ? ` by ${last.name}` : ''}{last ? ` · ${when(last.at)} · ${last.method === 'link' ? 'on the link' : last.method.replace('_', ' ')}` : ''}</p>
      ) : (
        <>
          {last && !last.approved && last.current && <p className="mb-2 rounded-[10px] bg-ms-warn-soft p-2 text-xs">Customer asked for changes: “{last.note}”</p>}
          {last && last.approved && !last.current && <p className="mb-2 text-xs text-ms-warn">The quote changed after the customer approved it, so they approve again.</p>}
          {canEdit && (dirty ? <p className="text-xs text-ms-muted">Save first.</p> : (
            <div className="space-y-2">
              <Button size="sm" className="w-full" disabled={busy} onClick={make}>{guard.spec_link_open ? 'Make a new approval link' : 'Make the approval link'}</Button>
              {link && (
                <div className="space-y-1.5 rounded-[10px] bg-ms-surface-2 p-2">
                  <p className="break-all text-[11px]">{link}</p>
                  <div className="flex gap-2">
                    <a href={wa} target="_blank" rel="noreferrer" className="flex-1"><Button size="sm" variant="accent" className="w-full">Send on WhatsApp</Button></a>
                    <Button size="sm" variant="ghost" onClick={() => navigator.clipboard?.writeText(link)}><Copy className="h-3.5 w-3.5" /></Button>
                  </div>
                  <p className="text-[11px] text-ms-muted">The customer sees each item with its picture, its one final size and finishes (no prices), and approves with their name.</p>
                </div>
              )}
              {!rec ? (
                <button className="text-xs font-semibold text-ms-accent hover:underline" onClick={() => setRec({ method: 'whatsapp', name: '', note: '' })}>The customer approved on WhatsApp or in person</button>
              ) : (
                <div className="space-y-2 rounded-[10px] border border-ms-line p-2">
                  <Field label="How"><Select value={rec.method} onChange={(e) => setRec({ ...rec, method: e.target.value })}>
                    <option value="whatsapp">On WhatsApp</option><option value="in_person">In person</option><option value="email">By email</option>
                  </Select></Field>
                  <Field label="Customer's name"><Input value={rec.name} onChange={(e) => setRec({ ...rec, name: e.target.value })} /></Field>
                  <Field label="What they said"><Input value={rec.note} onChange={(e) => setRec({ ...rec, note: e.target.value })} placeholder="“Sizes are fine, go ahead” (keep the screenshot in the quote files)" /></Field>
                  <div className="flex gap-2"><Button size="sm" disabled={busy || !rec.note.trim()} onClick={record}>Record approval</Button>
                    <Button size="sm" variant="ghost" onClick={() => setRec(null)}>Cancel</Button></div>
                </div>
              )}
            </div>
          ))}
        </>
      )}
    </Card>
  );
}
