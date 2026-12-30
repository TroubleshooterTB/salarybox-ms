'use client';

// Payment chaser: every order that still owes an advance or a balance, with a ready WhatsApp reminder in the customer's
// language (amount, order number, UPI ID). One tap opens the salesperson's own WhatsApp; each reminder or call is noted
// on the order, and the order drops back down the list until the next reminder is due.
import Link from 'next/link';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, EmptyState, Notice } from '@ms/ui/components';
import { CheckCircle2, IndianRupee, MessageCircle, Phone } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { money, rpcError, telHref, waHref, when } from '@/lib/sales';
import { loadCompany } from '@/lib/dispatch';

export interface ChaseRow {
  order_id: string; number: string; status: string; kind: 'advance' | 'balance'; amount: number; since: string | null;
  customer: string | null; phone: string | null; phone_visible: boolean; lead_id: string | null; brand_name: string | null;
  salesperson_id: string | null; salesperson_name: string | null; invoice_number: string | null; pending: number;
  last_reminded_at: string | null; reminders: number; due_now: boolean;
}
type Lang = 'en' | 'hi' | 'mr';
const LANGS: [Lang, string][] = [['en', 'English'], ['hi', 'हिंदी'], ['mr', 'मराठी']];

const rupees = (n: number) => '₹' + Math.round(n).toLocaleString('en-IN');
const BUSINESS = /\b(pvt|private|ltd|limited|llp|hotel|resort|studio|developers?|builders?|associates|enterprises?|company|co\.|group|club|cafe|restaurant|villas?|homes?|realty|infra|architects?|interiors?|trust|school|hospital)\b|&|,/i;
/** A person: their first name. A business (hotel, firm, builder…): its name before any comma, with "team". */
const greetName = (s: string | null, lang: Lang = 'en') => {
  const n = (s || '').trim();
  if (!n) return 'Sir/Madam';
  if (BUSINESS.test(n)) return `${n.split(',')[0].trim()} ${lang === 'en' ? 'team' : 'टीम'}`;
  return n.replace(/^(Mr\.?|Mrs\.?|Ms\.?|Dr\.?|Ar\.?)\s+/i, '').split(' ')[0];
};
const days = (iso: string | null) => (iso ? Math.max(0, Math.floor((Date.now() - new Date(iso).getTime()) / 864e5)) : 0);

/** The reminder text. Only facts from the order: no prices of other items, no costs. */
export function reminderText(r: ChaseRow, lang: Lang, me: string, upi: string | null | undefined) {
  const v = { name: greetName(r.customer, lang), me: me || 'the team', brand: r.brand_name || 'Minimal Stroke', no: r.number, amt: rupees(r.amount) };
  const made = r.status === 'ready';
  const pay = upi ? { en: `You can pay by UPI to ${upi}. `, hi: `UPI से ${upi} पर भुगतान कर सकते हैं। `, mr: `UPI ने ${upi} वर पैसे भरू शकता. ` }[lang] : '';
  if (lang === 'hi') {
    if (r.kind === 'advance') return `नमस्ते ${v.name}, ${v.brand} की ओर से ${v.me}। आपके ऑर्डर ${v.no} का ${v.amt} का एडवांस अभी बाकी है। एडवांस मिलते ही काम शुरू हो जाएगा। ${pay}धन्यवाद!`;
    return made
      ? `नमस्ते ${v.name}, ${v.brand} की ओर से ${v.me}। आपका ऑर्डर ${v.no} तैयार है। ${v.amt} की बाकी राशि मिलते ही हम इसे भेज देंगे। ${pay}धन्यवाद!`
      : `नमस्ते ${v.name}, ${v.brand} की ओर से ${v.me}। आपके ऑर्डर ${v.no} के ${v.amt} अभी बाकी हैं। कृपया जल्द भुगतान करें। ${pay}धन्यवाद!`;
  }
  if (lang === 'mr') {
    if (r.kind === 'advance') return `नमस्कार ${v.name}, ${v.brand} कडून ${v.me}. तुमच्या ऑर्डर ${v.no} चा ${v.amt} ॲडव्हान्स अजून बाकी आहे. ॲडव्हान्स मिळताच काम सुरू होईल. ${pay}धन्यवाद!`;
    return made
      ? `नमस्कार ${v.name}, ${v.brand} कडून ${v.me}. तुमची ऑर्डर ${v.no} तयार आहे. ${v.amt} बाकी रक्कम मिळताच आम्ही ती पाठवू. ${pay}धन्यवाद!`
      : `नमस्कार ${v.name}, ${v.brand} कडून ${v.me}. तुमच्या ऑर्डर ${v.no} चे ${v.amt} अजून बाकी आहेत. कृपया लवकर पैसे भरा. ${pay}धन्यवाद!`;
  }
  if (r.kind === 'advance') return `Hello ${v.name}, this is ${v.me} from ${v.brand}. A gentle reminder: the advance of ${v.amt} for your order ${v.no} is still to come. We start making it as soon as it is received. ${pay}Thank you!`;
  return made
    ? `Hello ${v.name}, this is ${v.me} from ${v.brand}. Good news: your order ${v.no} is ready. The balance of ${v.amt} is still to come, and we will send it out as soon as it is received. ${pay}Thank you!`
    : `Hello ${v.name}, this is ${v.me} from ${v.brand}. Thank you for your order ${v.no}. A gentle reminder that ${v.amt} is still to be paid. ${pay}Thank you!`;
}

export function useChaseList(all: boolean) {
  const [rows, setRows] = useState<ChaseRow[] | null>(null);
  const [error, setError] = useState('');
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc('os_payment_chase_list', { p_all: all });
    if (e) { setError(rpcError(e)); setRows([]); return; }
    setError(''); setRows((data as ChaseRow[]) || []);
  }, [all]);
  useEffect(() => { load(); }, [load]);
  return { rows, error, load };
}

function useUpi() {
  const [upi, setUpi] = useState<string | null>(null);
  useEffect(() => { loadCompany().then((c) => setUpi(c?.upi || null)); }, []);
  return upi;
}

export function ChaseItem({ r, showOwner, onDone }: { r: ChaseRow; showOwner?: boolean; onDone: () => void }) {
  const { userProfile } = useStore();
  const me = ((userProfile?.full_name as string | undefined) || '').split(' ')[0];
  const upi = useUpi();
  const [open, setOpen] = useState(false);
  const [lang, setLang] = useState<Lang>('en');
  const [text, setText] = useState('');
  const [err, setErr] = useState('');
  const openPanel = async () => {
    let l: Lang = 'en';
    if (r.lead_id) {
      const { data } = await supabase.rpc('os_lead_language', { p_lead: r.lead_id });
      if (data === 'hi' || data === 'mr') l = data;
    }
    setLang(l); setText(reminderText(r, l, me, upi)); setOpen(true);
  };
  const pick = (l: Lang) => {
    setLang(l); setText(reminderText(r, l, me, upi));
    if (r.lead_id) void supabase.rpc('os_lead_language_set', { p_lead: r.lead_id, p_lang: l });
  };
  const log = async (channel: 'whatsapp' | 'call') => {
    const { error } = await supabase.rpc('os_payment_reminder_log', { p_order: r.order_id, p_kind: r.kind, p_amount: r.amount, p_channel: channel });
    if (error) { setErr(rpcError(error)); return; }
    setOpen(false); onDone();
  };
  const waiting = r.kind === 'advance' ? `Booked ${days(r.since)} days ago` : r.status === 'ready' ? `Ready for ${days(r.since)} days` : r.status === 'dispatched' ? 'Left unpaid' : 'Delivered unpaid';
  return (
    <div className="border-t border-ms-line py-3 first:border-t-0">
      <div className="flex flex-wrap items-start justify-between gap-2">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-2">
            <Link href={`/orders/${r.order_id}`} className="font-semibold hover:underline">{r.number}</Link>
            <Badge tone={r.kind === 'advance' ? 'accent' : 'warn'}>{r.kind === 'advance' ? 'Advance' : 'Balance'}</Badge>
            {!r.due_now && <Badge tone="neutral">Reminded</Badge>}
          </div>
          <div className="text-sm">{r.customer || '—'}{showOwner && r.salesperson_name ? <span className="text-ms-muted"> · {r.salesperson_name}</span> : null}</div>
          <div className="text-xs text-ms-muted">
            {waiting}
            {r.last_reminded_at ? ` · last reminder ${when(r.last_reminded_at, false)}${r.reminders > 1 ? ` (${r.reminders} so far)` : ''}` : ' · not reminded yet'}
            {r.pending > 0 && ` · ${money(r.pending)} paid, waiting for Accounts to check`}
          </div>
        </div>
        <div className="text-right">
          <div className="text-lg font-extrabold">{rupees(r.amount)}</div>
        </div>
      </div>
      {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
      {!open ? (
        <div className="mt-2 flex flex-wrap gap-2">
          {r.phone_visible && r.phone ? (
            <>
              <Button variant={r.due_now ? 'accent' : 'ghost'} onClick={openPanel}><MessageCircle className="mr-1.5 h-4 w-4" />WhatsApp reminder</Button>
              <a href={telHref(r.phone)} onClick={() => log('call')}><Button variant="ghost"><Phone className="mr-1.5 h-4 w-4" />Call</Button></a>
            </>
          ) : <span className="text-xs text-ms-muted">The customer&apos;s number is shown only to their salesperson, their managers and Accounts.</span>}
        </div>
      ) : (
        <div className="mt-2 space-y-2 rounded-[12px] border border-ms-line bg-ms-surface-2 p-3">
          <div className="flex flex-wrap items-center gap-1 text-xs">
            <span className="text-ms-muted">Customer&apos;s language:</span>
            {LANGS.map(([code, label]) => (
              <button key={code} type="button" onClick={() => pick(code)}
                className={`rounded-full px-2.5 py-0.5 font-semibold ${lang === code ? 'bg-ms-ink text-ms-surface' : 'border border-ms-line text-ms-muted hover:text-ms-ink'}`}>{label}</button>
            ))}
          </div>
          <textarea rows={4} value={text} onChange={(e) => setText(e.target.value)}
            className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
          <div className="flex flex-wrap gap-2">
            <a href={waHref(r.phone, text)} target="_blank" rel="noreferrer" onClick={() => log('whatsapp')} className="flex-1">
              <Button className="w-full" variant="accent">Open WhatsApp</Button></a>
            <Button variant="ghost" onClick={() => setOpen(false)}>Cancel</Button>
          </div>
          {!upi && <p className="text-[11px] text-ms-muted">Add the company UPI ID in Studio → Company details and it is put in the message by itself.</p>}
        </div>
      )}
    </div>
  );
}

/** My day card: reminders due today, with a link to the full list. */
export function PaymentChaseCard() {
  const { rows, error, load } = useChaseList(false);
  if (rows === null) return null;
  const due = rows.filter((r) => r.due_now);
  if (!error && rows.length === 0) return null;
  return (
    <Card title="Payments to chase" icon={<IndianRupee />}
      subtitle={`${due.length} reminder${due.length === 1 ? '' : 's'} due today · ${rupees(rows.reduce((a, r) => a + r.amount, 0))} to collect`}
      actions={<Link href="/sales/collect" className="text-xs font-bold text-ms-accent hover:underline">Full list</Link>}>
      {error && <Notice tone="bad">{error}</Notice>}
      {due.length === 0 ? <EmptyState icon={<CheckCircle2 />} title="Every reminder is sent">The next ones come up in a few days.</EmptyState>
        : due.slice(0, 4).map((r) => <ChaseItem key={r.order_id + r.kind} r={r} onDone={load} />)}
      {due.length > 4 && <Link href="/sales/collect" className="mt-2 block text-sm font-semibold text-ms-accent hover:underline">{due.length - 4} more reminders</Link>}
    </Card>
  );
}
