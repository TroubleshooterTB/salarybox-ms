'use client';

// A costing request, Sales side: status, questions from Costing, photos, and the price once it's ready.
// "Use in quotation" adds it as a custom line (price, size, note) linked to its cost sheet. Sales never sees cost.

import Link from 'next/link';
import { useParams, useRouter, useSearchParams } from 'next/navigation';
import { Suspense, useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import Attachments from '@/components/os/Attachments';
import { EVENT_LABEL, MATERIAL_FIELDS, REQ_STATUS, REQ_TONE, type EventRow, type RequestRow, isOpenReq, rupees, slaLabel } from '@/lib/costing';
import { rpcError, when } from '@/lib/sales';
import { CostingLinkCard } from '@/components/sales/ContactExtras';

export default function SalesCostingRequestPage() {
  return <Suspense fallback={<p className="text-sm text-ms-muted">Loading…</p>}><SalesCostingRequest /></Suspense>;
}

function SalesCostingRequest() {
  const { id } = useParams<{ id: string }>();
  const params = useSearchParams();
  const router = useRouter();
  const [req, setReq] = useState<RequestRow | null>(null);
  const [events, setEvents] = useState<EventRow[]>([]);
  const [quotes, setQuotes] = useState<{ id: string; number: string | null; contact_name: string | null; quote_type: string | null }[]>([]);
  const [quoteId, setQuoteId] = useState('');
  const [missing, setMissing] = useState(false);
  const [text, setText] = useState({ answer: '', cancel: '' });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState(params.get('sent') ? 'Sent to Costing. You will be told when the price is ready.' : '');

  const load = useCallback(async () => {
    const [r, ev] = await Promise.all([
      supabase.from('costing_request_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('costing_request_event_list').select('*').eq('request_id', id).order('created_at'),
    ]);
    if (!r.data) { setMissing(true); return; }
    const row = r.data as RequestRow;
    setReq(row);
    setEvents((ev.data as EventRow[]) || []);
    let qy = supabase.from('sales_quote_list').select('id, number, contact_name, quote_type').eq('state', 'draft').not('number', 'is', null)
      .order('updated_at', { ascending: false }).limit(20);
    qy = row.lead_id ? qy.eq('lead_id', row.lead_id) : qy.eq('salesperson_id', row.requested_by);
    const { data: qs } = await qy;
    const list = (qs as typeof quotes) || [];
    setQuotes(list);
    setQuoteId((cur) => cur || (row.quote_id && list.some((x) => x.id === row.quote_id) ? row.quote_id : list[0]?.id || ''));
  }, [id]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { load(); }, [load]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { data, error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return null; }
    setInfo(ok);
    await load();
    return data ?? true;
  };

  if (missing) return <Notice>This request doesn&apos;t exist or you can&apos;t see it.</Notice>;
  if (!req) return <p className="text-sm text-ms-muted">Loading…</p>;
  const openReq = isOpenReq(req.status);
  const sla = slaLabel(req.due_at, req.paused_at, !openReq);
  const ready = req.status === 'costed' || req.status === 'approved';
  const lastQuestion = [...events].reverse().find((e) => e.kind === 'need_info');

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/sales/costing" className="hover:underline">Costing requests</Link>
        {req.lead_id && <> / <Link href={`/sales/leads/${req.lead_id}`} className="hover:underline">{req.contact_name || req.lead_title}</Link></>}</div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{req.number}<Badge tone={REQ_TONE[req.status]}>{REQ_STATUS[req.status]}</Badge>
          {req.urgent && <Badge tone="bad">Urgent</Badge>}</span>}
        subtitle={[req.title, `× ${Number(req.qty)}`, req.assigned_name && `Costing: ${req.assigned_name}`].filter(Boolean).join(' · ')}
      />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}

      <div className="grid gap-5 lg:grid-cols-[1fr_360px]">
        <div className="space-y-4">
          {ready && (
            <Card title="Price">
              <div className="text-2xl font-extrabold">{rupees(req.unit_mrp)} <span className="text-sm font-normal text-ms-muted">MRP per piece, incl. GST</span></div>
              <div className="text-sm text-ms-muted">{Number(req.qty)} × = {rupees(Number(req.unit_mrp) * Number(req.qty))}{req.price_note ? ` · ${req.price_note}` : ''}</div>
              {req.used_quote_id ? (
                <p className="mt-3 text-sm text-ms-ok">Added to <Link href={`/sales/quotes/${req.used_quote_id}`} className="font-semibold underline">{req.used_quote_number}</Link> on {when(req.used_at)}.</p>
              ) : req.can_use && (
                quotes.length === 0 ? (
                  <p className="mt-3 text-sm text-ms-muted">No draft quotation to add it to. Make one from the lead first.</p>
                ) : (
                  <div className="mt-3 flex flex-wrap items-center gap-2">
                    <Select value={quoteId} onChange={(e) => setQuoteId(e.target.value)} className="w-64">
                      {quotes.map((q) => <option key={q.id} value={q.id}>{q.number} · {q.contact_name}</option>)}
                    </Select>
                    <Button variant="accent" disabled={busy || !quoteId} onClick={async () => {
                      if (await run('os_costing_request_use', { p_request: id, p_quote: quoteId }, 'Added to the quotation.')) router.push(`/sales/quotes/${quoteId}`);
                    }}>Use in quotation</Button>
                  </div>
                )
              )}
            </Card>
          )}
          {req.status === 'waiting_approval' && <Notice>Costing has priced it; the GM or MD is checking the price. You will be told when it&apos;s ready.</Notice>}
          {openReq && (
            <Notice tone={sla.tone === 'bad' ? 'warn' : 'neutral'}>
              {req.status === 'need_info' ? 'Costing needs more details from you (below). The clock is paused until you answer.'
                : `Being costed. Target: ${when(req.due_at)} (${sla.text}).`}
            </Notice>
          )}
          {req.status === 'cancelled' && <Notice tone="bad">Cancelled{req.cancel_reason ? `: ${req.cancel_reason}` : ''}.</Notice>}

          <Card title="Conversation with Costing">
            <ul className="space-y-2 text-sm">
              {events.map((e) => (
                <li key={e.id} className={`rounded-ms px-3 py-2 ${e.kind === 'need_info' ? 'border border-ms-warn' : 'bg-ms-surface-2'}`}>
                  <div className="text-xs text-ms-muted">{EVENT_LABEL[e.kind] || e.kind} · {e.created_by_name || 'System'} · {when(e.created_at)}</div>
                  {e.body && <div className="whitespace-pre-wrap">{e.body}</div>}
                </li>
              ))}
            </ul>
            {req.status !== 'cancelled' && req.is_sales_side && (
              <div className="mt-3 flex gap-2 border-t border-ms-line pt-3">
                <Input placeholder={req.status === 'need_info' && lastQuestion ? 'Your answer' : 'Message to Costing'} value={text.answer} onChange={(e) => setText({ ...text, answer: e.target.value })} />
                <Button disabled={busy || !text.answer.trim()} onClick={async () => {
                  if (await run('os_costing_request_comment', { p_request: id, p_body: text.answer, p_internal: false }, req.status === 'need_info' ? 'Answer sent. The clock runs again.' : 'Sent.')) setText((t) => ({ ...t, answer: '' }));
                }}>Send</Button>
              </div>
            )}
          </Card>
        </div>

        <div className="space-y-4">
          <CostingLinkCard requestId={req.id} canEdit={req.is_sales_side} sales={true} />
          <Card title="What you asked for">
            <dl className="space-y-1.5 text-sm">
              {req.base_product_name && <Row k="Based on" v={req.base_product_name} />}
              {req.similar_to && <Row k="Similar to" v={req.similar_to} />}
              {req.dims_text && <Row k="Size" v={req.dims_text} />}
              {MATERIAL_FIELDS.filter(([k]) => req.materials?.[k]).map(([k, l]) => <Row key={k} k={l} v={req.materials[k]} />)}
              {req.required_by && <Row k="Needed by" v={when(req.required_by, false)} />}
              {req.quote_number && <Row k="Quote" v={req.quote_number} />}
            </dl>
            {req.notes && <p className="mt-2 whitespace-pre-wrap rounded-ms bg-ms-surface-2 px-3 py-2 text-sm">{req.notes}</p>}
          </Card>
          <Attachments entityType="costing_request" entityId={req.id} canAdd={openReq} canRemove={false} title="Photos and sketches" />
          {req.can_cancel && req.status !== 'cancelled' && !req.used_at && (
            <Card title="Cancel">
              <Input placeholder="Why (customer dropped it…)" value={text.cancel} onChange={(e) => setText({ ...text, cancel: e.target.value })} />
              <Button className="mt-2" size="sm" variant="ghost" disabled={busy || !text.cancel.trim()}
                onClick={() => run('os_costing_request_cancel', { p_request: id, p_reason: text.cancel }, 'Cancelled.')}>Cancel request</Button>
            </Card>
          )}
        </div>
      </div>
    </>
  );
}

function Row({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="text-ms-muted">{k}</dt><dd className="text-right">{v}</dd></div>;
}
