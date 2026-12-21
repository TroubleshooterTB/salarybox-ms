'use client';

// The vendor's page, opened from the link we send on WhatsApp or email. No login: the link itself is the key, and it
// shows only this one purchase order or challan. The vendor confirms the date or asks for a new one, says how outside
// work is going, and uploads their invoice or photos.

import { useParams } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import { Badge, Button, Card, Field, Input, Notice } from '@ms/ui/components';

interface Line { description: string; vendor_code?: string | null; shade?: string | null; note?: string | null; kind?: string; qty: number; unit: string | null; rate: number | null; due_date?: string | null; received?: number; back?: number }
interface View {
  kind: 'purchase_order' | 'job_work_challan'; number: string | null; status: string; order_date?: string; challan_date?: string;
  due_date: string | null; vendor_name: string; process?: string; confirmed_date?: string | null; proposed_date?: string | null;
  vendor_status?: string | null; vendor_note?: string | null; deliver_to?: string | null; deliver_address?: string | null;
  return_to?: string | null; return_address?: string | null; lines: Line[]; total?: number | null;
  company: { name: string; phone?: string | null; email?: string | null };
  files: { filename: string; label: string; at: string }[]; history: { action: string; body: string; at: string }[];
}

const fmt = (d?: string | null) => (d ? new Date(d.length === 10 ? d + 'T00:00:00' : d).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) : '—');
const fmtTime = (d: string) => new Date(d).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });
const num = (n: number) => Number(n).toLocaleString('en-IN', { maximumFractionDigits: 3 });
const today = () => new Date().toISOString().slice(0, 10);
const STEPS: { key: string; label: string }[] = [
  { key: 'received', label: 'We have received it' }, { key: 'in_progress', label: 'Work going on' }, { key: 'ready', label: 'Ready to collect' },
];

export default function VendorLinkPage() {
  const { token } = useParams<{ token: string }>();
  const [v, setV] = useState<View | null>(null);
  const [state, setState] = useState<'loading' | 'ok' | 'gone' | 'error'>('loading');
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [mode, setMode] = useState<'none' | 'propose'>('none');
  const [date, setDate] = useState('');
  const [note, setNote] = useState('');

  const load = useCallback(async () => {
    const r = await fetch(`/api/vendor/${token}`, { cache: 'no-store' });
    if (r.status === 404) { setState('gone'); return; }
    if (!r.ok) { setState('error'); return; }
    setV(await r.json());
    setState('ok');
  }, [token]);
  useEffect(() => { load(); }, [load]);

  const act = async (body: Record<string, unknown>, done: string) => {
    setBusy(true); setMsg(null);
    const r = await fetch(`/api/vendor/${token}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(body) });
    const j = await r.json().catch(() => ({}));
    setBusy(false);
    if (!r.ok) { setMsg({ tone: 'bad', text: j.error || 'Something went wrong. Please try again.' }); return false; }
    setMsg({ tone: 'ok', text: done }); setMode('none'); setNote(''); setDate('');
    load(); return true;
  };

  if (state === 'loading') return <Shell><p className="text-sm text-ms-muted">Loading…</p></Shell>;
  if (state === 'gone') return <Shell><Notice>This link has expired or the work is finished. If you need anything, please call us.</Notice></Shell>;
  if (state === 'error' || !v) return <Shell><Notice tone="bad">The page could not load. Please try again in a minute.</Notice></Shell>;

  const isPo = v.kind === 'purchase_order';
  const agreed = isPo ? v.confirmed_date : null;

  return (
    <Shell company={v.company}>
      <div className="mb-4">
        <div className="text-xs font-semibold uppercase tracking-wider text-ms-muted">{isPo ? 'Purchase order' : `Outside work · ${v.process}`}</div>
        <h1 className="text-2xl font-extrabold tracking-tight">{v.number}</h1>
        <div className="text-sm text-ms-muted">For {v.vendor_name} · from {v.company.name}</div>
      </div>
      {msg && <div className="mb-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}

      <Card title={isPo ? 'Delivery date' : 'Ready date'} className="mb-4">
        <div className="mb-3 text-sm">
          <div>We need it by <b>{fmt(v.due_date)}</b>.</div>
          {agreed && !v.proposed_date && <div className="mt-1 text-ms-ok">You confirmed {fmt(agreed)}. Thank you.</div>}
          {v.proposed_date && <div className="mt-1">You asked for <b>{fmt(v.proposed_date)}</b>{v.vendor_note ? ` (“${v.vendor_note}”)` : ''}. We will call you if this is a problem.</div>}
        </div>
        {mode === 'propose' ? (
          <div className="space-y-3">
            <Field label="New date"><Input type="date" min={today()} value={date} onChange={(e) => setDate(e.target.value)} className="text-lg" /></Field>
            <Field label="Why the date changes"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Powder arriving late" /></Field>
            <div className="flex gap-2">
              <Button onClick={() => act({ action: 'propose', date, note }, 'Thank you. We have your new date.')} disabled={busy || !date || !note.trim()}>Send new date</Button>
              <Button variant="ghost" onClick={() => setMode('none')}>Back</Button>
            </div>
          </div>
        ) : (
          <div className="flex flex-wrap gap-2">
            {v.due_date && <Button onClick={() => act({ action: 'confirm', date: v.due_date }, `Thank you. Confirmed for ${fmt(v.due_date)}.`)} disabled={busy}>Yes, {fmt(v.due_date)} is fine</Button>}
            <Button variant="ghost" onClick={() => setMode('propose')} disabled={busy}>Need another date</Button>
          </div>
        )}
      </Card>

      {!isPo && (
        <Card title="How is the work going?" className="mb-4">
          <div className="grid gap-2">
            {STEPS.map((s) => (
              <button key={s.key} disabled={busy} onClick={() => act({ action: 'progress', status: s.key, note }, 'Thank you. We have your update.')}
                className={`flex items-center justify-between rounded-ms border px-4 py-3 text-left text-base font-semibold ${v.vendor_status === s.key ? 'border-ms-accent bg-ms-bg' : 'border-ms-line bg-ms-surface active:bg-ms-bg'}`}>
                {s.label}{v.vendor_status === s.key && <Badge tone="accent">Now</Badge>}
              </button>
            ))}
          </div>
          <div className="mt-3"><Field label="Add a note (optional)"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. 4 frames done, 2 tomorrow" /></Field></div>
          <p className="mt-2 text-xs text-ms-muted">You can also add photos of the work below.</p>
        </Card>
      )}

      <Card title={isPo ? 'What to deliver' : 'What we sent you'} className="mb-4">
        <ul className="divide-y divide-ms-line">
          {v.lines.map((l, i) => (
            <li key={i} className="flex items-start justify-between gap-3 py-2 text-sm">
              <div className="min-w-0">
                <div className="font-semibold">{l.kind === 'material' ? 'Material: ' : ''}{l.description}</div>
                <div className="text-xs text-ms-muted">{[l.vendor_code ? 'your code ' + l.vendor_code : null, l.shade, l.note].filter(Boolean).join(' · ')}</div>
              </div>
              <div className="shrink-0 text-right">
                <div className="font-semibold">{l.kind === 'pieces' ? `${num(l.qty)} pcs` : `${num(l.qty)} ${l.unit || ''}`}</div>
                {isPo && Number(l.received) > 0 && <div className="text-xs text-ms-muted">{num(Number(l.received))} received</div>}
                {!isPo && Number(l.back) > 0 && <div className="text-xs text-ms-muted">{num(Number(l.back))} back</div>}
              </div>
            </li>
          ))}
        </ul>
        {(isPo ? v.deliver_to : v.return_to) && (
          <p className="mt-3 text-xs text-ms-muted">{isPo ? 'Deliver to' : 'Return to'}: {isPo ? v.deliver_to : v.return_to}{(isPo ? v.deliver_address : v.return_address) ? ', ' + (isPo ? v.deliver_address : v.return_address) : ''}</p>
        )}
      </Card>

      <Card title="Invoice and photos" className="mb-4">
        <div className="flex flex-wrap gap-2">
          <Upload token={token} kind="invoice" label="Upload invoice" onDone={() => { setMsg({ tone: 'ok', text: 'Thank you. Your invoice has reached our accounts team.' }); load(); }} onError={(t) => setMsg({ tone: 'bad', text: t })} />
          <Upload token={token} kind="photo" label="Add a photo" onDone={() => { setMsg({ tone: 'ok', text: 'Photo added. Thank you.' }); load(); }} onError={(t) => setMsg({ tone: 'bad', text: t })} />
        </div>
        <p className="mt-2 text-xs text-ms-muted">Photos or PDF, up to 15 MB each.</p>
        {v.files.length > 0 && (
          <ul className="mt-3 space-y-1 text-sm">{v.files.map((f, i) => <li key={i}>{f.label}: {f.filename} <span className="text-xs text-ms-muted">· {fmtTime(f.at)}</span></li>)}</ul>
        )}
      </Card>

      {v.history.length > 0 && (
        <Card title="Your updates" className="mb-4">
          <ul className="space-y-1 text-sm">{v.history.map((h, i) => <li key={i}>{h.body} <span className="text-xs text-ms-muted">· {fmtTime(h.at)}</span></li>)}</ul>
        </Card>
      )}
    </Shell>
  );
}

function Shell({ children, company }: { children: React.ReactNode; company?: View['company'] }) {
  return (
    <div className="mx-auto max-w-xl px-4 py-6">
      <div className="mb-5 flex items-center gap-2 border-b border-ms-line pb-3">
        <img src="/icons/ms_icon.svg" alt="" className="h-7 w-7" />
        <span className="text-sm font-bold">{company?.name || 'Minimal Stroke Studio'}</span>
      </div>
      {children}
      {company && (company.phone || company.email) && (
        <p className="mt-6 text-center text-xs text-ms-muted">Questions? {[company.phone, company.email].filter(Boolean).join(' · ')}</p>
      )}
      <p className="mt-2 text-center text-[11px] text-ms-muted">This page is only for you. Please do not forward the link.</p>
    </div>
  );
}

function Upload({ token, kind, label, onDone, onError }: { token: string; kind: 'invoice' | 'photo'; label: string; onDone: () => void; onError: (t: string) => void }) {
  const ref = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const pick = async (file: File | undefined) => {
    if (!file) return;
    setBusy(true);
    try {
      const b = await fetch(`/api/vendor/${token}`, { method: 'POST', headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ action: 'file_begin', kind, filename: file.name, mime: file.type, size: file.size }) });
      const bj = await b.json().catch(() => ({}));
      if (!b.ok) { onError(bj.error || 'Upload could not start.'); return; }
      const put = await fetch(bj.signedUrl, { method: 'PUT', headers: { 'content-type': file.type, 'x-upsert': 'false' }, body: file });
      if (!put.ok) { onError('Upload failed. Please try again.'); return; }
      const d = await fetch(`/api/vendor/${token}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ action: 'file_done', id: bj.id }) });
      const dj = await d.json().catch(() => ({}));
      if (!d.ok) { onError(dj.error || 'Upload failed. Please try again.'); return; }
      onDone();
    } finally {
      setBusy(false);
      if (ref.current) ref.current.value = '';
    }
  };
  return (
    <>
      <input ref={ref} type="file" accept={kind === 'invoice' ? 'image/*,application/pdf' : 'image/*'} className="hidden" onChange={(e) => pick(e.target.files?.[0])} />
      <Button variant={kind === 'invoice' ? 'primary' : 'ghost'} onClick={() => ref.current?.click()} disabled={busy}>{busy ? 'Uploading…' : label}</Button>
    </>
  );
}
