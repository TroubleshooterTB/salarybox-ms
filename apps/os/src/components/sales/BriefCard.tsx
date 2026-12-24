'use client';

// On the quote page: the request this quote was made from, so the salesperson keeps it in view while working.
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { Card } from '@ms/ui/components';
import { Headphones } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { type Brief, briefPoints } from '@/lib/quoteBrief';
import { type Issue } from '@/lib/quoteGuard';

export function useBrief(quoteId: string) {
  const [b, setB] = useState<Brief | null>(null);
  useEffect(() => { supabase.rpc('os_quote_brief_for_quote', { p_quote: quoteId }).then(({ data }) => setB((data as Brief | null) || null)); }, [quoteId]);
  return b;
}

interface QLine { line_kind: string; product?: { id: string; name: string } | null; qty: string; discount_pct: string; description: string }

/** Gentle checks: does the quote still match what was asked? */
export function briefIssues(b: Brief | null, lines: QLine[], schedule: string | null | undefined): Issue[] {
  if (!b) return [];
  const out: Issue[] = [];
  const who = b.asked_by_name || 'your manager';
  const prod = lines.filter((l) => l.line_kind === 'product');
  const n = (s: string | number | null | undefined) => Number(String(s ?? '').replace(/[^\d.]/g, '')) || 0;
  b.items.forEach((it, i) => {
    const name = it.product_name || it.name || `item ${i + 1}`;
    const on = it.product_id ? prod.filter((l) => l.product?.id === it.product_id) : prod.filter((l) => !l.product && l.description.toLowerCase().includes((it.name || '').toLowerCase().slice(0, 12)));
    if (!on.length) out.push({ level: 'check', code: 'brief_missing', item: null, text: `${who} asked for ${n(it.qty) || 1} × ${name}. It is not on the quote.` });
    else {
      const q = on.reduce((a, l) => a + n(l.qty), 0);
      if (n(it.qty) && q !== n(it.qty)) out.push({ level: 'check', code: 'brief_qty', item: null, text: `${who} asked for ${n(it.qty)} × ${name}; the quote has ${q}.` });
    }
  });
  if (b.max_discount_pct != null) {
    const top = Math.max(0, ...prod.map((l) => n(l.discount_pct)));
    if (top > Number(b.max_discount_pct)) out.push({ level: 'check', code: 'brief_discount', item: null, text: `A line has ${top}% off. ${who} allowed at most ${b.max_discount_pct}%.` });
  }
  if (b.payment_schedule && schedule && schedule !== b.payment_schedule) out.push({ level: 'check', code: 'brief_terms', item: null, text: `The payment terms are not the ones ${who} asked for (${b.schedule_text}).` });
  return out;
}

export default function BriefCard({ b }: { b: Brief }) {
  const [url, setUrl] = useState('');
  const play = async () => {
    const { data: s } = await supabase.auth.getSession();
    const r = await fetch(`/api/os/quote-brief/voice?id=${b.id}`, { headers: { authorization: `Bearer ${s.session?.access_token || ''}` } });
    const j = await r.json().catch(() => ({}));
    if (r.ok && j.url) setUrl(j.url);
  };
  return (
    <Card title={`Asked by ${b.asked_by_name || 'your manager'}`} subtitle="Keep this in view while you make the quote"
      actions={<Link href={`/sales/quote-requests/${b.id}`} className="text-sm text-ms-accent hover:underline">Open</Link>}>
      {b.has_voice && (url ? <audio controls autoPlay src={url} className="mb-2 w-full" />
        : <button onClick={play} className="mb-2 inline-flex items-center gap-1.5 text-sm font-semibold text-ms-accent hover:underline"><Headphones className="h-4 w-4" /> Play the voice note again</button>)}
      <ul className="list-disc space-y-1 pl-4 text-sm">
        {briefPoints(b).filter((p) => !p.voice).map((p) => <li key={p.key} className={p.strong ? 'font-semibold' : ''}>{p.text}</li>)}
      </ul>
    </Card>
  );
}
