'use client';

// One costing request: what Sales asked for and their photos, beside the cost sheet. Start from a similar sheet
// or blank, tag the Production Engineer for weights, ask Sales for details, price it, or approve (GM / MD).

import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice, PageHeader, Select, Steps, Toggle } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { useWorkspaceAccess } from '@/components/os/WorkspaceShell';
import Attachments from '@/components/os/Attachments';
import SheetEditor, { useSheet } from '@/components/costing/SheetEditor';
import { EVENT_LABEL, MATERIAL_FIELDS, REQ_STATUS, REQ_TONE, type EventRow, type QueueRow, type RequestRow, type SheetListRow,
  isOpenReq, pct, rupees, slaLabel } from '@/lib/costing';
import { rpcError, when } from '@/lib/sales';
import { CostingLinkCard } from '@/components/sales/ContactExtras';
import AdminDelete from '@/components/os/AdminDelete';

interface Person { id: string; full_name: string; role_code: string; role_name: string; open_requests: number }

export default function CostingRequestPage() {
  const { id } = useParams<{ id: string }>();
  const access = useWorkspaceAccess();
  const [req, setReq] = useState<RequestRow | null>(null);
  const [queue, setQueue] = useState<QueueRow | null>(null);
  const [events, setEvents] = useState<EventRow[]>([]);
  const [people, setPeople] = useState<Person[]>([]);
  const [missing, setMissing] = useState(false);
  const [error, setError] = useState('');
  const [info, setInfo] = useState('');
  const [busy, setBusy] = useState(false);
  const [text, setText] = useState({ ask: '', comment: '', internal: true, mrp: '', note: '', decide: '', cancel: '', tagNote: '' });
  const [search, setSearch] = useState('');
  const [found, setFound] = useState<SheetListRow[]>([]);

  const load = useCallback(async () => {
    const [r, qu, ev, pp] = await Promise.all([
      supabase.from('costing_request_list').select('*').eq('id', id).maybeSingle(),
      supabase.from('costing_queue').select('*').eq('id', id).maybeSingle(),
      supabase.from('costing_request_event_list').select('*').eq('request_id', id).order('created_at'),
      supabase.rpc('os_costing_people'),
    ]);
    if (!r.data) { setMissing(true); return; }
    setReq(r.data as RequestRow);
    setQueue((qu.data as QueueRow) || null);
    setEvents((ev.data as EventRow[]) || []);
    setPeople((pp.data as Person[]) || []);
  }, [id]);
  useEffect(() => { load(); }, [load]);
  const { sheet, reload: reloadSheet } = useSheet(queue?.sheet_id || null);

  useEffect(() => {
    if (sheet && !text.mrp) setText((t) => ({ ...t, mrp: String(Math.round(Number(sheet.suggested_mrp) || 0) || '') }));
  }, [sheet]); // eslint-disable-line react-hooks/exhaustive-deps

  useEffect(() => {
    const s = search.trim();
    if (s.length < 2) { setFound([]); return; }
    const t = setTimeout(async () => {
      const { data } = await supabase.from('cost_sheet_list').select('*').eq('kind', 'standard').eq('status', 'approved')
        .or(`name.ilike.%${s.replace(/[%,()]/g, ' ')}%,product_name.ilike.%${s.replace(/[%,()]/g, ' ')}%,type_label.ilike.%${s.replace(/[%,()]/g, ' ')}%`).limit(12);
      setFound((data as SheetListRow[]) || []);
    }, 250);
    return () => clearTimeout(t);
  }, [search]);

  const run = async (fn: string, args: Record<string, unknown>, ok: string) => {
    setBusy(true); setError(''); setInfo('');
    const { data, error: e } = await supabase.rpc(fn, args);
    setBusy(false);
    if (e) { setError(rpcError(e)); return null; }
    setInfo(ok);
    await load();
    reloadSheet();
    return data ?? true;
  };

  if (missing) return <Notice>This request doesn&apos;t exist or you can&apos;t see it.</Notice>;
  if (!req) return <p className="text-sm text-ms-muted">Loading…</p>;

  const handler = access.can('costing', 'approve') || !!sheet?.is_top_exec;
  const editor = access.can('costing', 'edit');
  const openReq = isOpenReq(req.status);
  const sla = slaLabel(req.due_at, req.paused_at, !openReq);
  const disc = Number(req.expected_discount_pct) || 0;
  const mrpNum = Number(text.mrp) || 0;
  const gst = sheet?.gst_pct ?? 18;
  const marginAt = sheet && mrpNum > 0 ? ((mrpNum / (1 + gst / 100)) * (1 - disc / 100) - Number(sheet.unit_cost)) / ((mrpNum / (1 + gst / 100)) * (1 - disc / 100)) * 100 : null;
  const belowFloor = marginAt != null && sheet?.floor_pct != null && marginAt < Number(sheet.floor_pct);
  const accountants = people.filter((p) => p.role_code === 'cost_accountant');
  const engineers = people.filter((p) => p.role_code === 'production_engineer');

  return (
    <>
      <div className="mb-2 text-xs text-ms-muted"><Link href="/costing" className="hover:underline">Costing queue</Link></div>
      <PageHeader
        title={<span className="flex flex-wrap items-center gap-2">{req.number}
          <Badge tone={REQ_TONE[req.status]}>{REQ_STATUS[req.status]}</Badge>
          {req.urgent && <Badge tone="bad">Urgent</Badge>}
          {openReq && <Badge tone={sla.tone === 'ok' ? 'neutral' : sla.tone}>{sla.text}</Badge>}</span>}
        subtitle={[req.title, `× ${Number(req.qty)}`, req.brand_code, req.requested_by_name && `from ${req.requested_by_name}`,
          req.assigned_name && `with ${req.assigned_name}`].filter(Boolean).join(' · ')}
        actions={<AdminDelete kind="costing_request" id={id} after="/costing" />}
      />
      {error && <div className="mb-3"><Notice tone="bad">{error}</Notice></div>}
      {info && <div className="mb-3"><Notice tone="ok">{info}</Notice></div>}
      {req.status !== 'cancelled' && (() => {
        const st = req.status;
        const at = st === 'new' ? 0 : st === 'need_info' || (st === 'in_progress' && !sheet) ? 1 : st === 'in_progress' || st === 'waiting_approval' ? 2 : 4;
        const next = st === 'new' ? 'Pick it up and start the cost sheet from a similar product.'
          : st === 'need_info' ? 'Waiting for Sales to answer your question. The clock is paused until they do.'
          : st === 'in_progress' && !sheet ? 'Start the cost sheet from a similar sheet, or a blank one, below.'
          : st === 'in_progress' ? 'Check the lines and the margin, then send the price to Sales.'
          : st === 'waiting_approval' ? 'The price is with the GM / MD to approve before Sales gets it.'
          : 'Sales has the price. They add it to the quote with "Use in quotation".';
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Picked up', 'Cost sheet', 'Price checked', 'Price with Sales']} current={at} />
            <div className="mt-4 flex flex-wrap items-center gap-3 rounded-[12px] bg-ms-accent-soft px-4 py-3">
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-ms-accent text-white"><ArrowRight className="h-4 w-4" /></span>
              <div className="min-w-[200px] flex-1 text-sm"><span className="font-bold text-ms-accent">Next step: </span><span className="font-semibold text-ms-ink">{next}</span></div>
              {st === 'in_progress' && sheet && <a href="#price"><Button size="sm" variant="accent">Go to the price</Button></a>}
            </div>
          </div>
        );
      })()}

      <div className="grid gap-5 xl:grid-cols-[380px_1fr]">
        <div className="space-y-4">
          <Card title="What Sales asked for">
            <dl className="space-y-1.5 text-sm">
              <Row k="Item" v={req.title} />
              <Row k="Quantity" v={Number(req.qty)} />
              {req.base_product_name && <Row k="Based on" v={`${req.base_product_name}${req.base_product_code ? ` (${req.base_product_code})` : ''}`} />}
              {req.similar_to && <Row k="Similar to" v={req.similar_to} />}
              {req.dims_text && <Row k="Size" v={req.dims_text} />}
              {MATERIAL_FIELDS.filter(([k]) => req.materials?.[k]).map(([k, label]) => <Row key={k} k={label} v={req.materials[k]} />)}
              {req.required_by && <Row k="Needed by" v={when(req.required_by, false)} />}
              {req.expected_discount_pct != null && <Row k="Expected discount" v={`${Number(req.expected_discount_pct)}%`} />}
              {req.contact_name && <Row k="Customer" v={req.contact_name} />}
              {req.quote_number && <Row k="Quote" v={req.quote_number} />}
            </dl>
            {req.notes && <p className="mt-3 whitespace-pre-wrap rounded-ms bg-ms-surface-2 px-3 py-2 text-sm">{req.notes}</p>}
          </Card>
          <Attachments entityType="costing_request" entityId={req.id} canAdd={openReq} canRemove={false} title="Photos and sketches" />

          <CostingLinkCard requestId={req.id} canEdit={handler} sales={false} />
          {handler && openReq && (
            <Card title="People">
              <div className="space-y-3 text-sm">
                <Field label="Cost Accountant">
                  <Select value={req.assigned_to || ''} disabled={busy}
                    onChange={(e) => e.target.value && run('os_costing_request_assign', { p_request: id, p_user: e.target.value }, 'Assigned.')}>
                    <option value="">Not assigned</option>
                    {accountants.map((p) => <option key={p.id} value={p.id}>{p.full_name} ({p.open_requests} open)</option>)}
                  </Select>
                </Field>
                <Field label="Production Engineer (weights, labour, process)">
                  <div className="flex gap-2">
                    <Select value="" disabled={busy} onChange={(e) => e.target.value && run('os_costing_request_tag', { p_request: id, p_user: e.target.value, p_note: text.tagNote || null }, 'Tagged. They can fill in the sheet.')}>
                      <option value="">{req.engineer_name ? `Tagged: ${req.engineer_name}` : 'Tag someone…'}</option>
                      {engineers.map((p) => <option key={p.id} value={p.id}>{p.full_name} ({p.open_requests} open)</option>)}
                    </Select>
                  </div>
                  <Input className="mt-2" placeholder="What you need from them (optional)" value={text.tagNote} onChange={(e) => setText({ ...text, tagNote: e.target.value })} />
                </Field>
              </div>
            </Card>
          )}

          <Card title="Conversation">
            <ul className="space-y-2 text-sm">
              {events.map((e) => (
                <li key={e.id} className={`rounded-ms px-3 py-2 ${e.internal ? 'border border-dashed border-ms-line' : 'bg-ms-surface-2'}`}>
                  <div className="text-xs text-ms-muted">{EVENT_LABEL[e.kind] || e.kind} · {e.created_by_name || 'System'} · {when(e.created_at)}{e.internal ? ' · costing only' : ''}</div>
                  {e.body && <div className="whitespace-pre-wrap">{e.body}</div>}
                </li>
              ))}
            </ul>
            {openReq && (handler || editor) && (
              <div className="mt-3 space-y-2 border-t border-ms-line pt-3">
                <Input placeholder="Ask Sales for a detail (pauses the clock)" value={text.ask} onChange={(e) => setText({ ...text, ask: e.target.value })} />
                <Button size="sm" variant="ghost" disabled={busy || !text.ask.trim()}
                  onClick={async () => { if (await run('os_costing_request_ask', { p_request: id, p_question: text.ask }, 'Sent to Sales. The clock is paused until they answer.')) setText((t) => ({ ...t, ask: '' })); }}>Ask Sales</Button>
              </div>
            )}
            <div className="mt-3 space-y-2 border-t border-ms-line pt-3">
              <Input placeholder="Comment" value={text.comment} onChange={(e) => setText({ ...text, comment: e.target.value })} />
              <div className="flex items-center justify-between">
                <label className="flex items-center gap-2 text-xs text-ms-muted"><Toggle checked={text.internal} onChange={(v) => setText({ ...text, internal: v })} /> Costing only (Sales can&apos;t see it)</label>
                <Button size="sm" variant="ghost" disabled={busy || !text.comment.trim()}
                  onClick={async () => { if (await run('os_costing_request_comment', { p_request: id, p_body: text.comment, p_internal: text.internal }, 'Comment added.')) setText((t) => ({ ...t, comment: '' })); }}>Add</Button>
              </div>
            </div>
          </Card>
        </div>

        <div className="space-y-4">
          {!queue?.sheet_id ? (
            <Card title="Cost sheet">
              {openReq && (handler || editor) ? (
                <>
                  <p className="mb-3 text-sm text-ms-muted">Start from a similar approved sheet (its lines are copied, then adjust them) or from a blank sheet.</p>
                  <Input placeholder="Search sheets: Cloud 9, swing, dining chair…" value={search} onChange={(e) => setSearch(e.target.value)} />
                  {found.length > 0 && (
                    <ul className="mt-2 divide-y divide-ms-line rounded-ms border border-ms-line text-sm">
                      {found.map((s) => (
                        <li key={s.id} className="flex items-center justify-between gap-2 px-3 py-2">
                          <div className="min-w-0">
                            <div className="truncate font-semibold">{s.name} <span className="font-normal text-ms-muted">· {s.type_label}</span></div>
                            <div className="truncate text-xs text-ms-muted">{[s.size_label, s.product_name, `cost ${rupees(s.unit_cost)}`].filter(Boolean).join(' · ')}</div>
                          </div>
                          <Button size="sm" disabled={busy} onClick={() => run('os_costing_request_start', { p_request: id, p_from_sheet: s.id }, 'Sheet started from ' + s.name + '.')}>Use</Button>
                        </li>
                      ))}
                    </ul>
                  )}
                  <Button className="mt-3" variant="ghost" disabled={busy} onClick={() => run('os_costing_request_start', { p_request: id, p_from_sheet: null }, 'Blank sheet started.')}>Start blank</Button>
                </>
              ) : <p className="text-sm text-ms-muted">No cost sheet yet.</p>}
            </Card>
          ) : !sheet ? <p className="text-sm text-ms-muted">Loading the sheet…</p> : (
            <>
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="text-sm"><span className="font-semibold">{sheet.name}</span> <span className="text-ms-muted">· {sheet.size_label}</span></div>
                {openReq && (handler || editor) && (
                  <div className="flex items-center gap-2">
                    <Input placeholder="Restart from another sheet…" value={search} onChange={(e) => setSearch(e.target.value)} className="w-56" />
                  </div>
                )}
              </div>
              {found.length > 0 && openReq && (
                <ul className="divide-y divide-ms-line rounded-ms border border-ms-line text-sm">
                  {found.map((s) => (
                    <li key={s.id} className="flex items-center justify-between gap-2 px-3 py-2">
                      <span className="truncate">{s.name} · {s.type_label} · {rupees(s.unit_cost)}</span>
                      <Button size="sm" variant="ghost" disabled={busy} onClick={() => { setSearch(''); run('os_costing_request_start', { p_request: id, p_from_sheet: s.id }, 'Restarted from ' + s.name + '.'); }}>Replace lines</Button>
                    </li>
                  ))}
                </ul>
              )}
              <SheetEditor sheet={sheet} onSaved={() => { reloadSheet(); load(); }} />
            </>
          )}

          {sheet && openReq && handler && (
            <Card title={<span id="price" className="scroll-mt-6">Price for Sales</span>}>
              <div className="grid gap-3 sm:grid-cols-3">
                <Field label="Unit MRP (incl. GST)"><Input value={text.mrp} inputMode="numeric" onChange={(e) => setText({ ...text, mrp: e.target.value.replace(/[^\d]/g, '') })} /></Field>
                <Field label="Note for Sales (optional)"><Input value={text.note} onChange={(e) => setText({ ...text, note: e.target.value })} /></Field>
                <div className="text-sm">
                  <div className="text-xs text-ms-muted">Margin at {disc}% discount</div>
                  <div className={`text-lg font-bold ${belowFloor ? 'text-ms-bad' : 'text-ms-ok'}`}>{marginAt == null ? '—' : pct(marginAt)}</div>
                  <div className="text-xs text-ms-muted">floor {pct(sheet.floor_pct, 0)} · total {rupees(mrpNum * Number(req.qty))}</div>
                </div>
              </div>
              <p className="mt-2 text-xs text-ms-muted">Suggested {rupees(sheet.suggested_mrp)}. Below the floor, or ₹5 lakh and above in total, it goes to the GM / MD first; otherwise Sales gets it at once.</p>
              <Button className="mt-3" variant="accent" disabled={busy || !mrpNum || sheet.lines.length === 0}
                onClick={async () => {
                  const r = await run('os_costing_request_price', { p_request: id, p_unit_mrp: mrpNum, p_note: text.note || null }, '');
                  if (r) setInfo(r === 'costed' ? 'Priced. Sales can use it in the quotation now.' : 'Priced and sent to the GM / MD for approval.');
                }}>Send price</Button>
            </Card>
          )}

          {req.status === 'waiting_approval' && (
            <Card title="Approval">
              <p className="text-sm">Offered <b>{rupees(queue?.offered_unit_mrp)}</b> per piece · margin {pct(queue?.margin_pct)} (floor {pct(queue?.floor_pct, 0)}). Reason: {queue?.approval_reason}.</p>
              {sheet?.is_top_exec ? (
                <div className="mt-3 space-y-2">
                  <Input placeholder="Note (needed to send back)" value={text.decide} onChange={(e) => setText({ ...text, decide: e.target.value })} />
                  <div className="flex gap-2">
                    <Button variant="accent" disabled={busy} onClick={() => run('os_costing_request_decide', { p_request: id, p_approve: true, p_note: text.decide || null }, 'Approved. Sales has the price.')}>Approve price</Button>
                    <Button variant="ghost" disabled={busy} onClick={() => run('os_costing_request_decide', { p_request: id, p_approve: false, p_note: text.decide || null }, 'Sent back to costing.')}>Send back</Button>
                  </div>
                </div>
              ) : <p className="mt-2 text-xs text-ms-muted">Waiting for the GM or MD.</p>}
            </Card>
          )}

          {(req.status === 'costed' || req.status === 'approved') && (
            <Notice tone="ok">Priced at {rupees(req.unit_mrp)} per piece{req.used_quote_number ? `, added to ${req.used_quote_number}` : '. Waiting for Sales to use it in a quotation'}.</Notice>
          )}
        </div>
      </div>
      {req.can_cancel && openReq && (
        <details className="mt-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 py-4 shadow-ms">
          <summary className="flex cursor-pointer items-center gap-2 font-bold"><MoreHorizontal className="h-4 w-4 text-ms-muted" />Cancel this request</summary>
          <div className="mt-3">
          <div className="flex items-center gap-2">
            <Input placeholder="Reason to cancel" value={text.cancel} onChange={(e) => setText({ ...text, cancel: e.target.value })} className="w-48" />
            <Button variant="ghost" disabled={busy || !text.cancel.trim()}
              onClick={() => run('os_costing_request_cancel', { p_request: id, p_reason: text.cancel }, 'Cancelled.')}>Cancel request</Button>
          </div>
                  </div>
        </details>
      )}
    </>
  );
}

function Row({ k, v }: { k: string; v: React.ReactNode }) {
  return <div className="flex justify-between gap-3"><dt className="text-ms-muted">{k}</dt><dd className="text-right">{v}</dd></div>;
}
