'use client';

// Earliest delivery for a quote, worked out from today's factory load, and the date promised to the customer.
// Sales may promise later; only Operations may promise earlier than the worked-out date.
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Field, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';

type Calc = { date: string; ready: string; custom: boolean; slowest: string | null; slowest_days: number; promise: string | null };
type Row = { promise_date: string | null; promise_calc_date: string | null; promise_calc_at: string | null; promise_note: string | null; can_set: boolean; can_promise_earlier: boolean };

export default function QuotePromise({ quoteId, open }: { quoteId: string; open: boolean }) {
  const [row, setRow] = useState<Row | null>(null);
  const [calc, setCalc] = useState<Calc | null>(null);
  const [date, setDate] = useState('');
  const [note, setNote] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const { data } = await supabase.from('quote_promise_list').select('*').eq('quote_id', quoteId).maybeSingle();
    setRow(data as Row | null);
    return data as Row | null;
  }, [quoteId]);
  const work = useCallback(async () => {
    setBusy(true);
    const { data, error } = await supabase.rpc('os_quote_promise', { p_quote: quoteId });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setCalc(data as Calc); load();
  }, [quoteId, load]);
  // Worked out again only when it is missing or more than a day old (the load changes slowly).
  useEffect(() => {
    load().then((r) => {
      if (open && r?.can_set && (!r.promise_calc_at || Date.now() - new Date(r.promise_calc_at).getTime() > 86400000)) work();
    });
  }, [load, work, open]);
  if (!row) return null;

  const save = async () => {
    setBusy(true); setMsg(null);
    const { data, error } = await supabase.rpc('os_quote_set_promise', { p_quote: quoteId, p_date: date || null, p_note: note });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return; }
    setMsg({ tone: 'ok', text: `Delivery date set: ${shortDate(data as string)}. The order keeps it when it is booked.` }); setDate(''); setNote(''); load();
  };

  const earliest = calc?.date || row.promise_calc_date;
  return (
    <Card title="Delivery date">
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <dl className="space-y-1.5 text-sm">
        <div className="flex justify-between gap-2"><dt className="text-ms-muted">Earliest we can deliver</dt><dd className="font-semibold">{earliest ? shortDate(earliest) : '—'}</dd></div>
        <div className="flex justify-between gap-2"><dt className="text-ms-muted">Promised on this quote</dt><dd>{row.promise_date ? shortDate(row.promise_date) : <span className="text-ms-muted">Not set</span>}</dd></div>
      </dl>
      {calc && (
        <p className="mt-2 text-xs text-ms-muted">
          Material {calc.custom ? '+ design (custom item) ' : ''}first, then the making steps with today&apos;s work load, then transport and a safety margin.
          {calc.slowest ? ` Slowest step: ${calc.slowest} (${calc.slowest_days} day(s)).` : ''}
        </p>
      )}
      {!calc && row.promise_calc_at && <p className="mt-2 text-xs text-ms-muted">Worked out {when(row.promise_calc_at)}.</p>}
      {row.promise_note && <p className="mt-1 text-xs text-ms-muted">Note: {row.promise_note}</p>}
      {open && row.can_set && (
        <div className="mt-3 space-y-2">
          <Button size="sm" variant="ghost" disabled={busy} onClick={work}>Work it out again</Button>
          <Field label="Promise a date" hint={row.can_promise_earlier ? 'You can promise earlier than the earliest date.' : 'Same or later than the earliest date. Earlier needs Operations.'}>
            <Input type="date" value={date} min={row.can_promise_earlier ? undefined : earliest || undefined} onChange={(e) => setDate(e.target.value)} /></Field>
          <Field label="Note (optional)"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Customer shifts house in March" /></Field>
          <div className="flex gap-1">
            <Button size="sm" disabled={busy || !date} onClick={save}>Promise this date</Button>
            {earliest && <Button size="sm" variant="ghost" disabled={busy} onClick={() => { setDate(''); void supabase.rpc('os_quote_set_promise', { p_quote: quoteId, p_date: null, p_note: note }).then(({ error }) => { if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else { setMsg({ tone: 'ok', text: 'The earliest date is now promised.' }); load(); } }); }}>Use the earliest date</Button>}
          </div>
        </div>
      )}
    </Card>
  );
}
