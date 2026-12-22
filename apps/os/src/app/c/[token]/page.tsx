'use client';

// The customer's own order page, opened from WhatsApp with no login. Before delivery: where the order is, the vehicle,
// the installation date and the balance with UPI and bank details. After delivery: a warranty card for each piece,
// how to care for the materials, the invoices, a rating, a damage report within 24 hours, and "Need help?" for any
// later problem, with the progress of each request and any repair charge to accept.
import Link from 'next/link';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { Qr } from '@/components/os/Qr';
import { count, upiHref } from '@/lib/dispatch';
import { SLOT, dayLabel, type Slot } from '@/lib/install';
import { linkPost, linkUpload } from '@/lib/linkClient';

interface Part { part: string; material: string; months: number; until: string | null }
interface View {
  kind: 'customer';
  order: { number: string | null; status: string; order_date: string; promised_date: string | null; customer: string | null; city: string | null; installation_needed: boolean };
  brand: { code: string; name: string; tagline: string | null; instagram: string | null; website: string | null };
  salesperson: { name: string; phone: string | null } | null;
  company: { name: string | null; phone: string | null; email: string | null; address: string | null };
  stages: { key: string; label: string; at: string | null; done: boolean }[];
  items: { name: string; qty: number }[];
  shipments: { mode: string; carrier: string | null; ref: string | null; vehicle: string | null; driver_name: string | null; driver_phone: string | null;
    status: string; loaded_at: string | null; delivered_at: string | null; received_by: string | null }[];
  installation: { status: string; date: string | null; slot: Slot | null; team: string | null; site_check: string; done_at: string | null; signed_by: string | null } | null;
  money: { total: number; paid: number; balance: number; storage: number; upi: string | null;
    bank: { name?: string; branch?: string; account?: string; ifsc?: string } | null };
  invoices: { id: string; number: string; date: string; total: number }[];
  handover: { starts_on: string | null; pieces: { line_id: string; name: string; qty: number; set_no: number | null; parts: Part[] }[];
    care: { title: string; tips: string[] }[] } | null;
  feedback: { rating: number; body: string | null } | null;
  damage: { open_until: string | null; open: boolean; reported: number };
  review_url: string | null;
  service?: Service;
}
interface Ticket {
  id: string; number: string; title: string; status: string; opened: string; visit_on: string | null; visit_slot: Slot | null;
  cover: string | null; resolved_at: string | null; resolution: string | null; charge_status: string; charge_total: number; paid: number;
  charge_lines: { description: string; qty: number; amount: number }[] | null;
}
interface Service { can_ask: boolean; pieces: { id: string; name: string }[]; tickets: Ticket[] }

const rs = (n: number | null | undefined) => '₹' + Number(n || 0).toLocaleString('en-IN', { maximumFractionDigits: 0 });
const date = (d: string | null) => (d ? new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : '');
const years = (m: number) => (m % 12 === 0 ? `${m / 12} year${m === 12 ? '' : 's'}` : `${m} months`);
const tel = (p: string | null | undefined) => (p ? 'tel:' + p.replace(/[^\d+]/g, '') : undefined);

export default function CustomerPage() {
  const { token } = useParams<{ token: string }>();
  const [v, setV] = useState<View | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const r = await fetch(`/api/link/${token}`, { cache: 'no-store' });
    const j = await r.json().catch(() => ({}));
    if (!r.ok) setErr(j.error || 'This link could not be opened.'); else setV(j as View);
  }, [token]);
  useEffect(() => { load(); }, [load]);

  if (err) return <main className="mx-auto max-w-lg p-6"><Notice tone="warn">{err}</Notice></main>;
  if (!v) return <main className="mx-auto max-w-lg p-6 text-sm text-ms-muted">Loading your order…</main>;
  const o = v.order;
  const delivered = !!v.handover;
  const live = v.shipments.find((s) => s.status === 'loaded');

  return (
    <main className="mx-auto max-w-2xl space-y-4 p-4 pb-16 sm:p-6">
      <header className="pb-2">
        <div className="text-2xl font-extrabold tracking-tight">{v.brand.name}</div>
        {v.brand.tagline && <div className="text-xs uppercase tracking-widest text-ms-muted">{v.brand.tagline}</div>}
        <h1 className="mt-4 text-lg font-bold">Hello{o.customer ? `, ${o.customer}` : ''}</h1>
        <p className="text-sm text-ms-muted">Order {o.number} · {o.city}{o.promised_date && !delivered && ` · promised for ${date(o.promised_date)}`}</p>
      </header>

      <Card title="Where your order is">
        <ol className="space-y-3">
          {v.stages.map((s, i) => {
            const current = !s.done && (i === 0 || v.stages[i - 1].done);
            return (
              <li key={s.key} className="flex items-start gap-3">
                <span className={`mt-0.5 flex h-5 w-5 shrink-0 items-center justify-center rounded-full text-[11px] font-bold ${s.done ? 'bg-ms-ok text-white' : current ? 'border-2 border-[var(--ms-accent)]' : 'border border-ms-line'}`}>
                  {s.done ? '✓' : ''}
                </span>
                <div>
                  <div className={s.done || current ? 'font-semibold' : 'text-ms-muted'}>{s.label}</div>
                  {s.at && s.done && <div className="text-xs text-ms-muted">{date(s.at)}</div>}
                  {current && <div className="text-xs text-[var(--ms-accent)]">{s.key === 'making' ? 'In progress' : 'Next step'}</div>}
                </div>
              </li>
            );
          })}
        </ol>
      </Card>

      {live && (
        <Card title="On the way">
          <p className="text-sm">{[live.carrier, live.vehicle].filter(Boolean).join(' · ')}{live.ref && ` · ref ${live.ref}`}</p>
          {live.driver_name && <p className="mt-1 text-sm">Driver {live.driver_name}{live.driver_phone && <> · <a className="underline" href={tel(live.driver_phone)}>{live.driver_phone}</a></>}</p>}
          <p className="mt-1 text-xs text-ms-muted">Left our factory {date(live.loaded_at)}.</p>
        </Card>
      )}

      {o.installation_needed && (
        <Card title="Installation">
          {!v.installation || v.installation.status === 'to_plan' ? (
            <p className="text-sm">{v.installation?.site_check === 'needed' ? 'We will first visit to check the ceiling, then fix a date with you.' : 'We will call you to fix a date for installation.'}</p>
          ) : v.installation.status === 'done' ? (
            <p className="text-sm">Installed on {date(v.installation.done_at)}, signed by {v.installation.signed_by}.</p>
          ) : (
            <p className="text-sm">Planned on <b>{dayLabel(v.installation.date)}</b>{v.installation.slot && ` (${SLOT[v.installation.slot].toLowerCase()})`}. Our team will call before coming.</p>
          )}
        </Card>
      )}

      <Card title="Payment">
        <div className="space-y-1 text-sm">
          <Row k="Order value" v={rs(v.money.total)} />
          {Number(v.money.storage) > 0 && <Row k="Includes storage charges" v={rs(v.money.storage)} />}
          <Row k="Paid" v={rs(v.money.paid)} />
          <div className="flex justify-between border-t border-ms-line pt-2 text-base font-bold"><span>Balance</span><span>{rs(v.money.balance)}</span></div>
        </div>
        {Number(v.money.balance) > 0 && (
          <div className="mt-4 grid gap-4 sm:grid-cols-[auto_1fr]">
            {v.money.upi && (
              <div className="text-center">
                <Qr value={upiHref(v.money.upi, v.company.name || 'Minimal Stroke Studio', Number(v.money.balance), o.number || 'Order')} size={140} />
                <a className="mt-2 inline-block text-sm font-semibold underline sm:hidden"
                  href={upiHref(v.money.upi, v.company.name || 'Minimal Stroke Studio', Number(v.money.balance), o.number || 'Order')}>Pay with a UPI app</a>
                <div className="text-xs text-ms-muted">UPI {v.money.upi}</div>
              </div>
            )}
            {v.money.bank?.account && (
              <div className="text-sm">
                <div className="text-xs font-semibold uppercase tracking-wider text-ms-muted">Or by bank transfer</div>
                <div className="mt-1">{v.company.name}</div>
                <div>{v.money.bank.name}{v.money.bank.branch && `, ${v.money.bank.branch}`}</div>
                <div>Account <b>{v.money.bank.account}</b></div>
                <div>IFSC <b>{v.money.bank.ifsc}</b></div>
                <p className="mt-2 text-xs text-ms-muted">Please write your order number {o.number} with the payment.</p>
              </div>
            )}
          </div>
        )}
      </Card>

      {v.invoices.length > 0 && (
        <Card title="Invoices">
          <ul className="divide-y divide-ms-line text-sm">
            {v.invoices.map((i) => (
              <li key={i.id} className="flex items-center justify-between py-2">
                <span>{i.number} · {date(i.date)} · {rs(i.total)}</span>
                <Link className="font-semibold underline" href={`/c/${token}/invoice/${i.id}`}>View or save</Link>
              </li>
            ))}
          </ul>
        </Card>
      )}

      {v.handover && (
        <Card title="Your warranty">
          <p className="mb-3 text-sm text-ms-muted">
            {v.handover.starts_on ? `Warranty starts on ${date(v.handover.starts_on)}.` : 'Warranty starts on delivery.'} Keep this page; it is your warranty card.
          </p>
          <div className="space-y-3">
            {v.handover.pieces.map((p, i) => (
              <div key={p.line_id + i} className="rounded-ms border border-ms-line p-3">
                <div className="font-semibold">{p.name} <span className="font-normal text-ms-muted">× {Number(p.qty)}{p.set_no ? ` · finish choice ${p.set_no}` : ''}</span></div>
                <table className="mt-2 w-full text-sm"><tbody>
                  {p.parts.map((x) => (
                    <tr key={x.part + x.material} className="border-t border-ms-line first:border-0">
                      <td className="py-1 pr-2 align-top text-ms-muted">{x.part}</td>
                      <td className="py-1 pr-2 align-top">{x.material && x.material !== x.part ? x.material : <span className="text-ms-muted">Standard</span>}</td>
                      <td className="whitespace-nowrap py-1 text-right align-top">{years(x.months)}{x.until && <div className="text-xs text-ms-muted">till {date(x.until)}</div>}</td>
                    </tr>
                  ))}
                </tbody></table>
              </div>
            ))}
          </div>
        </Card>
      )}

      {v.handover && v.handover.care.length > 0 && (
        <Card title="Caring for your furniture">
          <div className="space-y-2">
            {v.handover.care.map((g) => (
              <details key={g.title} className="rounded-ms border border-ms-line px-3 py-2">
                <summary className="cursor-pointer font-semibold">{g.title}</summary>
                <ul className="mt-2 list-disc space-y-1 pl-5 text-sm">{g.tips.map((t) => <li key={t}>{t}</li>)}</ul>
              </details>
            ))}
          </div>
        </Card>
      )}

      {delivered && <Feedback v={v} token={token} onDone={load} />}
      {delivered && v.damage.open && <Damage token={token} until={v.damage.open_until} onDone={load} />}
      {v.service && (v.service.can_ask || v.service.tickets.length > 0) && <Help s={v.service} v={v} token={token} onDone={load} />}

      <Card title="Questions?">
        <div className="space-y-1 text-sm">
          {v.salesperson && <div>{v.salesperson.name}{v.salesperson.phone && <> · <a className="underline" href={tel(v.salesperson.phone)}>{v.salesperson.phone}</a></>}</div>}
          {v.company.phone && <div>Office · {v.company.phone}</div>}
          {v.company.email && <div>{v.company.email}</div>}
        </div>
      </Card>
      <p className="text-center text-xs text-ms-muted">{v.company.name}{v.brand.instagram && ` · ${v.brand.instagram}`}</p>
    </main>
  );
}

function Row({ k, v }: { k: string; v: string }) {
  return <div className="flex justify-between"><span className="text-ms-muted">{k}</span><span>{v}</span></div>;
}

function Feedback({ v, token, onDone }: { v: View; token: string; onDone: () => void }) {
  const [rating, setRating] = useState(0);
  const [comment, setComment] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState('');
  if (v.feedback) {
    return (
      <Card title="Your rating">
        <p className="text-sm">{'★'.repeat(v.feedback.rating)}{'☆'.repeat(5 - v.feedback.rating)} · thank you{v.feedback.body && `: “${v.feedback.body}”`}</p>
        {v.feedback.rating >= 4 && v.review_url && (
          <p className="mt-2 text-sm">Would you share it on Google? <a className="font-semibold underline" href={v.review_url} target="_blank" rel="noopener noreferrer">Write a review</a></p>
        )}
      </Card>
    );
  }
  return (
    <Card title="How did we do?">
      <div className="flex gap-1 text-3xl" role="radiogroup" aria-label="Rating">
        {[1, 2, 3, 4, 5].map((n) => (
          <button key={n} type="button" aria-label={`${n} of 5`} onClick={() => setRating(n)}
            className={n <= rating ? 'text-[var(--ms-accent)]' : 'text-ms-line'}>★</button>
        ))}
      </div>
      <textarea className="mt-3 w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" rows={3} value={comment}
        onChange={(e) => setComment(e.target.value)} placeholder="Anything you'd like to tell us (optional)" />
      {msg && <div className="mt-2"><Notice tone="warn">{msg}</Notice></div>}
      <Button className="mt-2" disabled={busy || !rating} onClick={async () => {
        setBusy(true); setMsg('');
        const r = await linkPost(token, { action: 'feedback', rating: String(rating), comment });
        setBusy(false);
        if (r.error) setMsg(r.error); else onDone();
      }}>Send rating</Button>
    </Card>
  );
}

function Damage({ token, until, onDone }: { token: string; until: string | null; onDone: () => void }) {
  const [note, setNote] = useState('');
  const [files, setFiles] = useState<File[]>([]);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'warn'; text: string } | null>(null);
  return (
    <Card title="Anything damaged in transport?">
      <p className="mb-2 text-sm text-ms-muted">
        Tell us with photos or a short unboxing video{until && ` before ${new Date(until).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })}`}, and we will fix it.
      </p>
      <textarea className="w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" rows={3} value={note}
        onChange={(e) => setNote(e.target.value)} placeholder="What is damaged?" />
      <label className="mt-2 block cursor-pointer text-sm underline">
        <input type="file" accept="image/*,video/mp4,video/quicktime" multiple className="hidden" onChange={(e) => setFiles(Array.from(e.target.files || []))} />
        {files.length ? `${count(files.length, 'file', 'files')} chosen` : 'Add photos or a video'}
      </label>
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Button className="mt-2" variant="ghost" disabled={busy || !note.trim()} onClick={async () => {
        setBusy(true); setMsg(null);
        const r = await linkPost(token, { action: 'damage', note });
        if (r.error) { setBusy(false); setMsg({ tone: 'warn', text: r.error }); return; }
        for (const f of files) {
          const e = await linkUpload(token, 'damage', f, r.report_id);
          if (e) { setBusy(false); setMsg({ tone: 'warn', text: e }); return; }
        }
        setBusy(false); setNote(''); setFiles([]);
        setMsg({ tone: 'ok', text: 'Thank you. We have your report and will call you.' });
        onDone();
      }}>Send report</Button>
    </Card>
  );
}

// What the customer sees for each request, in plain words.
function ticketStep(t: Ticket): string {
  if (t.status === 'resolved') return `Done on ${date(t.resolved_at)}${t.resolution ? `: ${t.resolution}` : ''}`;
  if (t.charge_status === 'quoted') return 'This repair is not covered by warranty. Please see the charge below.';
  if (t.visit_on) return `Our team will visit on ${dayLabel(t.visit_on)}${t.visit_slot ? ` (${SLOT[t.visit_slot].toLowerCase()})` : ''}.`;
  if (t.status === 'cover_check') return 'We are checking your photos against the warranty.';
  if (t.cover === 'covered' || t.cover === 'goodwill') return 'Covered at no cost. We will call you to fix a time.';
  return 'We have your request and will call you soon.';
}

function Help({ s, v, token, onDone }: { s: Service; v: View; token: string; onDone: () => void }) {
  const [open, setOpen] = useState(false);
  const [note, setNote] = useState('');
  const [kind, setKind] = useState('defect');
  const [line, setLine] = useState('');
  const [files, setFiles] = useState<File[]>([]);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'warn'; text: string } | null>(null);
  const answer = async (t: Ticket, action: 'accept_charge' | 'decline_charge') => {
    setBusy(true); setMsg(null);
    const r = await linkPost(token, { action, ticket_id: t.id });
    setBusy(false);
    if (r.error) setMsg({ tone: 'warn', text: r.error }); else onDone();
  };
  return (
    <Card title="Need help?">
      {s.tickets.length > 0 && (
        <ul className="mb-3 space-y-3">
          {s.tickets.map((t) => (
            <li key={t.id} className="rounded-ms border border-ms-line p-3 text-sm">
              <div className="flex justify-between gap-2"><span className="font-semibold">{t.title}</span><span className="text-xs text-ms-muted">{t.number}</span></div>
              <p className="mt-1">{ticketStep(t)}</p>
              {t.charge_lines && t.charge_lines.length > 0 && (
                <div className="mt-2 space-y-1">
                  {t.charge_lines.map((l, i) => <Row key={i} k={`${l.description}${Number(l.qty) !== 1 ? ` × ${Number(l.qty)}` : ''}`} v={rs(l.amount)} />)}
                  <div className="flex justify-between border-t border-ms-line pt-1 font-semibold"><span>Total, including GST</span><span>{rs(t.charge_total)}</span></div>
                  {t.charge_status === 'quoted' && (
                    <div className="flex gap-2 pt-2">
                      <Button size="sm" disabled={busy} onClick={() => answer(t, 'accept_charge')}>Yes, go ahead</Button>
                      <Button size="sm" variant="ghost" disabled={busy} onClick={() => answer(t, 'decline_charge')}>No, thank you</Button>
                    </div>
                  )}
                  {t.charge_status === 'accepted' && Number(t.paid) < Number(t.charge_total) && v.money.upi && (
                    <p className="pt-1 text-xs text-ms-muted">You accepted. Pay {rs(Number(t.charge_total) - Number(t.paid))} by UPI to {v.money.upi} or to our team at the visit.</p>
                  )}
                  {t.charge_status === 'paid' && <p className="pt-1 text-xs text-ms-ok">Paid. Thank you.</p>}
                  {t.charge_status === 'declined' && <p className="pt-1 text-xs text-ms-muted">You said no to this charge. Call us if you change your mind.</p>}
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      {s.can_ask && !open && (
        <>
          <p className="text-sm text-ms-muted">Something not right, or need care or re-cushioning? Tell us and we will call you.</p>
          <Button className="mt-2" variant="ghost" onClick={() => { setOpen(true); setMsg(null); }}>Ask for help</Button>
        </>
      )}
      {s.can_ask && open && (
        <div className="space-y-2">
          <select className="w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" value={kind} onChange={(e) => setKind(e.target.value)}>
            <option value="defect">Something is broken or not working</option>
            <option value="wear">Wear and tear (fading, worn rope or fabric)</option>
            <option value="care">Cleaning, care or re-cushioning</option>
            <option value="other">Something else</option>
          </select>
          {s.pieces.length > 1 && (
            <select className="w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" value={line} onChange={(e) => setLine(e.target.value)}>
              <option value="">Which piece? (optional)</option>
              {s.pieces.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
            </select>
          )}
          <textarea className="w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" rows={3} value={note}
            onChange={(e) => setNote(e.target.value)} placeholder="What is wrong?" />
          <label className="block cursor-pointer text-sm underline">
            <input type="file" accept="image/*,video/mp4,video/quicktime" multiple className="hidden" onChange={(e) => setFiles(Array.from(e.target.files || []))} />
            {files.length ? `${count(files.length, 'file', 'files')} chosen` : 'Add photos or a video'}
          </label>
          <div className="flex gap-2">
            <Button disabled={busy || !note.trim()} onClick={async () => {
              setBusy(true); setMsg(null);
              const r = await linkPost(token, { action: 'help', note, kind, line_id: line || (s.pieces.length === 1 ? s.pieces[0].id : '') });
              if (r.error) { setBusy(false); setMsg({ tone: 'warn', text: r.error }); return; }
              for (const f of files) {
                const e = await linkUpload(token, 'help', f, String(r.ticket_id));
                if (e) { setBusy(false); setMsg({ tone: 'warn', text: e }); return; }
              }
              setBusy(false); setNote(''); setFiles([]); setOpen(false);
              setMsg({ tone: 'ok', text: `Thank you. Your request ${r.number || ''} is with us and we will call you.` });
              onDone();
            }}>Send</Button>
            <Button variant="ghost" onClick={() => setOpen(false)}>Cancel</Button>
          </div>
        </div>
      )}
      {msg && <div className="mt-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </Card>
  );
}
