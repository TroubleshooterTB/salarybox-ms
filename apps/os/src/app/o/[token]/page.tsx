'use client';

// A candidate's job offer: read it, then accept or decline by typing their full name.
import { use, useEffect, useState } from 'react';

interface Offer { name: string; title: string; ctc: number; joining_date: string; terms: string | null; status: string; answered_name: string | null; answered_at: string | null; company: string | null }

export default function OfferPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = use(params);
  const [o, setO] = useState<Offer | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [name, setName] = useState('');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);

  const load = () => fetch(`/api/offer/${token}`).then(async (r) => { const j = await r.json(); if (r.ok) setO(j); else setErr(j.error || 'This link has expired.'); }).catch(() => setErr('Could not open the offer. Please try again.'));
  useEffect(() => { load(); }, [token]); // eslint-disable-line react-hooks/exhaustive-deps

  const answer = async (accept: boolean) => {
    if (!accept && !confirm('Decline this offer?')) return;
    setBusy(true); setErr(null);
    const r = await fetch(`/api/offer/${token}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ accept, name, note }) }).catch(() => null);
    setBusy(false);
    if (!r?.ok) { setErr((await r?.json().catch(() => null))?.error || 'Could not save. Please try again.'); return; }
    load();
  };

  if (err && !o) return <main className="mx-auto max-w-lg px-5 py-16"><p className="text-xs uppercase tracking-wider text-ms-muted">Minimal Stroke</p><h1 className="mt-2 text-2xl font-bold">{err}</h1><p className="mt-3 text-ms-muted">Please ask HR for a new link.</p></main>;
  if (!o) return <main className="mx-auto max-w-lg px-5 py-16 text-ms-muted">Loading…</main>;
  const fmt = (d: string) => new Date(d).toLocaleDateString('en-IN', { day: 'numeric', month: 'long', year: 'numeric' });

  return (
    <main className="mx-auto max-w-lg px-5 py-12">
      <p className="text-xs uppercase tracking-wider text-ms-muted">{o.company || 'Minimal Stroke Studio Pvt. Ltd.'}</p>
      <h1 className="mt-2 text-2xl font-bold">Dear {o.name},</h1>
      <p className="mt-3">We are happy to offer you the role of <b>{o.title}</b>.</p>
      <div className="mt-5 rounded-md border border-ms-line bg-ms-surface p-4 text-sm">
        <p className="flex justify-between py-1"><span className="text-ms-muted">Yearly salary (CTC)</span><b>₹{Number(o.ctc).toLocaleString('en-IN')}</b></p>
        <p className="flex justify-between py-1"><span className="text-ms-muted">Joining date</span><b>{fmt(o.joining_date)}</b></p>
        {o.terms && <p className="mt-2 whitespace-pre-line border-t border-ms-line pt-2">{o.terms}</p>}
      </div>
      {o.status === 'sent' ? (
        <div className="mt-6 space-y-3">
          <label className="block text-sm">Type your full name to answer<input className="mt-1 w-full rounded-md border border-ms-line bg-ms-surface px-3 py-2" value={name} onChange={(e) => setName(e.target.value)} /></label>
          <label className="block text-sm">Anything to tell us (optional)<textarea className="mt-1 w-full rounded-md border border-ms-line bg-ms-surface px-3 py-2" rows={2} value={note} onChange={(e) => setNote(e.target.value)} /></label>
          {err && <p className="text-sm text-ms-bad">{err}</p>}
          <div className="flex gap-3">
            <button disabled={busy} onClick={() => answer(true)} className="rounded-md bg-ms-ink px-5 py-3 font-semibold text-white">I accept</button>
            <button disabled={busy} onClick={() => answer(false)} className="rounded-md border border-ms-line px-5 py-3">Decline</button>
          </div>
        </div>
      ) : (
        <p className="mt-6 rounded-md bg-ms-surface-2 p-4 text-sm">
          {o.status === 'accepted' ? `Accepted by ${o.answered_name}` : `Declined by ${o.answered_name}`}{o.answered_at ? ` on ${fmt(o.answered_at)}` : ''}. {o.status === 'accepted' ? 'We look forward to having you with us. HR will call you about your first day.' : 'Thank you for letting us know.'}
        </p>
      )}
    </main>
  );
}
