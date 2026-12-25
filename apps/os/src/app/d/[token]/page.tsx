'use client';

// A project presentation our salesperson sent to the client, opened with no login. The client pages through the
// slides (or plays them full screen), then picks one option for each area and sends the choice with their name.
// Opening it tells the salesperson (first time, then every third visit); sending the picks alerts them at once.
import { useParams } from 'next/navigation';
import { useEffect, useMemo, useState } from 'react';
import { Play } from 'lucide-react';
import { Button, Card, Notice } from '@ms/ui/components';
import { type Deck, buildSlides, optionPieces, optionTotal } from '@/lib/presentation';
import { SlideCanvas, SlideView } from '@/components/presentation/Slides';
import { Player } from '@/components/presentation/Player';

const rs = (n: number) => '₹' + Math.round(n || 0).toLocaleString('en-IN');

export default function DeckLinkPage() {
  const { token } = useParams<{ token: string }>();
  const [d, setD] = useState<Deck | null>(null);
  const [urls, setUrls] = useState<Record<string, string>>({});
  const [err, setErr] = useState('');
  const [play, setPlay] = useState(false);
  const [picks, setPicks] = useState<Record<string, string>>({});
  const [name, setName] = useState('');
  const [note, setNote] = useState('');
  const [sent, setSent] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    fetch(`/api/deck/${token}?seen=1`).then(async (r) => {
      const j = await r.json().catch(() => ({}));
      if (!r.ok) { setErr(j.error || 'This link has expired. Please ask us for a new one.'); return; }
      setD(j.deck); setUrls(j.urls || {});
      if (j.deck?.picks?.picks) { setPicks(j.deck.picks.picks); setName(j.deck.picks.name || ''); }
    }).catch(() => setErr('Could not open the presentation. Please check your internet and try again.'));
  }, [token]);
  const url = (p: string | null | undefined) => (p ? urls[p] : undefined);
  const slides = useMemo(() => (d ? buildSlides(d) : []), [d]);

  const send = async () => {
    setBusy(true); setErr('');
    const r = await fetch(`/api/deck/${token}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ picks, name, note }) });
    const j = await r.json().catch(() => ({}));
    setBusy(false);
    if (!r.ok) { setErr(j.error || 'Something went wrong. Please try again.'); return; }
    setSent('Thank you. We have your choices and will send the quotation shortly.');
  };

  if (err && !d) return <div className="mx-auto max-w-lg p-6"><Notice tone="warn">{err}</Notice></div>;
  if (!d) return <div className="p-6 text-sm text-ms-muted">Opening the presentation…</div>;
  if (play) return <Player d={d} url={url} onExit={() => setPlay(false)} />;
  const choosable = d.areas.filter((a) => a.options.filter((o) => o.items.length).length > 0);

  return (
    <div className="mx-auto max-w-5xl space-y-5 p-4 sm:p-6">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <p className="text-xs font-semibold uppercase tracking-[0.2em] text-ms-accent">{d.brand?.name || 'Minimal Stroke'}</p>
          <h1 className="text-2xl font-bold">{d.title}</h1>
          {d.subtitle && <p className="text-sm text-ms-muted">{d.subtitle}</p>}
        </div>
        <Button onClick={() => setPlay(true)}><Play size={16} className="mr-1 inline" />Watch full screen</Button>
      </div>
      <div className="space-y-4">
        {slides.map((s, k) => (
          <div key={k} className="overflow-hidden rounded-ms border border-ms-line shadow-sm">
            <SlideCanvas><SlideView d={d} slide={s} url={url} n={k + 1} total={slides.length} /></SlideCanvas>
          </div>
        ))}
      </div>
      {choosable.length > 0 && (
        <Card title="Choose for each area" subtitle="Pick the option you like for each space. You can change your mind later, just send again.">
          <div className="space-y-4">
            {choosable.map((a) => (
              <div key={a.id}>
                <p className="mb-2 flex items-center gap-2 font-semibold"><span className="h-3 w-3 rounded-full" style={{ background: a.color }} />{a.name}</p>
                <div className="grid gap-2 sm:grid-cols-3">
                  {a.options.filter((o) => o.items.length).map((o) => {
                    const on = picks[a.id!] === o.id;
                    return (
                      <button key={o.id} type="button" onClick={() => setPicks((p) => ({ ...p, [a.id!]: o.id! }))}
                        className={`rounded-ms border p-3 text-left text-sm ${on ? 'border-ms-accent bg-ms-accent-soft' : 'border-ms-line bg-ms-surface'}`}>
                        <span className="font-semibold">Option {o.label}{o.name ? ` · ${o.name}` : ''}</span>
                        <span className="block text-ms-muted">{optionPieces(o)} pieces{d.show_prices ? ` · ${rs(optionTotal(o))}` : ''}</span>
                      </button>
                    );
                  })}
                </div>
              </div>
            ))}
            <div className="grid gap-3 sm:grid-cols-2">
              <label className="text-sm">Your name
                <input className="mt-1 w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2" value={name} onChange={(e) => setName(e.target.value)} maxLength={100} />
              </label>
              <label className="text-sm">Anything to tell us (optional)
                <input className="mt-1 w-full rounded-ms border border-ms-line bg-ms-surface px-3 py-2" value={note} onChange={(e) => setNote(e.target.value)} maxLength={1000} />
              </label>
            </div>
            {err && <Notice tone="bad">{err}</Notice>}
            {sent ? <Notice tone="ok">{sent}</Notice> : (
              <Button onClick={send} disabled={busy || !name.trim() || !Object.keys(picks).length}>{busy ? 'Sending…' : 'Send my choices'}</Button>
            )}
          </div>
        </Card>
      )}
      {d.by?.name && (
        <p className="pb-6 text-center text-sm text-ms-muted">Questions? Call {d.by.name}{d.by.phone ? ` on ${d.by.phone}` : ''}.</p>
      )}
    </div>
  );
}
