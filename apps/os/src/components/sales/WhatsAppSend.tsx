'use client';

// One-tap WhatsApp from the salesperson's own phone (WhatsApp Business or normal WhatsApp).
// Pick a ready message, change it if needed, tap Open WhatsApp: the message is ready to send and the send is logged.

import { useEffect, useState } from 'react';
import { Button } from '@ms/ui/components';
import { MessageCircle } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import useStore from '@/store';
import { waHref } from '@/lib/sales';
import { type WaTemplate, fillTemplate } from '@/lib/collab';

type Lang = 'en' | 'hi' | 'mr';
const LANGS: [Lang, string][] = [['en', 'English'], ['hi', 'हिंदी'], ['mr', 'मराठी']];

let cache: WaTemplate[] | null = null;
export function useWaTemplates() {
  const [t, setT] = useState<WaTemplate[]>(cache || []);
  useEffect(() => {
    if (cache) return;
    supabase.from('os_settings').select('value').eq('key', 'whatsapp.templates').maybeSingle().then(({ data }) => {
      cache = Array.isArray(data?.value) ? (data!.value as WaTemplate[]) : [];
      setT(cache);
    });
  }, []);
  return t;
}

export default function WhatsAppSend({ phone, name, leadId, collaboratorId, quote, link, prefer, onSent, startOpen, text: preset }: {
  phone: string | null | undefined; name: string | null | undefined; leadId?: string; collaboratorId?: string;
  quote?: string | null; link?: string | null; prefer?: string; onSent?: () => void; startOpen?: boolean; text?: string;
}) {
  const templates = useWaTemplates();
  const { userProfile } = useStore();
  const me = (userProfile?.full_name as string | undefined)?.split(' ')[0] || '';
  const [open, setOpen] = useState(!!startOpen);
  const [text, setText] = useState(preset || '');
  // the customer's language (remembered on the customer); ready messages come in English, Hindi and Marathi
  const [lang, setLang] = useState<Lang | null>(leadId ? null : 'en');
  const [cur, setCur] = useState(prefer || '');
  const first = (name || '').replace(/^(Mr\.|Mrs\.|Ms\.|Dr\.|Ar\.|ID)\s+/i, '').split(' ')[0];
  const inLang = (l: Lang) => templates.filter((t) => (t.lang || 'en') === l);
  const fill = (t: WaTemplate) => { setCur(t.name); setText(fillTemplate(t.text, { name: first, me, quote: quote || '', link: link || '' })); };
  useEffect(() => {
    if (!leadId) return;
    supabase.rpc('os_lead_language', { p_lead: leadId }).then(({ data }) => setLang(((data as Lang) || 'en')));
  }, [leadId]);
  useEffect(() => {
    if (!open || text || !templates.length || !lang) return;
    const list = inLang(lang).length ? inLang(lang) : inLang('en');
    const t = list.find((x) => x.name === prefer) || list[0];
    if (t) fill(t);
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, templates, lang]);
  const switchLang = (l: Lang) => {
    setLang(l);
    if (leadId) void supabase.rpc('os_lead_language_set', { p_lead: leadId, p_lang: l });
    const t = inLang(l).find((x) => x.name === cur) || inLang(l)[0];
    if (t) fill(t);
  };
  const shown = lang && inLang(lang).length ? inLang(lang) : inLang('en');

  if (!phone) return null;
  const log = async () => {
    if (leadId) await supabase.rpc('os_lead_whatsapp_sent', { p_lead: leadId, p_text: text });
    if (collaboratorId) await supabase.rpc('os_collaborator_touch', { p_contact: collaboratorId, p_kind: 'whatsapp', p_note: text, p_next_on: null });
    setOpen(false); setText(''); onSent?.();
  };
  if (!open) return <Button className="w-full" variant="ghost" onClick={() => setOpen(true)}><MessageCircle className="mr-1.5 h-4 w-4" />WhatsApp</Button>;
  return (
    <div className="w-full space-y-2 rounded-[12px] border border-ms-line bg-ms-surface-2 p-3">
      {templates.some((t) => t.lang && t.lang !== 'en') && (
        <div className="flex items-center gap-1 text-xs">
          <span className="text-ms-muted">Customer&apos;s language:</span>
          {LANGS.map(([code, label]) => (
            <button key={code} type="button" onClick={() => switchLang(code)}
              className={`rounded-full px-2.5 py-0.5 font-semibold ${lang === code ? 'bg-ms-ink text-ms-surface' : 'border border-ms-line text-ms-muted hover:text-ms-ink'}`}>{label}</button>
          ))}
        </div>
      )}
      <div className="flex flex-wrap gap-1.5">
        {shown.map((t) => (
          <button key={t.name} type="button" onClick={() => fill(t)}
            className="rounded-full border border-ms-line bg-ms-surface px-2.5 py-1 text-xs font-semibold text-ms-muted hover:text-ms-ink">{t.name}</button>
        ))}
      </div>
      <textarea rows={4} value={text} onChange={(e) => setText(e.target.value)}
        className="w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2 text-sm outline-none focus:border-ms-ink" />
      <div className="flex gap-2">
        <a href={waHref(phone, text)} target="_blank" rel="noreferrer" onClick={log} className="flex-1">
          <Button className="w-full" variant="accent">Open WhatsApp</Button></a>
        <Button variant="ghost" onClick={() => setOpen(false)}>Cancel</Button>
      </div>
      <p className="text-[11px] text-ms-muted">Opens your own WhatsApp with this message ready. The send is noted on the enquiry.</p>
    </div>
  );
}

/** On a quote: send the quote by WhatsApp to the enquiry's customer (attach the saved PDF in WhatsApp). */
export function QuoteWhatsApp({ leadId, number }: { leadId: string; number: string | null }) {
  const [l, setL] = useState<{ contact_phone: string | null; phone_visible: boolean; contact_name: string | null } | null>(null);
  useEffect(() => {
    supabase.from('sales_lead_list').select('contact_phone, phone_visible, contact_name').eq('id', leadId).maybeSingle()
      .then(({ data }) => setL(data as typeof l));
  }, [leadId]);
  if (!l?.phone_visible || !l.contact_phone) return null;
  return (
    <div className="rounded-ms border border-ms-line/70 bg-ms-surface p-4 shadow-ms">
      <div className="mb-2 text-[15px] font-bold">Send to the customer</div>
      <p className="mb-2 text-xs text-ms-muted">Print → Save as PDF, then send it with this message from your WhatsApp.</p>
      <WhatsAppSend phone={l.contact_phone} name={l.contact_name} leadId={leadId} quote={number} link="(PDF attached)" prefer="Quotation" />
    </div>
  );
}
