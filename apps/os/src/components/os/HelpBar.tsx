'use client';

// On every workspace screen: "Ask the ERP" (plain-words answers from what you may see), "Report a problem"
// (note + optional screenshot to the Super Admin), the device check, and the training-copy banner.
import { useEffect, useState } from 'react';
import { usePathname } from 'next/navigation';
import { Button, Input, Notice } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { rpcError } from '@/lib/sales';
import { compressImage } from '@/lib/files';
import { WHATS_NEW } from '@/lib/whatsNew';
import { tourFor } from '@/lib/tours';
import { TOUR_EVENT } from '@/components/os/GuidedTour';

const TRAINING = process.env.NEXT_PUBLIC_TRAINING_MODE === '1';
const TRAINING_URL = process.env.NEXT_PUBLIC_TRAINING_URL || '';

function deviceLabel(ua: string) {
  const os = /Android/i.test(ua) ? 'Android' : /iPhone|iPad/i.test(ua) ? 'iPhone/iPad' : /Windows/i.test(ua) ? 'Windows' : /Mac OS/i.test(ua) ? 'Mac' : /Linux/i.test(ua) ? 'Linux' : 'Device';
  const br = /Edg\//.test(ua) ? 'Edge' : /Chrome\//.test(ua) ? 'Chrome' : /Safari\//.test(ua) ? 'Safari' : /Firefox\//.test(ua) ? 'Firefox' : '';
  return [os, br].filter(Boolean).join(' · ');
}

/** Registers this browser as a device. Returns 'ok', or 'pending' / 'blocked' when approved devices are required. */
export function useDeviceCheck(enabled: boolean): 'ok' | 'pending' | 'blocked' {
  const [state, setState] = useState<'ok' | 'pending' | 'blocked'>('ok');
  useEffect(() => {
    if (!enabled) return;
    let id = localStorage.getItem('ms-os-device');
    if (!id) { id = crypto.randomUUID() + crypto.randomUUID().slice(0, 8); localStorage.setItem('ms-os-device', id); }
    const ua = navigator.userAgent;
    supabase.rpc('os_device_checkin', { p_device: id, p_label: deviceLabel(ua), p_agent: ua.slice(0, 300) }).then(({ data, error }) => {
      if (error || !data) return;   // tables not there yet, or offline: never lock people out on an error
      const d = data as { status: string; required: boolean };
      setState(d.required && d.status !== 'approved' ? (d.status === 'blocked' ? 'blocked' : 'pending') : 'ok');
    });
  }, [enabled]);
  return state;
}

export function TrainingBanner() {
  if (!TRAINING) return null;
  return <div className="sticky top-0 z-50 bg-ms-warn px-4 py-1.5 text-center text-xs font-extrabold uppercase tracking-widest text-white print:hidden">Training copy · practice data only · nothing here is real</div>;
}
export const trainingUrl = TRAINING ? '' : TRAINING_URL;

export default function HelpBar() {
  const pathname = usePathname();
  const [open, setOpen] = useState<'ask' | 'report' | 'new' | 'alerts' | null>(null);
  const [alerts, setAlerts] = useState<{ id: number; title: string; body: string | null; link: string | null; urgent: boolean; created_at: string; read_at: string | null }[]>([]);
  const loadAlerts = () => { supabase.from('my_alerts').select('*').limit(30).then(({ data, error }) => { if (!error) setAlerts(data || []); }); };
  useEffect(() => { loadAlerts(); const t = setInterval(loadAlerts, 60000); return () => clearInterval(t); }, []);
  const unread = alerts.filter((a) => !a.read_at).length;
  const [seen, setSeen] = useState<string>('x');
  const [videos, setVideos] = useState<Record<string, { title?: string; url: string }>>({});
  useEffect(() => {
    setSeen(localStorage.getItem('ms-os-news-seen') || '');
    supabase.from('os_settings').select('value').eq('key', 'help.videos').maybeSingle().then(({ data }) => setVideos((data?.value as typeof videos) || {}));
  }, []);
  const unseen = WHATS_NEW.length > 0 && seen !== WHATS_NEW[0].id;
  const video = Object.keys(videos).filter((k) => pathname === k || pathname.startsWith(k + '/')).sort((a, b) => b.length - a.length)[0];
  const [q, setQ] = useState('');
  const [answer, setAnswer] = useState<{ q: string; a: string }[]>([]);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState('');
  const [shot, setShot] = useState<File | null>(null);
  const [msg, setMsg] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);

  const ask = async () => {
    if (!q.trim() || busy) return;
    setBusy(true); setMsg(null);
    try {
      const { data: s } = await supabase.auth.getSession();
      const r = await fetch('/api/os/ask', { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${s.session?.access_token || ''}` }, body: JSON.stringify({ question: q }) });
      const j = await r.json();
      if (!r.ok) setMsg({ tone: 'bad', text: j.error || 'Could not answer' });
      else { setAnswer([{ q, a: j.answer }, ...answer].slice(0, 5)); setQ(''); }
    } catch { setMsg({ tone: 'bad', text: 'No connection. Try again.' }); }
    setBusy(false);
  };
  const report = async () => {
    setBusy(true); setMsg(null);
    try {
      let path: string | null = null;
      if (shot) {
        const { data: u } = await supabase.auth.getUser();
        const f = shot.type.startsWith('image/') ? await compressImage(shot) : shot;
        path = `problems/${u.user?.id}/${crypto.randomUUID()}-${f.name.replace(/[^a-zA-Z0-9._-]/g, '_').slice(-60)}`;
        const up = await supabase.storage.from('os-files').upload(path, f, { contentType: f.type || undefined });
        if (up.error) throw up.error;
      }
      const { error } = await supabase.rpc('os_problem_report', { p_page: pathname, p_note: note, p_screenshot: path, p_device: deviceLabel(navigator.userAgent) });
      if (error) throw error;
      setMsg({ tone: 'ok', text: 'Thank you. The Super Admin has it and you will hear back here in your alerts.' }); setNote(''); setShot(null);
    } catch (e) { setMsg({ tone: 'bad', text: rpcError(e as { message?: string }) }); }
    setBusy(false);
  };

  return (
    <div data-tour="help" className="fixed bottom-4 right-4 z-40 flex flex-col items-end gap-2 print:hidden">
      {open && (
        <div className="w-[min(92vw,380px)] rounded-ms border border-ms-line bg-ms-surface p-4 shadow-xl">
          <div className="mb-2 flex items-center justify-between">
            <div className="text-sm font-extrabold">{open === 'ask' ? 'Help' : open === 'new' ? "What's new" : open === 'alerts' ? 'Alerts' : 'Report a problem'}</div>
            <button className="text-ms-muted" onClick={() => { setOpen(null); setMsg(null); }} aria-label="Close">✕</button>
          </div>
          {msg && <div className="mb-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
          {open === 'alerts' ? (
            alerts.length === 0 ? <p className="text-sm text-ms-muted">No alerts yet.</p> : (
              <ul className="max-h-96 space-y-3 overflow-y-auto">
                {alerts.map((a) => (
                  <li key={a.id} className={`text-sm ${a.read_at ? 'text-ms-muted' : ''}`}>
                    <div className="text-[11px] font-semibold uppercase tracking-wide text-ms-muted">{new Date(a.created_at).toLocaleString('en-IN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })}{a.urgent ? ' · urgent' : ''}</div>
                    <div className="font-bold">{a.link ? <a href={a.link} className="hover:underline">{a.title}</a> : a.title}</div>
                    {a.body && <div className="text-ms-muted">{a.body}</div>}
                  </li>
                ))}
              </ul>
            )
          ) : open === 'new' ? (
            <ul className="max-h-96 space-y-3 overflow-y-auto">
              {WHATS_NEW.map((n) => (
                <li key={n.id} className="text-sm">
                  <div className="text-[11px] font-semibold uppercase tracking-wide text-ms-muted">{n.date}</div>
                  <div className="font-bold">{n.href ? <a href={n.href} className="hover:underline">{n.title}</a> : n.title}</div>
                  <div className="text-ms-muted">{n.body}</div>
                </li>
              ))}
            </ul>
          ) : open === 'ask' ? (
            <>
              {video && (
                <a href={videos[video].url} target="_blank" rel="noreferrer" className="mb-3 flex items-center gap-2 rounded-ms bg-ms-accent-soft px-3 py-2 text-sm font-semibold text-ms-accent">
                  ▶ {videos[video].title || 'Watch how this screen works (1 minute)'}
                </a>
              )}
              {tourFor(pathname) && (
                <button className="mb-3 flex w-full items-center gap-2 rounded-ms border border-ms-line px-3 py-2 text-left text-sm font-semibold hover:bg-ms-surface-2"
                  onClick={() => { setOpen(null); window.dispatchEvent(new Event(TOUR_EVENT)); }}>🧭 Show me around this screen</button>
              )}
              <p className="mb-2 text-xs text-ms-muted">Ask in plain words, like "Which of my quotes expire this week?" or "How do I ask for a salary certificate?". Answers use only what you are allowed to see.</p>
              <div className="flex gap-2">
                <Input value={q} placeholder="Your question" onChange={(e) => setQ(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') ask(); }} />
                <Button onClick={ask} disabled={busy}>{busy ? '…' : 'Ask'}</Button>
              </div>
              <div className="mt-3 max-h-72 space-y-3 overflow-y-auto">
                {answer.map((x, i) => (
                  <div key={i} className="text-sm">
                    <div className="font-semibold">{x.q}</div>
                    <div className="mt-0.5 whitespace-pre-wrap text-ms-ink">{x.a}</div>
                  </div>
                ))}
              </div>
            </>
          ) : (
            <>
              <p className="mb-2 text-xs text-ms-muted">Say what you were trying to do and what went wrong. The page you are on is sent with it.</p>
              <textarea className="mb-2 h-24 w-full rounded-ms border border-ms-line bg-ms-bg p-2 text-sm" value={note} placeholder="The Save button does nothing on the lead page…" onChange={(e) => setNote(e.target.value)} />
              <Input type="file" accept="image/*" onChange={(e) => setShot(e.target.files?.[0] || null)} />
              <div className="mt-2"><Button className="w-full" onClick={report} disabled={busy || !note.trim()}>{busy ? 'Sending…' : 'Send'}</Button></div>
            </>
          )}
        </div>
      )}
      <div className="flex gap-2">
        <button onClick={() => { const o = open === 'alerts' ? null : 'alerts'; setOpen(o); setMsg(null); if (o && unread) supabase.rpc('os_alerts_read', { p_ids: null }).then(() => setTimeout(loadAlerts, 4000)); }}
          className="relative rounded-full border border-ms-line bg-ms-surface px-3 py-2 text-xs font-bold shadow">Alerts{unread > 0 && <span className="absolute -right-1 -top-1 min-w-[18px] rounded-full bg-ms-accent px-1 text-center text-[10px] leading-[18px] text-white">{unread > 9 ? '9+' : unread}</span>}</button>
        <button onClick={() => { setOpen(open === 'new' ? null : 'new'); setMsg(null); if (WHATS_NEW[0]) { localStorage.setItem('ms-os-news-seen', WHATS_NEW[0].id); setSeen(WHATS_NEW[0].id); } }}
          className="relative rounded-full border border-ms-line bg-ms-surface px-3 py-2 text-xs font-bold shadow">What&apos;s new{unseen && <span className="absolute -right-0.5 -top-0.5 h-2.5 w-2.5 rounded-full bg-ms-accent" />}</button>
        <button onClick={() => { setOpen(open === 'report' ? null : 'report'); setMsg(null); }} className="rounded-full border border-ms-line bg-ms-surface px-3 py-2 text-xs font-bold shadow">Report a problem</button>
        <button onClick={() => { setOpen(open === 'ask' ? null : 'ask'); setMsg(null); }} className="rounded-full bg-ms-ink px-3 py-2 text-xs font-bold text-ms-bg shadow">{video ? 'Help ▶' : 'Ask the ERP'}</button>
      </div>
    </div>
  );
}
