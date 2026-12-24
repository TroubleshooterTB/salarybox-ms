'use client';

// What a customer opens from a link our salesperson sent, with no login: a designed catalogue to page through, one
// product, the salesperson's visiting card, or the page to approve the materials and drawings of their order.
// Opening it tells the salesperson (once, then every third visit); time on each catalogue page is counted.
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import { Button, Card, Notice } from '@ms/ui/components';
import { Qr } from '@/components/os/Qr';
import { type Dims, sizeText, stripSizes, topText } from '@/lib/quoteGuard';

interface By { name: string; phone: string | null; title: string | null }
interface Page { page_no: number; url: string | null; products: { name: string; mrp: number }[] }
interface Choice { slot: string; name: string | null; code: string | null; url: string | null }
interface Drawing { id: string; kind: string; version: number; status: string; url: string | null; file_name: string | null }
interface Approval {
  order: { number: string | null; customer: string | null; brand: string | null; materials_status: string; materials_approved_at: string | null };
  materials: { line: string; qty: number; sets: { qty: number; choices: Choice[] }[] }[];
  drawings: Drawing[];
}
interface SpecItem {
  name: string; description: string | null; spec: string | null; qty: number; dims: Dims | null; top_material: string | null;
  note: string | null; placement: string | null; url: string | null; sets: { qty: number; choices: { slot: string | null; name: string | null; code: string | null; url: string | null }[] }[];
}
interface QuoteSpec { quote: { number: string | null; customer: string | null; brand: string | null; approved: boolean }; items: SpecItem[] }
type View =
  | { kind: 'book'; by: By | null; data: { title: string; edition: string | null; brand: string | null; pdf_url: string | null; pages: Page[] } }
  | { kind: 'product'; by: By | null; data: { name: string; code: string | null; mrp: number; brand: string | null; url: string | null; dims: Record<string, unknown> | null } }
  | { kind: 'card'; by: By | null; data: { company: string; website: string | null; address: string | null } }
  | { kind: 'approval'; by: By | null; data: Approval }
  | { kind: 'quote'; by: By | null; data: QuoteSpec };

const rs = (n: number) => '₹' + Number(n || 0).toLocaleString('en-IN', { maximumFractionDigits: 0 });
const wa = (p: string | null | undefined, text?: string) => {
  if (!p) return undefined;
  let d = p.replace(/\D/g, ''); if (d.length === 10) d = '91' + d;
  return `https://wa.me/${d}${text ? '?text=' + encodeURIComponent(text) : ''}`;
};
const slotName = (s: string) => s.replace(/_(\d)$/, ' $1').replace(/_/g, ' ').replace(/^./, (c) => c.toUpperCase());

async function post(token: string, body: Record<string, unknown>) {
  const r = await fetch(`/api/share/${token}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  return r.ok ? j : { error: j.error || 'Something went wrong. Please try again.' };
}

export default function SharePage() {
  const { token } = useParams<{ token: string }>();
  const [v, setV] = useState<View | null>(null);
  const [err, setErr] = useState('');
  const load = useCallback(async () => {
    const r = await fetch(`/api/share/${token}`, { cache: 'no-store' });
    const j = await r.json().catch(() => ({}));
    if (!r.ok) setErr(j.error || 'This link could not be opened.'); else setV(j as View);
  }, [token]);
  useEffect(() => { load(); }, [load]);
  useEffect(() => { if (v && v.kind !== 'approval') post(token, { action: 'seen' }); }, [v, token]);

  if (err) return <main className="mx-auto max-w-lg p-6"><Notice tone="warn">{err}</Notice></main>;
  if (!v) return <main className="mx-auto max-w-lg p-6 text-sm text-ms-muted">Opening…</main>;
  return (
    <main className="mx-auto max-w-3xl p-4 pb-16">
      {v.kind === 'book' && <Book token={token} v={v.data} />}
      {v.kind === 'product' && <Product v={v.data} />}
      {v.kind === 'card' && <VisitingCard by={v.by} v={v.data} />}
      {v.kind === 'approval' && <ApprovalPage token={token} v={v.data} onDone={load} />}
      {v.kind === 'quote' && <QuoteSpecPage token={token} v={v.data} onDone={load} />}
      {v.by && v.kind !== 'card' && (
        <Card className="mt-6">
          <div className="flex items-center justify-between gap-3">
            <div>
              <p className="text-xs text-ms-muted">Your contact at Minimal Stroke</p>
              <p className="font-semibold">{v.by.name}</p>
              {v.by.title && <p className="text-sm text-ms-muted">{v.by.title}</p>}
            </div>
            {v.by.phone && <a href={wa(v.by.phone, 'Hello, I have a question.')} target="_blank" rel="noreferrer"><Button size="sm">WhatsApp</Button></a>}
          </div>
        </Card>
      )}
    </main>
  );
}

function Book({ token, v }: { token: string; v: Extract<View, { kind: 'book' }>['data'] }) {
  const [i, setI] = useState(0);
  const since = useRef(Date.now());
  const pages = v.pages;
  const go = (n: number) => {
    const p = pages[i];
    if (p) post(token, { action: 'seen', page: p.page_no, seconds: (Date.now() - since.current) / 1000 });
    since.current = Date.now();
    setI(Math.max(0, Math.min(pages.length - 1, n)));
  };
  const p = pages[i];
  return (
    <>
      <header className="mb-3">
        <p className="text-xs uppercase tracking-wide text-ms-muted">{v.brand}</p>
        <h1 className="text-xl font-bold">{v.title}{v.edition ? ` · ${v.edition}` : ''}</h1>
      </header>
      {pages.length === 0 ? (
        v.pdf_url ? <a href={v.pdf_url} target="_blank" rel="noreferrer"><Button>Open the catalogue (PDF)</Button></a> : <Notice>This catalogue has no pages yet.</Notice>
      ) : (
        <>
          <div className="overflow-hidden rounded-ms border border-ms-line bg-ms-surface">
            {p?.url ? <img src={p.url} alt={`Page ${p.page_no}`} className="block w-full" /> : <div className="p-16 text-center text-sm text-ms-muted">Page {p?.page_no}</div>}
          </div>
          {p && p.products.length > 0 && (
            <div className="mt-2 flex flex-wrap gap-2 text-sm">
              {p.products.map((x) => <span key={x.name} className="rounded-ms border border-ms-line px-2 py-1">{x.name} · {rs(x.mrp)}</span>)}
            </div>
          )}
          <div className="mt-3 flex items-center justify-between">
            <Button variant="ghost" disabled={i === 0} onClick={() => go(i - 1)}>← Back</Button>
            <span className="text-sm text-ms-muted">Page {i + 1} of {pages.length}</span>
            <Button variant="ghost" disabled={i === pages.length - 1} onClick={() => go(i + 1)}>Next →</Button>
          </div>
          {v.pdf_url && <p className="mt-3 text-center text-sm"><a className="underline" href={v.pdf_url} target="_blank" rel="noreferrer">Download the full catalogue</a></p>}
        </>
      )}
    </>
  );
}

function Product({ v }: { v: Extract<View, { kind: 'product' }>['data'] }) {
  const dims = v.dims ? Object.entries(v.dims).filter(([, x]) => x !== null && x !== '').map(([k, x]) => `${k.toUpperCase()} ${x}`).join(' · ') : '';
  return (
    <Card>
      {v.url && <img src={v.url} alt={v.name} className="mb-3 w-full rounded-ms" />}
      <p className="text-xs uppercase tracking-wide text-ms-muted">{v.brand}</p>
      <h1 className="text-xl font-bold">{v.name}</h1>
      {dims && <p className="text-sm text-ms-muted">{dims}</p>}
      <p className="mt-2 text-lg font-semibold">{rs(v.mrp)} <span className="text-sm font-normal text-ms-muted">MRP, including GST</span></p>
    </Card>
  );
}

function VisitingCard({ by, v }: { by: By | null; v: Extract<View, { kind: 'card' }>['data'] }) {
  const link = wa(by?.phone, 'Hello, I got your card.');
  return (
    <Card>
      <p className="text-xs uppercase tracking-wide text-ms-muted">{v.company}</p>
      <h1 className="mt-1 text-2xl font-bold">{by?.name}</h1>
      {by?.title && <p className="text-ms-muted">{by.title}</p>}
      <div className="mt-4 flex items-center gap-4">
        {link && <Qr value={link} size={120} />}
        <div className="space-y-1 text-sm">
          {by?.phone && <p><a className="underline" href={`tel:${by.phone}`}>{by.phone}</a></p>}
          {v.website && <p>{v.website}</p>}
          {v.address && <p className="text-ms-muted">{v.address}</p>}
        </div>
      </div>
      {link && <a href={link} target="_blank" rel="noreferrer"><Button className="mt-4 w-full">Chat on WhatsApp</Button></a>}
    </Card>
  );
}

function ApprovalPage({ token, v, onDone }: { token: string; v: Approval; onDone: () => void }) {
  const [name, setName] = useState('');
  const [note, setNote] = useState('');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const answer = async (what: 'materials' | 'drawing', approve: boolean, id?: string) => {
    setBusy(true); setMsg(null);
    const r = await post(token, { action: 'answer', what, id, approve, name, note });
    setBusy(false);
    if (r.error) { setMsg({ tone: 'bad', text: r.error }); return; }
    setMsg({ tone: 'ok', text: r.result === 'already' ? 'This was already answered. Thank you.' : approve ? 'Thank you. Your approval is recorded.' : 'Thank you. We will make the changes and send it again.' });
    setNote('');
    onDone();
  };
  const waiting = v.drawings.filter((d) => d.status === 'sent');
  return (
    <>
      <header className="mb-4">
        <p className="text-xs uppercase tracking-wide text-ms-muted">{v.order.brand}</p>
        <h1 className="text-xl font-bold">Please check and approve</h1>
        <p className="text-sm text-ms-muted">Order {v.order.number}{v.order.customer ? ` · ${v.order.customer}` : ''}</p>
      </header>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <Card title="Your materials">
        {v.materials.length === 0 ? <p className="text-sm text-ms-muted">No materials to choose on this order.</p> : v.materials.map((m) => (
          <div key={m.line} className="mb-4 border-b border-ms-line pb-3 last:border-0">
            <p className="font-semibold">{m.line} <span className="font-normal text-ms-muted">× {m.qty}</span></p>
            {m.sets.map((s, k) => (
              <div key={k} className="mt-2">
                {m.sets.length > 1 && <p className="text-xs text-ms-muted">Finish choice {k + 1} — {s.qty} piece{s.qty === 1 ? '' : 's'}</p>}
                <div className="mt-1 grid grid-cols-2 gap-2 sm:grid-cols-3">
                  {s.choices.map((c) => (
                    <div key={c.slot} className="flex items-center gap-2 rounded-ms border border-ms-line p-2">
                      {c.url ? <img src={c.url} alt="" className="h-10 w-10 rounded-full object-cover" /> : <span className="h-10 w-10 rounded-full bg-ms-surface-2" />}
                      <div className="text-xs"><p className="text-ms-muted">{slotName(c.slot)}</p><p className="font-medium">{c.name || '—'}{c.code ? ` (${c.code})` : ''}</p></div>
                    </div>
                  ))}
                </div>
              </div>
            ))}
          </div>
        ))}
        {v.order.materials_status === 'approved' ? <Notice tone="ok">You approved the materials. Thank you.</Notice> : v.materials.length > 0 && (
          <div className="flex gap-2">
            <Button disabled={busy} onClick={() => answer('materials', true)}>I approve these materials</Button>
            <Button variant="ghost" disabled={busy} onClick={() => answer('materials', false)}>Ask for changes</Button>
          </div>
        )}
      </Card>
      {v.drawings.length > 0 && (
        <Card title="Drawings" className="mt-4">
          {v.drawings.map((d) => (
            <div key={d.id} className="mb-3 flex items-center justify-between gap-3 border-b border-ms-line pb-3 last:border-0">
              <div>
                <p className="font-medium">{d.kind === 'render' ? '3D picture' : 'Drawing'} · version {d.version}</p>
                {d.url && <a className="text-sm underline" href={d.url} target="_blank" rel="noreferrer">Open {d.file_name || 'the file'}</a>}
              </div>
              {d.status === 'sent' ? (
                <div className="flex gap-2">
                  <Button size="sm" disabled={busy} onClick={() => answer('drawing', true, d.id)}>Approve</Button>
                  <Button size="sm" variant="ghost" disabled={busy} onClick={() => answer('drawing', false, d.id)}>Changes</Button>
                </div>
              ) : <span className="text-sm text-ms-muted">{d.status === 'approved' ? 'Approved' : 'Changes asked'}</span>}
            </div>
          ))}
        </Card>
      )}
      {(v.order.materials_status !== 'approved' || waiting.length > 0) && (
        <Card className="mt-4">
          <label className="mb-2 block text-sm">Your name (as a signature)
            <input className="mt-1 w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2" value={name} onChange={(e) => setName(e.target.value)} />
          </label>
          <label className="block text-sm">What should we change? (only if you ask for changes)
            <textarea className="mt-1 w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2" rows={3} value={note} onChange={(e) => setNote(e.target.value)} />
          </label>
          <p className="mt-2 text-xs text-ms-muted">Fill in your name, then press Approve or Ask for changes above. Your answer is kept with your order.</p>
        </Card>
      )}
    </>
  );
}

/** The customer checks what we will make: each item with its picture, its one final size and its finishes (no prices) */
function QuoteSpecPage({ token, v, onDone }: { token: string; v: QuoteSpec; onDone: () => void }) {
  const [name, setName] = useState('');
  const [note, setNote] = useState('');
  const [ask, setAsk] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const answer = async (approve: boolean) => {
    setBusy(true); setMsg(null);
    const r = await post(token, { action: 'answer', what: 'quote', approve, name, note });
    setBusy(false);
    if (r.error) { setMsg({ tone: 'bad', text: r.error }); return; }
    setMsg({ tone: 'ok', text: r.result === 'already' ? 'This was already approved. Thank you.' : approve ? 'Thank you. Your approval is recorded. We will make exactly this.' : 'Thank you. We will make the changes and send it to you again.' });
    onDone();
  };
  return (
    <>
      <header className="mb-4">
        <p className="text-xs uppercase tracking-wide text-ms-muted">{v.quote.brand}</p>
        <h1 className="text-xl font-bold">Please check the final sizes and details</h1>
        <p className="text-sm text-ms-muted">Quotation {v.quote.number}{v.quote.customer ? ` · ${v.quote.customer}` : ''}</p>
        <p className="mt-1 text-sm">This is exactly what we will make for you. Please check each size carefully.</p>
      </header>
      {msg && <div className="mb-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      <div className="space-y-3">
        {v.items.map((it, i) => {
          const size = sizeText(it.dims); const top = topText(it.dims, it.top_material); const spec = stripSizes(it.spec);
          return (
            <Card key={i}>
              <div className="flex gap-3">
                {it.url ? <img src={it.url} alt="" className="h-24 w-24 shrink-0 rounded-ms object-contain bg-ms-surface-2" /> : <div className="h-24 w-24 shrink-0 rounded-ms bg-ms-surface-2" />}
                <div className="min-w-0 flex-1">
                  <p className="font-semibold">{it.name} <span className="font-normal text-ms-muted">× {Number(it.qty)}</span></p>
                  {spec && <p className="mt-0.5 whitespace-pre-line text-xs text-ms-muted">{spec}</p>}
                  {size && <p className="mt-1.5 rounded-[8px] bg-ms-accent-soft px-2 py-1 text-sm font-bold">Size: {size}</p>}
                  {top && <p className="mt-1 text-sm font-semibold">{top}</p>}
                  {it.note && <p className="mt-1 text-sm">Your changes: {it.note}</p>}
                  {it.placement && <p className="text-xs text-ms-muted">For: {it.placement}</p>}
                </div>
              </div>
              {it.sets.map((s, k) => s.choices.length > 0 && (
                <div key={k} className="mt-2">
                  {it.sets.length > 1 && <p className="text-xs text-ms-muted">Finish choice {k + 1}: {Number(s.qty)} piece{Number(s.qty) === 1 ? '' : 's'}</p>}
                  <div className="mt-1 grid grid-cols-2 gap-2 sm:grid-cols-3">
                    {s.choices.map((c, j) => (
                      <div key={j} className="flex items-center gap-2 rounded-ms border border-ms-line p-2">
                        {c.url ? <img src={c.url} alt="" className="h-9 w-9 rounded-full object-cover" /> : <span className="h-9 w-9 rounded-full bg-ms-surface-2" />}
                        <div className="text-xs"><p className="text-ms-muted">{c.slot}</p><p className="font-medium">{c.name || '—'}{c.code ? ` (${c.code})` : ''}</p></div>
                      </div>
                    ))}
                  </div>
                </div>
              ))}
            </Card>
          );
        })}
      </div>
      {v.quote.approved ? <div className="mt-4"><Notice tone="ok">You approved these sizes and details. Thank you.</Notice></div> : (
        <Card className="mt-4">
          <label className="mb-2 block text-sm">Your name (as a signature)
            <input className="mt-1 w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2" value={name} onChange={(e) => setName(e.target.value)} />
          </label>
          {ask && (
            <label className="mb-2 block text-sm">What should we change?
              <textarea className="mt-1 w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2" rows={3} value={note} onChange={(e) => setNote(e.target.value)} />
            </label>
          )}
          <div className="flex flex-wrap gap-2">
            {!ask && <Button disabled={busy || !name.trim()} onClick={() => answer(true)}>I approve these sizes and details</Button>}
            {ask ? <Button disabled={busy || !name.trim() || !note.trim()} onClick={() => answer(false)}>Send my changes</Button>
              : <Button variant="ghost" disabled={busy} onClick={() => setAsk(true)}>Something is not right</Button>}
          </div>
          <p className="mt-2 text-xs text-ms-muted">Your answer is kept with your order. Prices are in the quotation we sent.</p>
        </Card>
      )}
    </>
  );
}
