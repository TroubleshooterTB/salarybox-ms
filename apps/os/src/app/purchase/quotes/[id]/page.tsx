'use client';

// One quote request: the vendors asked, their quotes side by side (cheapest and fastest marked, with their delivery
// scores), a private link for each vendor to answer, and choosing one. Choosing a vendor that is not the cheapest, or
// with only one quote, needs a reason.

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Toggle } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { allPages } from '@/lib/allRows';
import { rpcError, waHref, when } from '@/lib/sales';
import Attachments from '@/components/os/Attachments';
import { RFQ_STATUS, RFQ_TONE, qty, rate, shadeText, shortDate, type Rfq, type RfqQuote, type Vendor } from '@/lib/purchase';

export default function QuoteRequest() {
  const { id } = useParams<{ id: string }>();
  const [r, setR] = useState<Rfq | null>(null);
  const [quotes, setQuotes] = useState<RfqQuote[]>([]);
  const [missing, setMissing] = useState(false);
  const [choose, setChoose] = useState<RfqQuote | null>(null);

  const load = useCallback(async () => {
    const [h, v] = await Promise.all([
      supabase.from('rfq_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('rfq_vendor_list').select('*').eq('rfq_id', id).order('created_at'),
    ]);
    if (!h.data) { setMissing(true); return; }
    setR(h.data as Rfq);
    setQuotes(((v.data as RfqQuote[]) || []).sort((a, b) => (a.status === 'quoted' ? 0 : 1) - (b.status === 'quoted' ? 0 : 1) || Number(a.rate ?? 1e12) - Number(b.rate ?? 1e12)));
  }, [id]);
  useEffect(() => { load(); }, [load]);

  if (missing) return <Notice>This quote request does not exist or you cannot see it.</Notice>;
  if (!r) return <p className="text-sm text-ms-muted">Loading…</p>;
  const open = r.status === 'open' && r.can_edit;
  const quoted = quotes.filter((q) => q.status === 'quoted');

  return (
    <>
      <div className="mb-2 text-sm"><Link href="/purchase/quotes" className="text-ms-muted hover:text-ms-ink">← Quote requests</Link></div>
      <PageHeader title={r.item_name} subtitle={[r.number, qty(r.qty, r.unit), shadeText(r.shade_code, r.shade_name), r.need_by ? 'needed by ' + shortDate(r.need_by) : null].filter(Boolean).join(' · ')}
        actions={<Badge tone={RFQ_TONE[r.status]}>{RFQ_STATUS[r.status]}</Badge>} />
      {r.status === 'decided' && (
        <div className="mb-4"><Notice tone="ok">Chose {r.chosen_vendor_name}{r.decided_by_name ? ` · ${r.decided_by_name}` : ''}{r.decided_at ? `, ${when(r.decided_at)}` : ''}{r.decision_reason ? ` · “${r.decision_reason}”` : ''}.
          {r.request_id ? <> An item to buy was raised: <Link href="/purchase/requests" className="underline">Items to buy</Link>.</> : null}</Notice></div>
      )}
      {r.status === 'cancelled' && <div className="mb-4"><Notice>Cancelled · {r.cancel_reason}</Notice></div>}
      {r.description && r.item_id && <p className="mb-3 text-sm">{r.description}</p>}
      {r.note && <p className="mb-3 text-sm text-ms-muted">Note for vendors: {r.note}</p>}

      <Card title={`Quotes (${quoted.length} of ${quotes.length})`} className="mb-4">
        {quotes.length === 0 ? <p className="text-sm text-ms-muted">No vendors asked yet.</p> : (
          <ul className="divide-y divide-ms-line">
            {quotes.map((q) => <QuoteRow key={q.id} q={q} r={r} open={open} onChoose={() => setChoose(q)} onDone={load} />)}
          </ul>
        )}
        {open && <AddVendors r={r} have={quotes.map((q) => q.vendor_id)} onDone={load} />}
      </Card>

      {choose && open && <Choose r={r} q={choose} quoted={quoted} onClose={() => setChoose(null)} onDone={() => { setChoose(null); load(); }} />}

      <Card title="Files" className="mb-4">
        <Attachments entityType="rfq" entityId={r.id} canAdd={r.can_edit} canRemove={r.can_edit} title="Drawings and samples for vendors" emptyText="Add a drawing or photo of what you want quoted." />
      </Card>
      {open && <CancelBox id={r.id} onDone={load} />}
    </>
  );
}

function QuoteRow({ q, r, open, onChoose, onDone }: { q: RfqQuote; r: Rfq; open: boolean; onChoose: () => void; onDone: () => void }) {
  const [entering, setEntering] = useState(false);
  const [files, setFiles] = useState(false);
  const [link, setLink] = useState('');
  const [error, setError] = useState('');
  const chosen = r.chosen_quote_id === q.id;
  const makeLink = async () => {
    setError('');
    const { data, error: e } = await supabase.rpc('os_vendor_link_create', { p_ref_type: 'rfq_vendor', p_ref_id: q.id });
    if (e) setError(rpcError(e)); else { setLink(`${window.location.origin}/v/${data as string}`); onDone(); }
  };
  const text = `${r.number} from Minimal Stroke Studio: please quote for ${qty(r.qty, r.unit)} ${r.item_name}.\nOpen this link to send your price:\n${link}`;
  const remove = async () => {
    const { error: e } = await supabase.rpc('os_rfq_vendor_remove', { p_id: q.id });
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <li className={`py-3 ${chosen ? 'rounded-ms bg-ms-bg px-2' : ''}`}>
      <div className="flex flex-wrap items-start justify-between gap-3">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-1 font-semibold">{q.vendor_name}
            {chosen && <Badge tone="ok">Chosen</Badge>}
            {q.cheapest && <Badge tone="ok">Cheapest</Badge>}
            {q.fastest && <Badge tone="accent">Fastest</Badge>}
            {q.expired && <Badge tone="bad">Price expired</Badge>}
            {q.flagged && <Badge tone="warn">Low score</Badge>}
          </div>
          <div className="text-xs text-ms-muted">
            {q.status === 'quoted' ? [q.quoted_via === 'link' ? 'sent by their link' : `typed in by ${q.entered_by_name || 'purchase'}`, q.quoted_at ? when(q.quoted_at) : null].filter(Boolean).join(' · ')
              : q.status === 'declined' ? 'Cannot supply' : q.link_seen_at ? `Opened the link ${when(q.link_seen_at)}` : q.link_created_at ? 'Link sent, not opened yet' : 'Not asked yet'}
            {q.on_time_pct != null && ` · ${Math.round(Number(q.on_time_pct))}% on time`}
          </div>
          {q.note && <div className="text-xs">“{q.note}”</div>}
        </div>
        {q.status === 'quoted' && (
          <div className="text-right text-sm">
            <div className="text-lg font-extrabold">{q.rate != null ? rate(q.rate) : '—'}<span className="text-xs font-normal text-ms-muted"> /{r.unit}</span></div>
            <div className="text-xs text-ms-muted">{[q.lead_days != null ? `${q.lead_days} days` : null, q.min_qty != null ? `min ${qty(q.min_qty, r.unit)}` : null,
              q.valid_until ? `valid to ${shortDate(q.valid_until)}` : null].filter(Boolean).join(' · ')}</div>
          </div>
        )}
      </div>
      {open && (
        <div className="mt-2 flex flex-wrap gap-2">
          {q.status === 'quoted' && !q.expired && <Button size="sm" onClick={onChoose}>Choose</Button>}
          <Button size="sm" variant="ghost" onClick={makeLink}>{q.link_created_at ? 'New vendor link' : 'Vendor link'}</Button>
          <Button size="sm" variant="ghost" onClick={() => setEntering((x) => !x)}>{entering ? 'Close' : q.status === 'quoted' ? 'Change quote' : 'Type in their quote'}</Button>
          <Button size="sm" variant="ghost" onClick={() => setFiles((x) => !x)}>Quote documents</Button>
          {q.status === 'asked' && <button onClick={remove} className="text-xs text-ms-muted hover:text-ms-bad">Remove</button>}
        </div>
      )}
      {link && (
        <div className="mt-2 rounded-ms border border-ms-line p-2">
          <div className="mb-2 break-all font-mono text-xs">{link}</div>
          <p className="mb-2 text-xs text-ms-muted">Send it now: the link is shown only once. Making a new one switches this off.</p>
          <div className="flex flex-wrap gap-2">
            <Button size="sm" onClick={() => window.open(waHref(q.vendor_phone, text), '_blank')} disabled={!q.vendor_phone}>WhatsApp{q.vendor_phone ? '' : ' (no phone saved)'}</Button>
            <Button size="sm" variant="ghost" onClick={() => window.open(`mailto:${q.vendor_email || ''}?subject=${encodeURIComponent('Request for quote ' + r.number)}&body=${encodeURIComponent(text)}`, '_blank')}>Email</Button>
            <Button size="sm" variant="ghost" onClick={() => navigator.clipboard?.writeText(link)}>Copy</Button>
          </div>
        </div>
      )}
      {entering && <EnterQuote q={q} unit={r.unit} onDone={() => { setEntering(false); onDone(); }} />}
      {files && (
        <div className="mt-2"><Attachments entityType="rfq_vendor" entityId={q.id} canAdd={open} canRemove={open} title="Quote documents" emptyText="The vendor's quotation, if they sent one." /></div>
      )}
      {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
    </li>
  );
}

function EnterQuote({ q, unit, onDone }: { q: RfqQuote; unit: string | null; onDone: () => void }) {
  const [f, setF] = useState({ rate: q.rate != null ? String(q.rate) : '', lead_days: q.lead_days != null ? String(q.lead_days) : '',
    min_qty: q.min_qty != null ? String(q.min_qty) : '', valid_until: q.valid_until || '', note: q.note || '' });
  const [error, setError] = useState('');
  const save = async (declined: boolean) => {
    setError('');
    const { error: e } = await supabase.rpc('os_rfq_quote_enter', { p_id: q.id, p: declined ? { declined: true, note: f.note } : f });
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <div className="mt-2 rounded-ms border border-ms-line p-3">
      <div className="grid gap-2 sm:grid-cols-5">
        <Field label={`Rate /${unit || 'unit'} (₹)`}><Input type="number" min="0" step="any" value={f.rate} onChange={(e) => setF({ ...f, rate: e.target.value })} /></Field>
        <Field label="Days to deliver"><Input type="number" min="0" value={f.lead_days} onChange={(e) => setF({ ...f, lead_days: e.target.value })} /></Field>
        <Field label="Minimum order"><Input type="number" min="0" step="any" value={f.min_qty} onChange={(e) => setF({ ...f, min_qty: e.target.value })} /></Field>
        <Field label="Valid until"><Input type="date" value={f.valid_until} onChange={(e) => setF({ ...f, valid_until: e.target.value })} /></Field>
        <Field label="Note"><Input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="e.g. said on phone" /></Field>
      </div>
      {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
      <div className="mt-2 flex gap-2"><Button size="sm" onClick={() => save(false)} disabled={!(Number(f.rate) > 0)}>Save quote</Button>
        <Button size="sm" variant="ghost" onClick={() => save(true)}>They cannot supply</Button></div>
    </div>
  );
}

function AddVendors({ r, have, onDone }: { r: Rfq; have: string[]; onDone: () => void }) {
  const [vendors, setVendors] = useState<Vendor[]>([]);
  const [open, setOpen] = useState(false);
  const [error, setError] = useState('');
  useEffect(() => { if (open) allPages(() => supabase.from('vendor_list').select('*').eq('is_active', true).order('name').order('id')).then(({ data }) => setVendors((data as Vendor[]) || [])); }, [open]);
  const add = async (v: string) => {
    const { error: e } = await supabase.rpc('os_rfq_save', { p_id: r.id, p: { vendor_ids: [v] } });
    if (e) setError(rpcError(e)); else onDone();
  };
  if (!open) return <button onClick={() => setOpen(true)} className="mt-3 text-sm font-semibold text-ms-accent">+ Ask another vendor</button>;
  return (
    <div className="mt-3">
      <div className="flex flex-wrap gap-2">{vendors.filter((v) => !have.includes(v.id)).map((v) => <button key={v.id} onClick={() => add(v.id)} className="rounded-ms border border-ms-line px-3 py-1 text-sm hover:bg-ms-bg">{v.name}</button>)}</div>
      {error && <div className="mt-2"><Notice tone="bad">{error}</Notice></div>}
    </div>
  );
}

function Choose({ r, q, quoted, onClose, onDone }: { r: Rfq; q: RfqQuote; quoted: RfqQuote[]; onClose: () => void; onDone: () => void }) {
  const live = quoted.filter((x) => !x.expired);
  const notCheapest = !q.cheapest;
  const needReason = notCheapest || live.length < 2;
  const [reason, setReason] = useState('');
  const [raise, setRaise] = useState(true);
  const [preferred, setPreferred] = useState(true);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const go = async () => {
    setBusy(true); setError('');
    const { error: e } = await supabase.rpc('os_rfq_decide', { p_rfq: r.id, p_quote: q.id, p: { reason, raise_request: raise, preferred } });
    setBusy(false);
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <Card title={`Choose ${q.vendor_name}`} className="mb-4">
      <p className="mb-3 text-sm">{rate(q.rate)} per {r.unit}{q.lead_days != null ? `, ${q.lead_days} days` : ''}.
        {r.item_id ? ' This becomes their agreed rate for this item; a changed rate is sent to Costing to approve.' : ''}</p>
      {needReason && (
        <div className="mb-3"><Field label={live.length < 2 ? 'Only one quote: why choose without comparing?' : 'This is not the cheapest quote: why choose it?'}>
          <Input value={reason} onChange={(e) => setReason(e.target.value)} placeholder="e.g. Faster delivery for the hotel order; better quality last time" /></Field></div>
      )}
      {!needReason && <div className="mb-3"><Field label="Note (optional)"><Input value={reason} onChange={(e) => setReason(e.target.value)} /></Field></div>}
      <div className="mb-3 space-y-2">
        <label className="flex items-center gap-2 text-sm"><Toggle checked={raise} onChange={setRaise} label="Raise an item to buy" /> Raise an item to buy for {qty(Math.max(Number(r.qty), Number(q.min_qty || 0)), r.unit)}</label>
        {r.item_id && <label className="flex items-center gap-2 text-sm"><Toggle checked={preferred} onChange={setPreferred} label="Make first choice" /> Make them the first-choice vendor for this item</label>}
      </div>
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      <div className="flex gap-2"><Button onClick={go} disabled={busy || (needReason && !reason.trim())}>Choose {q.vendor_name}</Button><Button variant="ghost" onClick={onClose}>Back</Button></div>
    </Card>
  );
}

function CancelBox({ id, onDone }: { id: string; onDone: () => void }) {
  const [why, setWhy] = useState('');
  const [error, setError] = useState('');
  const go = async () => {
    const { error: e } = await supabase.rpc('os_rfq_cancel', { p_rfq: id, p_reason: why });
    if (e) setError(rpcError(e)); else onDone();
  };
  return (
    <div className="flex flex-wrap items-center gap-2">
      <Input value={why} onChange={(e) => setWhy(e.target.value)} placeholder="Why cancel this request?" className="w-64" />
      <Button variant="ghost" onClick={go} disabled={!why.trim()}>Cancel request</Button>
      {error && <Notice tone="bad">{error}</Notice>}
    </div>
  );
}
