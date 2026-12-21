'use client';

// Promised date, the factory's forecast, the delay message for the customer, and priority, for one order.
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError, waHref, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { NOTICE_STATUS, NOTICE_TONE, PRIORITY, type DelayNotice, type OrderPromise } from '@/lib/plan';

type Slip = { order_id: string; number: string | null; customer: string | null; promised_date: string | null; forecast_now: string | null; forecast_after: string | null };

export default function OrderPlanPanel({ orderId }: { orderId: string }) {
  const [p, setP] = useState<OrderPromise | null>(null);
  const [notices, setNotices] = useState<DelayNotice[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [mode, setMode] = useState<'promise' | 'priority' | null>(null);
  const [date, setDate] = useState('');
  const [text, setText] = useState('');
  const [slips, setSlips] = useState<Slip[] | null>(null);
  const [busy, setBusy] = useState(false);

  const load = useCallback(async () => {
    const [a, b] = await Promise.all([
      supabase.from('order_promise_list').select('*').eq('order_id', orderId).maybeSingle(),
      supabase.from('order_delay_notice_list').select('*').eq('order_id', orderId).order('created_at', { ascending: false }),
    ]);
    setP(a.data as OrderPromise | null); setNotices((b.data as DelayNotice[]) || []);
  }, [orderId]);
  useEffect(() => { load(); }, [load]);
  if (!p) return null;

  const call = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    setMsg({ tone: 'ok', text: ok }); setMode(null); setText(''); setDate(''); setSlips(null); load();
    return true;
  };
  const preview = async () => {
    setBusy(true);
    const { data, error } = await supabase.rpc('os_order_priority_preview', { p_order: orderId });
    setBusy(false);
    if (error) setMsg({ tone: 'bad', text: rpcError(error) }); else setSlips((data as Slip[]) || []);
  };

  const late = p.promised_date && p.forecast_date && p.forecast_date > p.promised_date;
  const open = notices.find((n) => n.status === 'draft');

  return (
    <Card title="Delivery date">
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <dl className="space-y-1.5 text-sm">
        <Row k="Promised to the customer" v={p.promised_date ? shortDate(p.promised_date) : <span className="text-ms-muted">Not set</span>} />
        <Row k="Factory forecast" v={p.forecast_date ? <span className={late ? 'font-semibold text-ms-bad' : 'text-ms-ok'}>{shortDate(p.forecast_date)}{late ? ` · ${p.days_late} day(s) late` : ''}</span> : <span className="text-ms-muted">Not planned yet</span>} />
        {p.forecast_reason && <p className="text-xs text-ms-muted">{p.forecast_reason}{p.forecast_at ? ` · worked out ${when(p.forecast_at)}` : ''}</p>}
        {p.promise_note && <p className="text-xs text-ms-muted">Note: {p.promise_note}{p.promise_set_by_name ? ` (${p.promise_set_by_name})` : ''}</p>}
        <Row k="Priority" v={p.priority === 'normal' ? 'Normal' : <Badge tone={p.priority === 'high' ? 'accent' : 'warn'}>{PRIORITY[p.priority]}</Badge>} />
        {p.priority !== 'normal' && p.priority_reason && <p className="text-xs text-ms-muted">{p.priority_reason} · {p.priority_requested_by_name}</p>}
        {p.priority_decided_at && <p className="text-xs text-ms-muted">Decided by {p.priority_decided_by_name}{p.priority_note ? `: ${p.priority_note}` : ''}</p>}
      </dl>

      {open && (
        <div className="mt-3 rounded border border-ms-warn p-3">
          <div className="mb-1 text-sm font-semibold">Tell the customer</div>
          <p className="whitespace-pre-wrap text-sm">{open.message}</p>
          {open.can_handle && (
            <div className="mt-2 flex flex-wrap gap-1">
              {open.phone_visible && waHref(open.contact_phone_raw, open.message || '') && (
                <a href={waHref(open.contact_phone_raw, open.message || '')} target="_blank" rel="noreferrer"
                  onClick={() => call('os_delay_handle', { p_id: open.id, p_action: 'sent', p_note: 'WhatsApp' }, 'Marked as sent.')}>
                  <Button size="sm">Send on WhatsApp</Button></a>
              )}
              <Button size="sm" variant="ghost" onClick={() => navigator.clipboard?.writeText(open.message || '')}>Copy</Button>
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => call('os_delay_handle', { p_id: open.id, p_action: 'sent', p_note: null }, 'Marked as sent.')}>I sent it</Button>
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => call('os_delay_handle', { p_id: open.id, p_action: 'called', p_note: null }, 'Marked: customer called.')}>I called instead</Button>
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => { const r = window.prompt('Why is no message needed?'); if (r) call('os_delay_handle', { p_id: open.id, p_action: 'dismissed', p_note: r }, 'Done.'); }}>Not needed</Button>
            </div>
          )}
          {open.escalated_at && <p className="mt-2 text-xs text-ms-bad">Not sent within a day: the Sales Head has been told.</p>}
        </div>
      )}

      <div className="mt-3 flex flex-wrap gap-1">
        {(p.can_request || p.can_decide) && <Button size="sm" variant="ghost" onClick={() => { setMode(mode === 'promise' ? null : 'promise'); setDate(p.promised_date || p.forecast_date || ''); }}>Change promised date</Button>}
        {p.can_request && p.priority === 'normal' && <Button size="sm" variant="ghost" onClick={() => setMode(mode === 'priority' ? null : 'priority')}>Ask for priority</Button>}
        {p.can_decide && p.priority === 'requested' && <Button size="sm" variant="ghost" onClick={preview}>Decide priority</Button>}
      </div>

      {mode === 'promise' && (
        <div className="mt-3 space-y-2">
          <Field label="New promised date" hint={p.can_decide ? undefined : 'Not earlier than the forecast. Earlier needs Operations.'}><Input type="date" value={date} onChange={(e) => setDate(e.target.value)} /></Field>
          <Field label="Note (optional)"><Input value={text} onChange={(e) => setText(e.target.value)} placeholder="e.g. Agreed with the customer on the phone" /></Field>
          <Button size="sm" disabled={!date || busy} onClick={() => call('os_order_set_promise', { p_order: orderId, p_date: date, p_note: text }, 'Promised date changed.')}>Save</Button>
        </div>
      )}
      {mode === 'priority' && (
        <div className="mt-3 space-y-2">
          <Field label="Why should it go first?"><Input value={text} onChange={(e) => setText(e.target.value)} placeholder="e.g. Hotel opening on 5 Jan" /></Field>
          <Button size="sm" disabled={!text.trim() || busy} onClick={() => call('os_order_priority_request', { p_order: orderId, p_reason: text }, 'Sent to Operations.')}>Send to Operations</Button>
        </div>
      )}
      {slips && (
        <div className="mt-3 rounded border border-ms-line p-3 text-sm">
          <div className="mb-1 font-semibold">If this order goes first</div>
          <ul className="space-y-1">
            {slips.map((s) => (
              <li key={s.order_id} className={s.order_id === orderId ? 'font-medium' : ''}>
                {s.number}{s.customer ? ` · ${s.customer}` : ''}: {shortDate(s.forecast_now)} → <span className={s.forecast_after && s.forecast_now && s.forecast_after > s.forecast_now ? 'text-ms-bad' : 'text-ms-ok'}>{shortDate(s.forecast_after)}</span>
                {s.promised_date && s.forecast_after && s.forecast_after > s.promised_date && s.order_id !== orderId ? <span className="text-ms-bad"> (after its promise {shortDate(s.promised_date)})</span> : ''}
              </li>
            ))}
            {slips.length <= 1 && <li className="text-ms-muted">No other order gets later.</li>}
          </ul>
          <div className="mt-2"><Field label="Note"><Input value={text} onChange={(e) => setText(e.target.value)} /></Field></div>
          <div className="mt-2 flex gap-1">
            <Button size="sm" disabled={busy} onClick={() => call('os_order_priority_decide', { p_order: orderId, p_approve: true, p_note: text }, 'Priority given. The plan is updated and late orders get a message drafted.')}>Give priority</Button>
            <Button size="sm" variant="ghost" disabled={busy || !text.trim()} onClick={() => call('os_order_priority_decide', { p_order: orderId, p_approve: false, p_note: text }, 'Declined.')}>Decline (note needed)</Button>
          </div>
        </div>
      )}

      {notices.filter((n) => n.status !== 'draft').length > 0 && (
        <ul className="mt-3 space-y-1 border-t border-ms-line pt-2 text-xs text-ms-muted">
          {notices.filter((n) => n.status !== 'draft').map((n) => (
            <li key={n.id}><Badge tone={NOTICE_TONE[n.status]}>{NOTICE_STATUS[n.status]}</Badge> new date {shortDate(n.forecast_date)} · {n.handled_by_name || ''} {n.handled_at ? when(n.handled_at) : ''}{n.handled_note ? ` · ${n.handled_note}` : ''}</li>
          ))}
        </ul>
      )}
    </Card>
  );
}

function Row({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-2"><dt className="text-ms-muted">{k}</dt><dd>{v}</dd></div>;
}
