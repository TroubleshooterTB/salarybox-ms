'use client';

// On a draft quote: add a ready-made set of products in one step, or mark the quote as made for a partner
// (their own discount then needs no approval). Saved straight away; the page reloads the lines.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Notice, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { money, rpcError } from '@/lib/sales';

interface Tools {
  partner_id: string | null; partner_name: string | null; bundle_note: string | null;
  partners: { id: string; name: string; city: string | null; discount_pct: number }[];
  sets: { id: string; name: string; bundle_price: number | null; items: number }[];
}

export default function QuoteOffersPanel({ quoteId, draft, dirty, onChanged }: { quoteId: string; draft: boolean; dirty: boolean; onChanged: () => void }) {
  const [t, setT] = useState<Tools | null>(null);
  const [set, setSet] = useState('');
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const { data } = await supabase.rpc('os_quote_tools', { p_quote: quoteId });
    setT((data as Tools) || null);
  }, [quoteId]);
  useEffect(() => { load(); }, [load]);
  if (!t || (!draft && !t.partner_id && !t.bundle_note)) return null;
  if (!draft) {
    return (
      <Card title="Offers on this quote">
        {t.partner_name && <p className="text-sm">Made for partner <b>{t.partner_name}</b></p>}
        {t.bundle_note && <p className="text-sm">Sets: {t.bundle_note}</p>}
      </Card>
    );
  }
  const run = async (p: PromiseLike<{ error: { message?: string } | null }>) => {
    setErr('');
    const { error } = await p;
    if (error) { setErr(rpcError(error)); return; }
    await load(); onChanged();
  };
  return (
    <Card title="Sets and partner quotes">
      {dirty && <p className="mb-2 text-xs font-semibold text-ms-warn">Save your changes first.</p>}
      {t.sets.length > 0 && (
        <div className="mb-3 flex gap-2">
          <Select value={set} onChange={(e) => setSet(e.target.value)}>
            <option value="">Add a set…</option>
            {t.sets.map((s) => <option key={s.id} value={s.id}>{s.name} ({s.items} items{s.bundle_price ? `, ${money(s.bundle_price)}` : ''})</option>)}
          </Select>
          <Button size="sm" disabled={!set || dirty} onClick={() => run(supabase.rpc('os_quote_add_lines', { p_quote: quoteId, p: { bundle_id: set } }))}>Add</Button>
        </div>
      )}
      <p className="mb-1 text-xs text-ms-muted">Quote made for a partner (their first stock order, or one of their customers): their discount needs no approval.</p>
      <Select value={t.partner_id || ''} disabled={dirty} onChange={(e) => run(supabase.rpc('os_quote_set_partner', { p_quote: quoteId, p_partner: e.target.value || null }))}>
        <option value="">Not for a partner</option>
        {t.partners.map((p) => <option key={p.id} value={p.id}>{p.name}{p.city ? `, ${p.city}` : ''} · {Number(p.discount_pct)}%</option>)}
      </Select>
      {err && <div className="mt-2"><Notice tone="bad">{err}</Notice></div>}
    </Card>
  );
}
