'use client';

// Speed round 2 on the quote: one-tap send (checks, mark sent, quotation link, WhatsApp), seen by the customer,
// the customer's pick on a Selection quote, rescue of a quote about to lapse, and fit to a budget.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Input } from '@ms/ui/components';
import { Eye, Send } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ago, money, rpcError, waHref, when } from '@/lib/sales';
import WhatsAppSend from '@/components/sales/WhatsAppSend';

interface Status {
  link: { views: number; first_seen_at: string | null; last_seen_at: string | null; created_at: string } | null;
  picks: { lines: string[]; name: string; note: string | null; at: string }[];
  extended_count: number; can_extend: boolean;
}
interface LeadPhone { contact_phone: string | null; phone_visible: boolean; contact_name: string | null }

export function useOfferStatus(quoteId: string) {
  const [s, setS] = useState<Status | null>(null);
  const reload = useCallback(() => { supabase.rpc('os_quote_offer_status', { p_quote: quoteId }).then(({ data }) => setS((data as Status) || null)); }, [quoteId]);
  useEffect(() => { reload(); const t = setInterval(reload, 60000); return () => clearInterval(t); }, [reload]);
  return { status: s, reload };
}

/** Send to the customer: one tap runs the checks, marks the quote sent, makes the quotation link and opens WhatsApp. */
export function QuoteSend({ quoteId, leadId, number, state, status, onSend, onReload }: {
  quoteId: string; leadId: string | null; number: string | null; state: string; status: Status | null;
  onSend: () => Promise<boolean>; onReload: () => void;
}) {
  const [lead, setLead] = useState<LeadPhone | null>(null);
  const [link, setLink] = useState('');
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState('');
  const [copied, setCopied] = useState(false);
  const [follow, setFollow] = useState<{ at: string; set: boolean } | null>(null);
  useEffect(() => {
    if (!leadId) return;
    supabase.from('sales_lead_list').select('contact_phone, phone_visible, contact_name').eq('id', leadId).maybeSingle().then(({ data }) => setLead(data as LeadPhone));
  }, [leadId]);
  if (state !== 'draft' && state !== 'sent') return null;
  const go = async () => {
    setBusy(true); setErr('');
    if (state === 'draft' && !(await onSend())) { setBusy(false); return; }
    const { data, error } = await supabase.rpc('os_share_make', { p_kind: 'offer', p_ref: quoteId, p_lead: leadId });
    setBusy(false);
    if (error) return setErr(rpcError(error));
    setLink(`${window.location.origin}/s/${data as string}`);
    // the next follow-up is set by itself (in a couple of days), unless one is already set sooner
    const f = await supabase.rpc('os_quote_followup_after_send', { p_quote: quoteId });
    if (!f.error && f.data && (f.data as { at?: string }).at) setFollow(f.data as { at: string; set: boolean });
    onReload();
  };
  const phone = lead?.phone_visible ? lead.contact_phone : null;
  return (
    <Card title="Send to the customer" subtitle="One tap: checks the quote, marks it sent and opens WhatsApp with the quotation link. The customer sees pictures, sizes and prices on the phone.">
      {status?.link && (
        <p className={`mb-2 flex items-center gap-1.5 text-sm ${status.link.views ? 'font-semibold text-ms-ok' : 'text-ms-muted'}`}>
          <Eye className="h-4 w-4" />{status.link.views ? `Customer opened it ${status.link.views} time${status.link.views === 1 ? '' : 's'} · last ${ago(status.link.last_seen_at)}` : `Link sent ${ago(status.link.created_at)} · not opened yet`}
        </p>
      )}
      {err && <p className="mb-2 text-sm text-ms-bad">{err}</p>}
      {!link ? (
        <Button className="w-full" variant="accent" disabled={busy} onClick={go}>
          <Send className="h-4 w-4" /> {busy ? 'Getting it ready…' : state === 'draft' ? 'Send to the customer' : status?.link ? 'Send the link again' : 'Send the quotation link'}
        </Button>
      ) : (
        <div className="space-y-2">
          {phone ? <WhatsAppSend phone={phone} name={lead?.contact_name} leadId={leadId || undefined} quote={number} link={link} prefer="Quotation" startOpen onSent={onReload} />
            : <p className="text-xs text-ms-muted">No mobile number you can see on the enquiry. Copy the link and send it.</p>}
          <Button size="sm" variant="ghost" onClick={() => { navigator.clipboard?.writeText(link); setCopied(true); }}>{copied ? 'Copied' : 'Copy the link'}</Button>
          {follow && (
            <p className="text-xs text-ms-muted">{follow.set ? 'Next follow-up set for ' : 'Next follow-up stays on '}
              <b className="text-ms-ink">{new Date(follow.at).toLocaleString('en-IN', { weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })}</b>.
              {leadId && <> <Link href={`/sales/leads/${leadId}`} className="underline">Change it on the enquiry</Link></>}</p>
          )}
        </div>
      )}
    </Card>
  );
}

/** What the customer ticked on a Selection quote, with one tap to make the Primary quote from it */
export function CustomerPick({ status, lineName, onUse }: { status: Status | null; lineName: (id: string) => string | null; onUse: (ids: string[]) => void }) {
  const p = status?.picks[0];
  if (!p) return null;
  const names = p.lines.map(lineName).filter(Boolean);
  return (
    <div className="mb-4 rounded-ms border border-ms-ok bg-ms-ok-soft p-3 text-sm">
      <p className="font-semibold">{p.name} picked {names.length} item{names.length === 1 ? '' : 's'} on the link · {ago(p.at)}</p>
      <p className="text-ms-muted">{names.join(', ')}</p>
      {p.note && <p className="mt-1">“{p.note}”</p>}
      <Button size="sm" className="mt-2" onClick={() => onUse(p.lines)}>Make the Primary quote from their pick</Button>
    </div>
  );
}

/** A sent quote that lapses within 3 days, or lapsed in the last week: extend once, or remind the customer */
export function LapseRescue({ quoteId, number, validUntil, state, status, leadId, onDone }: {
  quoteId: string; number: string | null; validUntil: string | null; state: string; status: Status | null; leadId: string | null; onDone: () => void;
}) {
  const [err, setErr] = useState('');
  const [phone, setPhone] = useState<string | null>(null);
  useEffect(() => {
    if (!leadId) return;
    supabase.from('sales_lead_list').select('contact_phone, phone_visible').eq('id', leadId).maybeSingle()
      .then(({ data }) => setPhone((data as { phone_visible: boolean; contact_phone: string | null } | null)?.phone_visible ? (data as { contact_phone: string | null }).contact_phone : null));
  }, [leadId]);
  if (state !== 'sent' || !validUntil) return null;
  const days = Math.round((+new Date(validUntil) - +new Date(new Date().toDateString())) / 864e5);
  if (days > 3 || days < -30) return null;
  const extend = async () => {
    const { error } = await supabase.rpc('os_quote_extend', { p_quote: quoteId, p_days: 15 });
    if (error) setErr(rpcError(error)); else onDone();
  };
  const text = `Hello, your quotation ${number || ''} ${days < 0 ? 'has lapsed' : `is valid till ${when(validUntil)}`}. Shall I hold these prices for you? I can extend it by 15 days.`;
  return (
    <div className="mb-4 rounded-ms border border-ms-warn bg-ms-warn-soft p-3 text-sm">
      <p className="font-semibold">{days < 0 ? `This quote lapsed ${-days} day${days === -1 ? '' : 's'} ago` : days === 0 ? 'This quote lapses today' : `This quote lapses in ${days} day${days === 1 ? '' : 's'}`}
        {status?.link?.views ? ` · the customer opened it ${status.link.views} times` : ''}</p>
      <div className="mt-2 flex flex-wrap gap-2">
        {status?.can_extend !== false && <Button size="sm" onClick={extend}>Extend by 15 days</Button>}
        {phone && <a href={waHref(phone, text)} target="_blank" rel="noreferrer"><Button size="sm" variant="ghost">Remind on WhatsApp</Button></a>}
      </div>
      {status?.can_extend === false && <p className="mt-1 text-xs text-ms-muted">Extended once already. Make a revision at today&apos;s prices, or ask the Sales Head.</p>}
      {err && <p className="mt-1 text-xs text-ms-bad">{err}</p>}
    </div>
  );
}

/** Fit to a budget: the discount needed on every item to reach the customer's figure, against my limit */
interface Swap { key: string; name: string; qty: number; options: { product_id: string; name: string; mrp: number; saving: number; why: string; series: string | null }[] }
export function FitBudget({ totalMrp, total, limit, lines, onApply, onSwap }: {
  totalMrp: number; total: number; limit: number | null;
  lines: { key: string; name: string; amount: number; product_id?: string | null; qty?: number; mrp?: number }[];
  onApply: (pct: number) => void; onSwap?: (key: string, productId: string) => void;
}) {
  const [b, setB] = useState('');
  const [swaps, setSwaps] = useState<Swap[]>([]);
  const budget = Number(b.replace(/[^\d]/g, '')) || 0;
  const sig = lines.map((l) => `${l.key}:${l.product_id || ''}:${l.qty || 0}:${l.mrp || 0}`).join(',');
  // cheaper versions of the same pieces, asked only when the quote is above the budget
  useEffect(() => {
    if (!onSwap || !budget || budget >= total) { setSwaps([]); return; }
    const t = setTimeout(() => {
      const p = lines.filter((l) => l.product_id && l.mrp).map((l) => ({ key: l.key, product_id: l.product_id, qty: l.qty || 1, mrp: l.mrp }));
      if (!p.length) return setSwaps([]);
      supabase.rpc('os_cheaper_options', { p }).then(({ data }) => setSwaps((data as Swap[]) || []));
    }, 500);
    return () => clearTimeout(t);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [budget, total, sig, !!onSwap]);
  if (totalMrp <= 0) return null;
  const pct = budget ? Math.max(0, Math.ceil((1 - budget / totalMrp) * 200) / 2) : 0;
  const within = limit == null || pct <= limit;
  // items whose removal brings the quote within budget at my limit
  const atLimit = limit != null ? totalMrp * (1 - limit / 100) : total;
  const drop = budget && !within ? [...lines].sort((a, c) => a.amount - c.amount).find((l) => atLimit - l.amount * (1 - (limit || 0) / 100) <= budget) : undefined;
  return (
    <Card title="Fit to the customer's budget">
      <Input inputMode="numeric" placeholder="Customer's budget, e.g. 250000" value={b} onChange={(e) => setB(e.target.value)} />
      {budget > 0 && (
        budget >= total ? <p className="mt-2 text-sm text-ms-ok">Already within {money(budget)} ({money(budget - total)} to spare).</p> : (
          <div className="mt-2 space-y-2 text-sm">
            <p>Needs <b>{pct}%</b> off every item to reach {money(budget)}.{' '}
              {within ? <span className="text-ms-ok">Within your limit.</span> : <span className="text-ms-warn">Above your limit of {limit}%: it will need approval.</span>}</p>
            {pct <= 100 && <Button size="sm" variant={within ? 'primary' : 'ghost'} onClick={() => onApply(pct)}>Put {pct}% on every item</Button>}
            {drop && <p className="text-xs text-ms-muted">Or remove <b>{drop.name}</b> and give {limit}% to fit the budget.</p>}
            {swaps.length > 0 && (
              <div className="border-t border-ms-line pt-2">
                <p className="mb-1 text-xs font-semibold text-ms-muted">Or a lower-priced version of the same piece (before discount):</p>
                <ul className="space-y-1.5">
                  {swaps.flatMap((s) => s.options.slice(0, 2).map((o) => (
                    <li key={s.key + o.product_id} className="flex items-center gap-2 text-xs">
                      <span className="min-w-0 flex-1"><b>{s.name}</b> → {o.name}{o.series ? ` (${o.series})` : ''}
                        <span className="block text-ms-muted">{o.why} · {money(o.mrp)} each · saves {money(o.saving)}</span></span>
                      <Button size="sm" variant="ghost" onClick={() => onSwap?.(s.key, o.product_id)}>Swap</Button>
                    </li>
                  )))}
                </ul>
              </div>
            )}
          </div>
        )
      )}
    </Card>
  );
}

/** Sales day: my sent quotes with no answer and no activity for some days */
export function QuietCard() {
  const [rows, setRows] = useState<{ id: string; number: string | null; customer: string | null; amount_total: number | null; quiet_days: number; views: number | null; last_seen_at: string | null; lead_id: string }[]>([]);
  useEffect(() => { supabase.rpc('os_quotes_quiet').then(({ data }) => setRows((data as typeof rows) || [])); }, []);
  if (!rows.length) return null;
  return (
    <Card title="Quotes gone quiet" subtitle="Sent, no answer and nothing logged for some days. Opened ones first: they are still thinking about it.">
      <ul className="divide-y divide-ms-line">
        {rows.slice(0, 8).map((r) => (
          <li key={r.id} className="flex items-center gap-3 py-2 text-sm">
            <Link href={`/sales/quotes/${r.id}`} className="min-w-0 flex-1 hover:underline">
              <b>{r.customer || r.number}</b> <span className="text-ms-muted">{r.number} · {money(r.amount_total)}</span>
              <span className={`block text-xs ${r.views ? 'text-ms-ok' : 'text-ms-warn'}`}>Quiet for {r.quiet_days} days{r.views ? ` · opened ${r.views}× · last ${ago(r.last_seen_at)}` : ' · not opened'}</span>
            </Link>
            <Link href={`/sales/leads/${r.lead_id}`}><Button size="sm" variant="ghost">Call or message</Button></Link>
          </li>
        ))}
      </ul>
    </Card>
  );
}

/** Sales day: my sent quotes that lapse soon or just lapsed */
export function LapsingCard() {
  const [rows, setRows] = useState<{ id: string; number: string | null; customer: string | null; amount_total: number | null; valid_until: string; extended_count: number; views: number | null }[]>([]);
  const load = useCallback(() => { supabase.rpc('os_quotes_lapsing').then(({ data }) => setRows((data as typeof rows) || [])); }, []);
  useEffect(() => { load(); }, [load]);
  if (!rows.length) return null;
  return (
    <Card title="Quotes about to lapse" subtitle="Extend once, or call while the customer still remembers the price">
      <ul className="divide-y divide-ms-line">
        {rows.map((r) => {
          const days = Math.round((+new Date(r.valid_until) - +new Date(new Date().toDateString())) / 864e5);
          return (
            <li key={r.id} className="flex items-center gap-3 py-2 text-sm">
              <Link href={`/sales/quotes/${r.id}`} className="min-w-0 flex-1 hover:underline">
                <b>{r.customer || r.number}</b> <span className="text-ms-muted">{r.number} · {money(r.amount_total)}{r.views ? ` · opened ${r.views}×` : ''}</span>
                <span className={`block text-xs ${days < 0 ? 'text-ms-bad' : 'text-ms-warn'}`}>{days < 0 ? `Lapsed ${-days} day${days === -1 ? '' : 's'} ago` : days === 0 ? 'Lapses today' : `Lapses in ${days} day${days === 1 ? '' : 's'}`}</span>
              </Link>
              {r.extended_count < 1 && <Button size="sm" variant="ghost" onClick={async () => { await supabase.rpc('os_quote_extend', { p_quote: r.id, p_days: 15 }); load(); }}>Extend 15 days</Button>}
            </li>
          );
        })}
      </ul>
    </Card>
  );
}
