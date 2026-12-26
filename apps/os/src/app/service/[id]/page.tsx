'use client';

// One service ticket: the problem, the warranty of the piece, the decision on cover, any repair charge and its payment,
// the visit, spare parts, photos and the full history.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Badge, Button, Card, Input, Notice, PageHeader, Select, Steps } from '@ms/ui/components';
import { ArrowRight, MoreHorizontal } from 'lucide-react';
import { supabase } from '@/lib/supabase';
import { ProductList } from '@/components/orders/ProductStrip';
import { useLinePhotos } from '@/components/orders/useLinePhotos';
import { money, rpcError, when } from '@/lib/sales';
import { shortDate } from '@/lib/purchase';
import { SLOT, type Slot } from '@/lib/install';
import Attachments from '@/components/os/Attachments';
import AdminDelete from '@/components/os/AdminDelete';
import {
  CHARGE, COVER, EVENT, KIND, PAY_MODES, SOURCE, SPARE, STATUS, nextStep,
  type Cover, type ServiceRate, type SpareStatus, type TicketDetail,
} from '@/lib/service';

interface EditLine { kind: 'work' | 'spare'; rate_id: string; description: string; shade: string; qty: string; rate: string }
type Team = { id: string; name: string; kind: string };

const years = (m: number) => (m % 12 === 0 ? `${m / 12} yr` : `${m} mo`);
const longDate = (d: string | null) => (d ? new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : '');
const today = () => new Date().toISOString().slice(0, 10);

export default function TicketPage() {
  const { id } = useParams<{ id: string }>();
  const [d, setD] = useState<(TicketDetail & { teams: Team[] }) | null>(null);
  const [missing, setMissing] = useState(false);
  const photos = useLinePhotos('tickets', [id]);
  const [rates, setRates] = useState<ServiceRate[]>([]);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState('');

  const load = useCallback(async () => {
    const { data } = await supabase.rpc('os_service_ticket', { p_id: id });
    if (!data) setMissing(true); else setD(data as TicketDetail & { teams: Team[] });
  }, [id]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    supabase.from('service_rate_list').select('*').eq('active', true).order('sort').then(({ data }) => setRates((data as ServiceRate[]) || []));
  }, []);

  const act = async (action: string, p: Record<string, unknown> = {}, done?: string) => {
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('os_service_act', { p_id: id, p_action: action, p });
    setBusy(false);
    if (error) { setMsg({ tone: 'bad', text: rpcError(error) }); return false; }
    if (done) setMsg({ tone: 'ok', text: done });
    setNote(''); await load(); return true;
  };

  if (missing) return <Notice tone="warn">This ticket was not found, or you cannot see it.</Notice>;
  if (!d) return <p className="text-sm text-ms-muted">Loading…</p>;
  const t = d.ticket;
  const closed = t.status === 'resolved' || t.status === 'cancelled';
  const step = nextStep({ ...t, spares_open: d.lines.filter((l) => l.kind === 'spare' && l.spare_status !== 'fitted').length });
  const late = !closed && (new Date(t.due_at) < new Date() || (!t.first_response_at && new Date(t.respond_by) < new Date()));

  return (
    <>
      <PageHeader title={<>{t.number} <span className="font-normal text-ms-muted">· {t.contact_name}</span></>}
        subtitle={<>{t.title} · <Link className="underline" href={`/orders/${t.order_id}`}>{t.order_number}</Link>{t.site_city ? ` · ${t.site_city}` : ''}</>}
        actions={<><AdminDelete kind="service_ticket" id={id} after="/service" /><Link className="text-sm underline" href="/service">← Service tickets</Link></>} />
      <div className="mb-4 flex flex-wrap items-center gap-2">
        <Badge tone={STATUS[t.status].tone}>{STATUS[t.status].label}</Badge>
        {t.priority === 'urgent' && <Badge tone="bad">Urgent</Badge>}
        <Badge>{KIND[t.kind]}</Badge>
        {late && <Badge tone="bad">Late</Badge>}
        <span className="text-sm text-ms-muted">Owner {t.owner_name || '—'} · {SOURCE[t.source] || t.source} {when(t.created_at)}</span>
      </div>
      {t.status !== 'cancelled' && (() => {
        const st = t.status;
        const at = st === 'resolved' ? 4 : st === 'to_fix' ? 3 : st === 'waiting_customer' || st === 'cover_check' || t.cover ? 2 : t.first_response_at ? 1 : 0;
        const due = closed ? '' : t.first_response_at ? ` Fix by ${longDate(t.due_at)}.` : ` Call back by ${when(t.respond_by)}, fix by ${longDate(t.due_at)}.`;
        return (
          <div className="mb-5 rounded-ms border border-ms-line/70 bg-ms-surface px-5 pb-4 pt-5 shadow-ms">
            <Steps steps={['Customer called', 'Warranty decided', 'Repair planned', 'Resolved']} current={at} />
            {step && (
              <div className={`mt-4 flex items-center gap-3 rounded-[12px] px-4 py-3 ${late ? 'bg-ms-bad-soft' : 'bg-ms-accent-soft'}`}>
                <span className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-full text-white ${late ? 'bg-ms-bad' : 'bg-ms-accent'}`}><ArrowRight className="h-4 w-4" /></span>
                <div className="text-sm"><span className={`font-bold ${late ? 'text-ms-bad' : 'text-ms-accent'}`}>{late ? 'Late. Next step: ' : 'Next step: '}</span><span className="font-semibold text-ms-ink">{step}.{due}</span></div>
              </div>
            )}
          </div>
        );
      })()}
      {t.status === 'cancelled' && step && <div className="mb-4"><Notice tone="neutral">{step}.</Notice></div>}
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <div className="grid gap-4 lg:grid-cols-[1fr_360px]">
        <div className="space-y-4">
          <Card title="The problem">
            <p className="text-sm">{t.title}{t.line_name ? ` · ${t.line_name}` : ''}</p>
            {t.body && <p className="mt-2 whitespace-pre-wrap text-sm text-ms-muted">{t.body}</p>}
            {photos[id] && <div className="mt-3"><ProductList lines={photos[id]} /></div>}
            <p className="mt-2 text-xs text-ms-muted">Delivered {t.delivered_at ? longDate(t.delivered_at) : '—'}{t.installed_at ? ` · installed ${longDate(t.installed_at)}` : ''}</p>
          </Card>

          <Card title="Warranty">
            {!t.warranty || !t.warranty.starts_on ? <p className="text-sm text-ms-muted">No delivery date on this order, so the system cannot check the warranty. Decide from the order papers.</p> : (
              <>
                <p className="mb-2 text-sm">{t.in_warranty ? <span className="font-semibold text-ms-ok">Still in warranty</span> : <span className="font-semibold text-ms-bad">Warranty over</span>} on the day it was reported (started {longDate(t.warranty.starts_on)}).</p>
                <div className="space-y-2">
                  {t.warranty.pieces.map((p, i) => (
                    <div key={p.line_id + i} className="rounded-ms border border-ms-line p-2 text-sm">
                      <div className="font-medium">{p.name}{p.set_no ? ` · finish choice ${p.set_no}` : ''}</div>
                      <div className="mt-1 grid gap-x-4 sm:grid-cols-2">
                        {p.parts.map((x) => (
                          <div key={x.part + x.material} className="flex justify-between gap-2">
                            <span className="text-ms-muted">{x.part}: {x.material && x.material !== x.part ? x.material : 'standard'}</span>
                            <span className={x.until && x.until < today() ? 'text-ms-bad' : ''}>{years(x.months)}{x.until ? ` · till ${longDate(x.until)}` : ''}</span>
                          </div>
                        ))}
                      </div>
                    </div>
                  ))}
                </div>
              </>
            )}
            {t.cover && <p className="mt-3 text-sm"><b>{COVER[t.cover]}</b> · {t.cover_by_name} {when(t.cover_at)}: {t.cover_note}</p>}
            {t.disputed_at && <p className="mt-1 text-sm text-[var(--ms-warn)]">Disputed by the owner: {t.dispute_note}. Waiting for Operations.</p>}
            {!closed && <CoverBox d={d} busy={busy} act={act} />}
          </Card>

          <Lines d={d} rates={rates} busy={busy} act={act} />

          <Card title="History">
            <ul className="space-y-2 text-sm">
              {d.events.map((e, i) => (
                <li key={i} className="flex gap-3">
                  <span className="w-28 shrink-0 text-xs text-ms-muted">{when(e.at)}</span>
                  <span><b>{EVENT[e.kind] || e.kind}</b>{e.body ? `: ${e.body}` : ''}<span className="text-ms-muted">{e.by ? ` · ${e.by}` : ''}</span></span>
                </li>
              ))}
            </ul>
            <div className="mt-3 flex gap-2">
              <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Add a note" />
              <Button variant="ghost" disabled={busy || !note.trim()} onClick={() => act('note', { note })}>Add</Button>
            </div>
          </Card>
        </div>

        <div className="space-y-4">
          {!closed && d.can.work && !t.first_response_at && (
            <Card title="Call the customer">
              <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="What did the customer say?" />
              <Button className="mt-2" disabled={busy || !note.trim()} onClick={() => act('called', { note }, 'Call noted.')}>Called</Button>
            </Card>
          )}
          <Charge d={d} busy={busy} act={act} />
          <ServiceInvoiceCard d={d} />
          <Visit d={d} busy={busy} act={act} />
          <Attachments entityType="service_ticket" entityId={t.id} canAdd={!closed} canRemove={d.can.work} title="Photos and videos" emptyText="No photos yet. Ask the customer to add them on their order link, or add them here." />
          <Finish d={d} busy={busy} act={act} />
        </div>
      </div>
    </>
  );
}

type Act = (action: string, p?: Record<string, unknown>, done?: string) => Promise<boolean>;

function CoverBox({ d, busy, act }: { d: TicketDetail; busy: boolean; act: Act }) {
  const t = d.ticket;
  const [cover, setCover] = useState<Cover>(t.in_warranty === false ? 'not_covered' : 'covered');
  const [note, setNote] = useState('');
  // QC (or a manager) decides once; a disputed decision is settled by Operations only.
  const deciding = t.cover ? !!t.disputed_at && d.can.manage : d.can.cover && (t.status === 'open' || t.status === 'cover_check');
  return (
    <div className="mt-3 space-y-2 border-t border-ms-line pt-3">
      {d.can.work && !t.cover && t.status === 'open' && (
        <div className="flex flex-wrap items-center gap-2">
          <Button size="sm" variant="ghost" disabled={busy} onClick={() => act('to_check', {}, 'Sent to the QC Supervisor.')}>Send for the warranty check</Button>
          <span className="text-xs text-ms-muted">The QC Supervisor decides from the photos.</span>
        </div>
      )}
      {deciding && (
        <div className="grid gap-2 sm:grid-cols-[230px_1fr_auto]">
          <Select value={cover} onChange={(e) => setCover(e.target.value as Cover)}>
            <option value="covered">Covered by warranty</option>
            <option value="not_covered">Not covered</option>
            {d.can.manage && <option value="goodwill">Free, as goodwill</option>}
          </Select>
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Why (what the photos show)" />
          <Button disabled={busy || !note.trim()} onClick={() => act('cover', { cover, note }, 'Decision saved.')}>{t.disputed_at ? 'Settle' : 'Decide'}</Button>
        </div>
      )}
      {d.can.work && t.cover && !t.disputed_at && !['accepted', 'paid'].includes(t.charge_status) && (
        <div className="flex gap-2">
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Disagree? Write why for Operations" />
          <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => act('dispute', { note }, 'Sent to Operations.')}>Dispute</Button>
        </div>
      )}
    </div>
  );
}

function Lines({ d, rates, busy, act }: { d: TicketDetail; rates: ServiceRate[]; busy: boolean; act: Act }) {
  const t = d.ticket;
  const free = t.cover === 'covered' || t.cover === 'goodwill';
  const locked = ['quoted', 'accepted', 'paid'].includes(t.charge_status) || t.status === 'resolved' || t.status === 'cancelled';
  const [edit, setEdit] = useState<EditLine[] | null>(null);
  const start = () => setEdit(d.lines.length ? d.lines.map((l) => ({ kind: l.kind, rate_id: l.rate_id || '', description: l.description, shade: l.shade || '',
    qty: String(Number(l.qty)), rate: String(Number(l.rate)) })) : [{ kind: 'work', rate_id: '', description: '', shade: '', qty: '1', rate: '' }]);
  const set = (i: number, k: keyof EditLine, v: string) => setEdit((e) => e && e.map((x, j) => {
    if (j !== i) return x;
    const n = { ...x, [k]: v };
    if (k === 'rate_id') { const r = rates.find((r) => r.id === v); if (r) { n.description = r.name; n.rate = String(Number(r.rate)); } }
    return n;
  }));
  const total = (edit || []).reduce((s, l) => s + (free ? 0 : Number(l.qty || 0) * Number(l.rate || 0)), 0);

  return (
    <Card title="Work and spare parts" actions={d.can.work && !locked && !edit ? <Button size="sm" variant="ghost" onClick={start}>{d.lines.length ? 'Change' : 'Add'}</Button> : undefined}>
      {!edit && (d.lines.length === 0 ? <p className="text-sm text-ms-muted">Nothing added. Add the repair work and any spare part needed{free ? ' (no charge: covered)' : ''}.</p> : (
        <table className="w-full text-sm"><tbody>
          {d.lines.map((l) => (
            <tr key={l.id} className="border-t border-ms-line first:border-0 align-top">
              <td className="py-1.5 pr-2">{l.description}{l.shade && <span className="text-ms-muted"> · shade {l.shade}</span>}
                {l.kind === 'spare' && <div><SpareStatusPick d={d} line={l.id} status={l.spare_status || 'to_arrange'} busy={busy} act={act} /></div>}</td>
              <td className="py-1.5 pr-2 text-right whitespace-nowrap">{Number(l.qty)} × {money(l.rate)}</td>
              <td className="py-1.5 text-right whitespace-nowrap">{money(l.amount)}</td>
            </tr>
          ))}
          <tr className="border-t border-ms-line font-semibold"><td className="py-1.5" colSpan={2}>{free ? 'No charge (covered)' : 'Charge, including GST'}</td><td className="py-1.5 text-right">{money(t.charge_total)}</td></tr>
        </tbody></table>
      ))}
      {edit && (
        <div className="space-y-3">
          {edit.map((l, i) => (
            <div key={i} className="grid grid-cols-12 gap-2 rounded-ms border border-ms-line p-2">
              <Select className="col-span-12 sm:col-span-3" value={l.kind} onChange={(e) => set(i, 'kind', e.target.value)}>
                <option value="work">Work</option><option value="spare">Spare part</option>
              </Select>
              <Select className="col-span-12 sm:col-span-9" value={l.rate_id} onChange={(e) => set(i, 'rate_id', e.target.value)}>
                <option value="">From the rate list (optional)</option>
                {rates.map((r) => <option key={r.id} value={r.id}>{r.name} · {money(r.rate)} per {r.unit}</option>)}
              </Select>
              <Input className="col-span-12" value={l.description} onChange={(e) => set(i, 'description', e.target.value)} placeholder="What it is" />
              {l.kind === 'spare' && <Input className="col-span-12 sm:col-span-4" value={l.shade} onChange={(e) => set(i, 'shade', e.target.value)} placeholder="Shade code to match" />}
              <Input className={`col-span-4 ${l.kind === 'spare' ? 'sm:col-span-2' : 'sm:col-span-3'}`} inputMode="decimal" value={l.qty} onChange={(e) => set(i, 'qty', e.target.value)} placeholder="Qty" aria-label="Quantity" />
              <Input className={`col-span-6 ${l.kind === 'spare' ? 'sm:col-span-5' : 'sm:col-span-8'}`} inputMode="decimal" disabled={free} value={free ? '0' : l.rate} onChange={(e) => set(i, 'rate', e.target.value)} placeholder="Rate ₹ incl. GST" aria-label="Rate" />
              <button type="button" className="col-span-2 sm:col-span-1 text-ms-muted" aria-label="Remove line" onClick={() => setEdit(edit.filter((_, j) => j !== i))}>✕</button>
            </div>
          ))}
          <div className="flex flex-wrap items-center gap-2">
            <Button size="sm" variant="ghost" onClick={() => setEdit([...edit, { kind: 'work', rate_id: '', description: '', shade: '', qty: '1', rate: '' }])}>+ Line</Button>
            <span className="text-sm text-ms-muted">{free ? 'No charge: covered' : `Total ${money(total)}`}</span>
            <span className="flex-1" />
            <Button size="sm" variant="ghost" onClick={() => setEdit(null)}>Cancel</Button>
            <Button size="sm" disabled={busy} onClick={async () => {
              const ok = await act('lines', { lines: edit.map((l) => ({ ...l, rate_id: l.rate_id || null })) }, 'Saved.');
              if (ok) setEdit(null);
            }}>Save</Button>
          </div>
        </div>
      )}
    </Card>
  );
}

function SpareStatusPick({ d, line, status, busy, act }: { d: TicketDetail; line: string; status: SpareStatus; busy: boolean; act: Act }) {
  if (!d.can.spares || d.ticket.status === 'resolved') return <span className="text-xs text-ms-muted">Spare part: {SPARE[status]}</span>;
  return (
    <select className="mt-1 rounded-ms border border-ms-line bg-ms-bg px-1 py-0.5 text-xs" disabled={busy} value={status}
      onChange={(e) => act('spare', { line_id: line, status: e.target.value })} aria-label="Spare part status">
      {(Object.keys(SPARE) as SpareStatus[]).map((s) => <option key={s} value={s}>Spare part: {SPARE[s]}</option>)}
    </select>
  );
}

function Charge({ d, busy, act }: { d: TicketDetail; busy: boolean; act: Act }) {
  const t = d.ticket;
  const [note, setNote] = useState('');
  const [amt, setAmt] = useState('');
  const [mode, setMode] = useState('upi');
  const [ref, setRef] = useState('');
  if (t.cover !== 'not_covered' && t.charge_status === 'none') return null;
  const left = Number(t.charge_total) - Number(t.paid_amount);
  return (
    <Card title="Repair charge">
      <p className="text-sm"><b>{CHARGE[t.charge_status]}</b>{Number(t.charge_total) > 0 && ` · ${money(t.charge_total)}`}</p>
      {t.charge_reply_by && <p className="text-xs text-ms-muted">Answer from {t.charge_reply_by} {when(t.charge_reply_at)}</p>}
      {Number(t.paid_amount) > 0 && <p className="text-xs text-ms-muted">Received {money(t.paid_amount)} by {PAY_MODES[t.paid_mode || ''] || t.paid_mode} on {shortDate(t.paid_on)}{t.paid_ref ? ` · ${t.paid_ref}` : ''}</p>}
      {t.waive_reason && <p className="text-xs text-ms-muted">Waived: {t.waive_reason}</p>}
      <div className="mt-3 space-y-2">
        {d.can.work && ['none', 'declined'].includes(t.charge_status) && t.cover === 'not_covered' && (
          <Button size="sm" disabled={busy || Number(t.charge_total) <= 0} onClick={() => act('send_charge', {}, 'The customer sees the charge on their order link. Share the link if needed.')}>Send the charge to the customer</Button>
        )}
        {d.can.work && t.charge_status === 'quoted' && (
          <>
            <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Customer answered by phone? How?" />
            <div className="flex flex-wrap gap-2">
              <Button size="sm" disabled={busy || !note.trim()} onClick={() => act('charge_reply', { answer: 'accepted', note }, 'Saved.')}>Accepted</Button>
              <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => act('charge_reply', { answer: 'declined', note }, 'Saved.')}>Declined</Button>
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => act('take_back', {}, 'Taken back. Change the lines and send again.')}>Take back</Button>
            </div>
          </>
        )}
        {d.can.pay && ['accepted', 'quoted'].includes(t.charge_status) && left > 0 && (
          <div className="space-y-2 border-t border-ms-line pt-2">
            <div className="text-xs font-semibold uppercase tracking-wider text-ms-muted">Record a payment</div>
            <div className="grid grid-cols-2 gap-2">
              <Input inputMode="decimal" value={amt} onChange={(e) => setAmt(e.target.value)} placeholder={`₹ ${left}`} aria-label="Amount" />
              <Select value={mode} onChange={(e) => setMode(e.target.value)}>{Object.entries(PAY_MODES).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</Select>
            </div>
            {mode !== 'cash' && <Input value={ref} onChange={(e) => setRef(e.target.value)} placeholder="Payment reference" />}
            <Button size="sm" disabled={busy || !amt} onClick={() => act('paid', { amount: amt, mode, ref }, 'Payment recorded.')}>Record</Button>
          </div>
        )}
        {d.can.waive && ['quoted', 'accepted', 'declined'].includes(t.charge_status) && Number(t.paid_amount) === 0 && (
          <div className="flex gap-2 border-t border-ms-line pt-2">
            <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Reason to waive" />
            <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => act('waive', { note }, 'Charge waived.')}>Waive</Button>
          </div>
        )}
      </div>
    </Card>
  );
}

// The GST invoice for an accepted or paid repair charge (Accounts issues it; same INV series as product invoices).
function ServiceInvoiceCard({ d }: { d: TicketDetail }) {
  const t = d.ticket;
  const [inv, setInv] = useState<{ number: string; total: number; status: string; invoice_date: string; id: string } | null | undefined>(undefined);
  const [busy, setBusy] = useState(false);
  const [why, setWhy] = useState('');
  const [msg, setMsg] = useState('');
  const load = () => supabase.from('service_invoice_list').select('id, number, total, status, invoice_date').eq('ticket_id', t.id)
    .order('issued_at', { ascending: false }).limit(1).maybeSingle().then(({ data }) => setInv((data as typeof inv) || null));
  useEffect(() => { load(); }, [t.id]); // eslint-disable-line react-hooks/exhaustive-deps
  if (!['accepted', 'paid'].includes(t.charge_status) || inv === undefined) return null;
  const live = inv && inv.status === 'issued' ? inv : null;
  const run = async (fn: () => PromiseLike<{ error: { message: string } | null }>) => {
    setBusy(true); setMsg('');
    const { error } = await fn();
    setBusy(false);
    if (error) setMsg(rpcError(error)); else { setWhy(''); load(); }
  };
  if (!live && !d.can.pay) return null;
  return (
    <Card title="GST invoice">
      {live ? (
        <div className="space-y-2 text-sm">
          <p><b>{live.number}</b> · {money(live.total)} · {shortDate(live.invoice_date)}</p>
          <Link href={`/service/${t.id}/invoice`} className="inline-block font-semibold text-ms-accent underline">Print or save as PDF</Link>
          {d.can.pay && (
            <div className="flex gap-2 border-t border-ms-line pt-2">
              <Input value={why} onChange={(e) => setWhy(e.target.value)} placeholder="Reason to cancel" />
              <Button size="sm" variant="ghost" disabled={busy || !why.trim()} onClick={() => run(() => supabase.rpc('os_service_invoice_cancel', { p_id: live.id, p_reason: why }))}>Cancel</Button>
            </div>
          )}
        </div>
      ) : (
        <div className="space-y-2 text-sm">
          <p className="text-ms-muted">The customer {t.charge_status === 'paid' ? 'has paid' : 'has accepted'} the repair charge. Issue the GST invoice; it takes the next INV number and goes to Tally with the other sales.</p>
          {inv?.status === 'cancelled' && <p className="text-xs text-ms-muted">Earlier invoice {inv.number} was cancelled.</p>}
          <Button size="sm" disabled={busy} onClick={() => run(() => supabase.rpc('os_service_invoice_issue', { p_ticket: t.id }))}>Issue GST invoice</Button>
        </div>
      )}
      {msg && <div className="mt-2"><Notice tone="bad">{msg}</Notice></div>}
    </Card>
  );
}

function Visit({ d, busy, act }: { d: TicketDetail & { teams?: Team[] }; busy: boolean; act: Act }) {
  const t = d.ticket;
  const [on, setOn] = useState(t.visit_on || '');
  const [slot, setSlot] = useState<Slot | ''>(t.visit_slot || '');
  const [team, setTeam] = useState(t.visit_team_id || '');
  const [note, setNote] = useState(t.visit_note || '');
  const closed = t.status === 'resolved' || t.status === 'cancelled';
  if ((closed || !d.can.plan) && !t.visit_on) return null;
  return (
    <Card title="Visit">
      {t.visit_on && <p className="mb-2 text-sm"><b>{shortDate(t.visit_on)}</b>{t.visit_slot ? ` · ${SLOT[t.visit_slot].toLowerCase()}` : ''}{t.team_name ? ` · ${t.team_name}` : ''}{t.visit_note ? ` · ${t.visit_note}` : ''}</p>}
      {!closed && d.can.plan && (
        <div className="space-y-2">
          <div className="grid grid-cols-2 gap-2">
            <Input type="date" min={today()} value={on} onChange={(e) => setOn(e.target.value)} aria-label="Visit date" />
            <Select value={slot} onChange={(e) => setSlot(e.target.value as Slot | '')}>
              <option value="">Any time</option>{(Object.keys(SLOT) as Slot[]).map((s) => <option key={s} value={s}>{SLOT[s]}</option>)}
            </Select>
          </div>
          <Select value={team} onChange={(e) => setTeam(e.target.value)}>
            <option value="">Who goes (optional)</option>
            {(d.teams || []).map((x) => <option key={x.id} value={x.id}>{x.name}{x.kind === 'contractor' ? ' (contractor)' : ''}</option>)}
          </Select>
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Note for the team (optional)" />
          <Button size="sm" disabled={busy || !on} onClick={() => act('plan', { visit_on: on, slot: slot || null, team_id: team || null, note }, 'Visit planned.')}>{t.visit_on ? 'Change visit' : 'Plan visit'}</Button>
        </div>
      )}
    </Card>
  );
}

function Finish({ d, busy, act }: { d: TicketDetail; busy: boolean; act: Act }) {
  const t = d.ticket;
  const [note, setNote] = useState('');
  const [noFix, setNoFix] = useState(false);
  if (t.status === 'cancelled') return <Card title="Cancelled"><p className="text-sm">{t.cancelled_reason}</p></Card>;
  if (t.status === 'resolved') {
    return (
      <Card title="Resolved">
        <p className="text-sm">{t.resolution}</p>
        <p className="text-xs text-ms-muted">{when(t.resolved_at)}</p>
        {d.can.work && (
          <div className="mt-2 flex gap-2">
            <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Why reopen?" />
            <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => act('reopen', { note }, 'Reopened.')}>Reopen</Button>
          </div>
        )}
      </Card>
    );
  }
  if (!d.can.resolve && !d.can.manage) return null;
  return (
    <Card title="Finish">
      {d.can.resolve && (
        <div className="space-y-2">
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="What was done" />
          {!t.cover && t.charge_status === 'none' && t.kind !== 'low_rating' && t.kind !== 'care' && (
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={noFix} onChange={(e) => setNoFix(e.target.checked)} /> No repair was needed</label>
          )}
          <Button size="sm" disabled={busy || !note.trim()} onClick={() => act('resolve', { note, no_fix: noFix ? 'true' : 'false' }, 'Resolved.')}>Resolve</Button>
        </div>
      )}
      {(d.can.work || d.can.manage) && (
        <details className="mt-3 border-t border-ms-line pt-3">
          <summary className="flex cursor-pointer items-center gap-2 text-sm font-semibold text-ms-muted"><MoreHorizontal className="h-4 w-4" />Priority and cancelling</summary>
      {d.can.work && (
        <div className="mt-3 flex items-center gap-2 border-t border-ms-line pt-3 text-sm">
          <span className="text-ms-muted">Priority</span>
          <Button size="sm" variant="ghost" disabled={busy} onClick={() => act('priority', { priority: t.priority === 'urgent' ? 'normal' : 'urgent' })}>
            {t.priority === 'urgent' ? 'Make normal' : 'Make urgent'}</Button>
        </div>
      )}
      {d.can.manage && (
        <div className="mt-3 flex gap-2 border-t border-ms-line pt-3">
          <Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="Reason to cancel (e.g. opened twice)" />
          <Button size="sm" variant="ghost" disabled={busy || !note.trim()} onClick={() => act('cancel', { note }, 'Cancelled.')}>Cancel ticket</Button>
        </div>
      )}
        </details>
      )}
    </Card>
  );
}

