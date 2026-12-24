'use client';

// The shared tablet at a work centre. A worker scans their badge, sees the jobs for this work centre, starts or finishes
// work with the pieces done, asks the stores for material or reports a problem with a photo. It logs out by itself after
// a short idle time. It never shows pay or other workers' details.

import { useParams } from 'next/navigation';
import { useCallback, useEffect, useRef, useState } from 'react';
import VoiceButton from '@/components/os/VoiceButton';

type Lang = 'en' | 'hi' | 'mr';
interface KCard {
  id: string; number: string; kind: 'make' | 'rework'; order_number: string | null; description: string; note: string | null; step: string;
  qty: number; done: number; available: number; status: string; due_date: string | null; late: boolean; mine: boolean; priority: number;
  waiting_for: string | null; working: string[]; since?: string; trained?: 'trainee' | 'skilled' | 'expert' | null;
}
interface View {
  kiosk: { name: string; lang: Lang; idle?: number; centres?: string[] };
  worker?: { name: string }; open?: KCard | null; cards?: KCard[]; today?: { minutes: number; pieces: number };
  machines?: { id: string; name: string; code: string; down: boolean }[];
  pictures?: Record<string, { image: string | null; swatches: { name: string; code: string | null; image: string | null }[] }>;
}
type Pics = View['pictures'];

const T = {
  en: {
    scan: 'Scan your badge', scanHint: 'Hold your badge in front of the camera', orType: 'or type the code on your badge', go: 'Open',
    hello: 'Hello', today: 'Today', min: 'min', pcs: 'pcs', working: 'You are working on', since: 'since', finish: 'Stop / finish',
    myJobs: 'Jobs here', none: 'No jobs for this work centre right now.', start: 'Start', waiting: 'Waiting for', of: 'of', made: 'made',
    ready: 'ready', late: 'Late', urgent: 'Urgent', forYou: 'For you', rework: 'Rework', also: 'Also working',
    howMany: 'How many pieces did you finish?', save: 'Save', cancel: 'Back', done: 'Saved', material: 'Ask for material',
    problem: 'Report a problem', what: 'What do you need?', qty: 'How much', unit: 'kg, m, nos', send: 'Send', sent: 'Sent to the stores',
    pKind: { machine: 'Machine down', defect: 'Defect found', drawing: 'Drawing not clear', material: 'Material problem', other: 'Other' },
    note: 'Write a few words (optional)', photo: 'Add a photo', reported: 'The supervisor has been told', logout: 'Log out',
    wrong: 'Badge not recognised', noCamera: 'Camera not available. Type the code.', notSet: 'This tablet is not set up. Ask the supervisor.',
    queued: 'Saved on the tablet. It will be sent when the network is back.', toSend: 'waiting to send', noNet: 'No network. Try again when the network is back.',
    forCard: 'For job', noCard: 'No job card',
    untrained: 'Not trained here: ask the supervisor', learning: 'Learning', whichMachine: 'Which machine?',
  },
  hi: {
    scan: 'अपना बैज स्कैन करें', scanHint: 'बैज को कैमरे के सामने रखें', orType: 'या बैज पर लिखा कोड डालें', go: 'खोलें',
    hello: 'नमस्ते', today: 'आज', min: 'मिनट', pcs: 'नग', working: 'आप इस पर काम कर रहे हैं', since: 'से', finish: 'रोकें / पूरा करें',
    myJobs: 'यहाँ के काम', none: 'इस वर्क सेंटर के लिए अभी कोई काम नहीं।', start: 'शुरू करें', waiting: 'इंतज़ार:', of: 'में से', made: 'बने',
    ready: 'तैयार', late: 'देर', urgent: 'जल्दी', forYou: 'आपके लिए', rework: 'दोबारा काम', also: 'साथ में',
    howMany: 'कितने नग पूरे हुए?', save: 'सेव करें', cancel: 'वापस', done: 'सेव हो गया', material: 'सामान माँगें',
    problem: 'समस्या बताएं', what: 'क्या चाहिए?', qty: 'कितना', unit: 'किलो, मीटर, नग', send: 'भेजें', sent: 'स्टोर को भेज दिया',
    pKind: { machine: 'मशीन बंद', defect: 'माल में खराबी', drawing: 'ड्रॉइंग साफ़ नहीं', material: 'सामान की समस्या', other: 'कुछ और' },
    note: 'थोड़ा लिखें (ज़रूरी नहीं)', photo: 'फोटो जोड़ें', reported: 'सुपरवाइज़र को बता दिया', logout: 'बाहर निकलें',
    wrong: 'बैज पहचाना नहीं गया', noCamera: 'कैमरा नहीं चल रहा। कोड डालें।', notSet: 'यह टैबलेट सेट नहीं है। सुपरवाइज़र से पूछें।',
    queued: 'टैबलेट पर सेव हुआ। नेटवर्क आने पर भेजा जाएगा।', toSend: 'भेजना बाकी', noNet: 'नेटवर्क नहीं है। नेटवर्क आने पर फिर कोशिश करें।',
    forCard: 'किस काम के लिए', noCard: 'कोई जॉब कार्ड नहीं',
    untrained: 'यहाँ की ट्रेनिंग नहीं: सुपरवाइज़र से पूछें', learning: 'सीख रहे हैं', whichMachine: 'कौन सी मशीन?',
  },
  mr: {
    scan: 'तुमचा बॅज स्कॅन करा', scanHint: 'बॅज कॅमेऱ्यासमोर धरा', orType: 'किंवा बॅजवरचा कोड टाका', go: 'उघडा',
    hello: 'नमस्कार', today: 'आज', min: 'मिनिटे', pcs: 'नग', working: 'तुम्ही यावर काम करत आहात', since: 'पासून', finish: 'थांबवा / पूर्ण करा',
    myJobs: 'इथली कामे', none: 'या वर्क सेंटरसाठी आत्ता काम नाही.', start: 'सुरू करा', waiting: 'वाट पाहत आहे:', of: 'पैकी', made: 'झाले',
    ready: 'तयार', late: 'उशीर', urgent: 'तातडीचे', forYou: 'तुमच्यासाठी', rework: 'पुन्हा काम', also: 'सोबत',
    howMany: 'किती नग पूर्ण झाले?', save: 'सेव्ह करा', cancel: 'मागे', done: 'सेव्ह झाले', material: 'साहित्य मागवा',
    problem: 'अडचण सांगा', what: 'काय हवे आहे?', qty: 'किती', unit: 'किलो, मीटर, नग', send: 'पाठवा', sent: 'स्टोअरला पाठवले',
    pKind: { machine: 'मशीन बंद', defect: 'मालात दोष', drawing: 'ड्रॉइंग स्पष्ट नाही', material: 'साहित्याची अडचण', other: 'इतर' },
    note: 'थोडक्यात लिहा (गरज नसल्यास सोडा)', photo: 'फोटो जोडा', reported: 'सुपरवायझरला कळवले', logout: 'बाहेर पडा',
    wrong: 'बॅज ओळखला नाही', noCamera: 'कॅमेरा चालत नाही. कोड टाका.', notSet: 'हा टॅबलेट सेट केलेला नाही. सुपरवायझरला विचारा.',
    queued: 'टॅबलेटवर सेव्ह झाले. नेटवर्क आल्यावर पाठवले जाईल.', toSend: 'पाठवणे बाकी', noNet: 'नेटवर्क नाही. नेटवर्क आल्यावर पुन्हा प्रयत्न करा.',
    forCard: 'कोणत्या कामासाठी', noCard: 'जॉब कार्ड नाही',
    untrained: 'इथले प्रशिक्षण नाही: सुपरवायझरला विचारा', learning: 'शिकत आहे', whichMachine: 'कोणते मशीन?',
  },
};
type Words = typeof T.en;

const n = (v: number) => String(Math.round(Number(v || 0) * 1000) / 1000);
const time = (iso: string) => new Date(iso).toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' });
// Offline: the tablet keeps the last screen of each badge and saves starts, stops and material requests with the
// time they happened; they are sent in order when the network is back (the server keeps the real time).
interface Queued { badge: string; body: Record<string, unknown> }
const qKey = (t: string) => `ms-kiosk-queue-${t}`;
const readQ = (t: string): Queued[] => { try { return JSON.parse(localStorage.getItem(qKey(t)) || '[]'); } catch { return []; } };
const writeQ = (t: string, q: Queued[]) => localStorage.setItem(qKey(t), JSON.stringify(q));
const saveLocal = (k: string, v: unknown) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* full */ } };
const readLocal = <X,>(k: string): X | null => { try { const v = localStorage.getItem(k); return v ? JSON.parse(v) as X : null; } catch { return null; } };

type Screen = { kind: 'home' } | { kind: 'stop' } | { kind: 'material' } | { kind: 'problem' };

export default function KioskPage() {
  const { token } = useParams<{ token: string }>();
  const [base, setBase] = useState<View | null>(null);
  const [state, setState] = useState<'loading' | 'ok' | 'gone'>('loading');
  const [badge, setBadge] = useState('');
  const [view, setView] = useState<View | null>(null);
  const [screen, setScreen] = useState<Screen>({ kind: 'home' });
  const [flash, setFlash] = useState<{ tone: 'ok' | 'bad'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const lang: Lang = (base?.kiosk.lang as Lang) || 'hi';
  const w: Words = T[lang] || T.en;
  const idle = (base?.kiosk.idle || 30) * 1000;
  const lastTouch = useRef(Date.now());
  const [pending, setPending] = useState(0);

  useEffect(() => {
    fetch(`/api/kiosk/${token}`, { cache: 'no-store' }).then(async (r) => {
      if (!r.ok) { setState('gone'); return; }
      const j = await r.json(); saveLocal(`ms-kiosk-base-${token}`, j); setBase(j); setState('ok');
    }).catch(() => {
      const c = readLocal<View>(`ms-kiosk-base-${token}`);
      if (c) { setBase(c); setState('ok'); } else setState('gone');
    });
  }, [token]);

  // Send what was saved offline, in order. A refused item (e.g. the card was closed meanwhile) is dropped.
  const flush = useCallback(async () => {
    let q = readQ(token);
    setPending(q.length);
    while (q.length) {
      const it = q[0];
      try {
        const r = await fetch(`/api/kiosk/${token}`, { method: 'POST', headers: { 'content-type': 'application/json', 'x-badge': it.badge }, body: JSON.stringify(it.body) });
        if (r.status >= 500) break;
      } catch { break; }
      q = q.slice(1); writeQ(token, q); setPending(q.length);
    }
  }, [token]);
  useEffect(() => {
    flush();
    const t = setInterval(flush, 20000);
    window.addEventListener('online', flush);
    return () => { clearInterval(t); window.removeEventListener('online', flush); };
  }, [flush]);

  const logout = useCallback(() => { setBadge(''); setView(null); setScreen({ kind: 'home' }); }, []);

  // Log out after the idle time
  useEffect(() => {
    const touch = () => { lastTouch.current = Date.now(); };
    window.addEventListener('pointerdown', touch); window.addEventListener('keydown', touch);
    const t = setInterval(() => { if (badge && Date.now() - lastTouch.current > idle) logout(); }, 1000);
    return () => { window.removeEventListener('pointerdown', touch); window.removeEventListener('keydown', touch); clearInterval(t); };
  }, [badge, idle, logout]);

  const say = (tone: 'ok' | 'bad', text: string) => { setFlash({ tone, text }); setTimeout(() => setFlash(null), 4000); };

  const open = useCallback(async (code: string) => {
    const c = code.trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (!c) return;
    setBusy(true);
    let r: Response;
    try { r = await fetch(`/api/kiosk/${token}`, { headers: { 'x-badge': c }, cache: 'no-store' }); }
    catch {
      setBusy(false);
      const cached = readLocal<View>(`ms-kiosk-view-${token}-${c}`);
      if (!cached) { say('bad', w.noNet); return; }
      lastTouch.current = Date.now();
      setBadge(c); setView(cached); setScreen({ kind: 'home' });
      return;
    }
    const j = await r.json().catch(() => ({}));
    setBusy(false);
    if (!r.ok) { say('bad', j.error === 'Badge not recognised' ? w.wrong : j.error || w.wrong); return; }
    lastTouch.current = Date.now();
    saveLocal(`ms-kiosk-view-${token}-${c}`, j);
    setBadge(c); setView(j as View); setScreen({ kind: 'home' });
  }, [token, w.wrong]);

  const refresh = useCallback(async () => { if (badge) await open(badge); }, [badge, open]);

  const act = async (body: Record<string, unknown>) => {
    setBusy(true);
    let r: Response;
    try {
      if (readQ(token).length) throw new Error('queue first');   // keep the order: older offline items go first
      r = await fetch(`/api/kiosk/${token}`, { method: 'POST', headers: { 'content-type': 'application/json', 'x-badge': badge }, body: JSON.stringify(body) });
    } catch {
      setBusy(false);
      if (!['start', 'stop', 'material'].includes(String(body.action))) { say('bad', w.noNet); return null; }
      const q = [...readQ(token), { badge, body: { ...body, at: new Date().toISOString() } }];
      writeQ(token, q); setPending(q.length);
      // Show the change on this tablet straight away
      const next: View | null = view && (body.action === 'start'
        ? { ...view, open: (view.cards || []).find((x) => x.id === body.card_id) || view.open }
        : body.action === 'stop' ? { ...view, open: null } : view);
      if (next) { setView(next); saveLocal(`ms-kiosk-view-${token}-${badge}`, next); }
      say('ok', w.queued);
      flush();
      return { queued: true };
    }
    const j = await r.json().catch(() => ({}));
    setBusy(false);
    if (!r.ok) { say('bad', j.error || 'Error'); return null; }
    return j as Record<string, unknown>;
  };

  if (state === 'loading') return <Shell><p className="p-10 text-center text-xl">…</p></Shell>;
  if (state === 'gone' || !base) return <Shell><p className="p-10 text-center text-2xl font-bold">{T.hi.notSet}<br /><span className="text-lg font-normal">{T.en.notSet}</span></p></Shell>;

  return (
    <Shell>
      <header className="flex items-center justify-between bg-ms-ink px-5 py-3 text-white">
        <div><div className="text-lg font-extrabold">{base.kiosk.name}</div><div className="text-xs opacity-70">{(base.kiosk.centres || []).join(' · ')}</div></div>
        {view?.worker && <button onClick={logout} className="rounded-ms border border-white/40 px-4 py-2 text-base font-semibold">{w.logout}</button>}
      </header>
      {pending > 0 && <div className="mx-4 mt-3 rounded-ms bg-ms-warn-soft p-2 text-center text-base font-semibold text-ms-warn">{pending} · {w.toSend}</div>}
      {flash && <div className={`mx-4 mt-4 rounded-ms p-4 text-center text-xl font-bold text-white ${flash.tone === 'ok' ? 'bg-ms-ok' : 'bg-ms-bad'}`}>{flash.text}</div>}
      {!view ? <Scan w={w} busy={busy} onCode={open} /> : (
        <main className="space-y-4 p-4">
          {screen.kind === 'home' && <Home w={w} v={view} busy={busy}
            onStart={async (id) => { if (await act({ action: 'start', card_id: id })) { say('ok', w.done); refresh(); } }}
            onStop={() => setScreen({ kind: 'stop' })} onMaterial={() => setScreen({ kind: 'material' })} onProblem={() => setScreen({ kind: 'problem' })} />}
          {screen.kind === 'stop' && view.open && <StopForm w={w} card={view.open} busy={busy} onBack={() => setScreen({ kind: 'home' })}
            onSave={async (pieces) => { if (await act({ action: 'stop', pieces })) { say('ok', w.done); setScreen({ kind: 'home' }); refresh(); } }} />}
          {screen.kind === 'material' && <MaterialForm w={w} cards={view.cards || []} open={view.open} busy={busy} onBack={() => setScreen({ kind: 'home' })}
            onSend={async (b) => { if (await act({ action: 'material', ...b })) { say('ok', w.sent); setScreen({ kind: 'home' }); } }} />}
          {screen.kind === 'problem' && <ProblemForm w={w} cards={view.cards || []} machines={view.machines || []} open={view.open} busy={busy} onBack={() => setScreen({ kind: 'home' })}
            onSend={async (b, file) => {
              const res = await act({ action: 'problem', ...b });
              if (!res) return;
              if (file && res.id) await upload(token, badge, String(res.id), file);
              say('ok', w.reported); setScreen({ kind: 'home' });
            }} />}
        </main>
      )}
    </Shell>
  );
}

async function upload(token: string, badge: string, problem: string, file: File) {
  const h = { 'content-type': 'application/json', 'x-badge': badge };
  const r = await fetch(`/api/kiosk/${token}`, { method: 'POST', headers: h, body: JSON.stringify({ action: 'file_begin', problem_id: problem, filename: file.name, mime: file.type, size: file.size }) });
  if (!r.ok) return;
  const j = await r.json();
  const put = await fetch(j.signedUrl, { method: 'PUT', headers: { 'content-type': file.type, 'x-upsert': 'false' }, body: file });
  if (put.ok) await fetch(`/api/kiosk/${token}`, { method: 'POST', headers: h, body: JSON.stringify({ action: 'file_done', id: j.id }) });
}

function Shell({ children }: { children: React.ReactNode }) {
  return <div className="mx-auto min-h-screen max-w-3xl select-none bg-ms-bg">{children}</div>;
}

const big = 'rounded-ms px-5 py-4 text-xl font-bold disabled:opacity-40';

function Scan({ w, busy, onCode }: { w: Words; busy: boolean; onCode: (c: string) => void }) {
  const video = useRef<HTMLVideoElement>(null);
  const [code, setCode] = useState('');
  const [cam, setCam] = useState<'on' | 'off' | 'none'>('off');
  const input = useRef<HTMLInputElement>(null);
  useEffect(() => { input.current?.focus(); }, []);

  useEffect(() => {
    type Detector = { detect: (v: HTMLVideoElement) => Promise<{ rawValue: string }[]> };
    const BD = (globalThis as unknown as { BarcodeDetector?: new (o: { formats: string[] }) => Detector }).BarcodeDetector;
    if (!BD || !navigator.mediaDevices?.getUserMedia) { setCam('none'); return; }
    let stream: MediaStream | null = null; let stop = false; let last = '';
    const det = new BD({ formats: ['qr_code'] });
    navigator.mediaDevices.getUserMedia({ video: { facingMode: 'user' } }).then((s) => {
      stream = s; if (!video.current) return;
      video.current.srcObject = s; video.current.play().catch(() => {}); setCam('on');
      const loop = async () => {
        if (stop || !video.current) return;
        try {
          const found = await det.detect(video.current);
          const v = found[0]?.rawValue?.trim();
          if (v && v !== last) { last = v; onCode(v); setTimeout(() => { last = ''; }, 3000); }
        } catch { /* keep trying */ }
        setTimeout(loop, 300);
      };
      loop();
    }).catch(() => setCam('none'));
    return () => { stop = true; stream?.getTracks().forEach((t) => t.stop()); };
  }, [onCode]);

  return (
    <main className="space-y-6 p-6 text-center">
      <h1 className="text-3xl font-extrabold">{w.scan}</h1>
      <div className="mx-auto aspect-[4/3] w-full max-w-md overflow-hidden rounded-ms bg-black">
        <video ref={video} muted playsInline className={`h-full w-full object-cover ${cam === 'on' ? '' : 'hidden'}`} />
        {cam !== 'on' && <div className="flex h-full items-center justify-center p-6 text-lg text-white/80">{cam === 'none' ? w.noCamera : w.scanHint}</div>}
      </div>
      <p className="text-ms-muted">{cam === 'on' ? w.scanHint : ''}</p>
      <form className="mx-auto flex max-w-md gap-2" onSubmit={(e) => { e.preventDefault(); onCode(code); setCode(''); }}>
        <input ref={input} value={code} onChange={(e) => setCode(e.target.value.toUpperCase())} placeholder={w.orType} autoComplete="off"
          className="min-w-0 flex-1 rounded-ms border-2 border-ms-line bg-ms-surface px-4 py-4 text-center font-mono text-2xl tracking-widest" />
        <button disabled={busy || !code} className={`${big} bg-ms-ink text-white`}>{w.go}</button>
      </form>
    </main>
  );
}

function CardLine({ w, c, pics }: { w: Words; c: KCard; pics?: Pics }) {
  const p = pics?.[c.id];
  return (
    <div className="flex min-w-0 items-start gap-4 text-left">
      {p?.image && <img src={p.image} alt="" className="h-24 w-24 shrink-0 rounded-ms border-2 border-ms-line object-cover" />}
    <div className="min-w-0">
      <div className="flex flex-wrap items-center gap-2">
        <span className="text-xl font-extrabold">{c.description}</span>
        {c.kind === 'rework' && <Tag tone="bad">{w.rework}</Tag>}
        {c.mine && <Tag tone="accent">{w.forYou}</Tag>}
        {c.priority > 0 && <Tag tone="warn">{w.urgent}</Tag>}
        {c.late && <Tag tone="bad">{w.late}</Tag>}
        {c.trained === 'trainee' && <Tag tone="warn">{w.learning}</Tag>}
      </div>
      {'trained' in c && !c.trained && <div className="text-base font-semibold text-ms-warn">⚠️ {w.untrained}</div>}
      <div className="text-base text-ms-muted">{c.step} · {c.number}{c.order_number ? ` · ${c.order_number}` : ''}</div>
      {c.note && <div className="text-base font-semibold">{c.note}</div>}
      <div className="mt-1 text-lg"><b>{n(c.done)}</b> {w.of} {n(c.qty)} {w.made} · <b>{n(Math.max(c.available - c.done, 0))}</b> {w.ready}</div>
      {p && p.swatches.length > 0 && (
        <div className="mt-2 flex flex-wrap gap-2">
          {p.swatches.map((sw, i) => (
            <span key={i} className="flex items-center gap-1.5 rounded-full border border-ms-line bg-ms-bg py-0.5 pl-0.5 pr-2.5 text-sm">
              {sw.image ? <img src={sw.image} alt="" className="h-7 w-7 rounded-full object-cover" /> : <span className="h-7 w-7 rounded-full bg-ms-line" />}
              <b>{sw.code || ''}</b> {sw.name}
            </span>
          ))}
        </div>
      )}
      {c.working.length > 0 && <div className="text-sm text-ms-muted">{w.also}: {c.working.join(', ')}</div>}
    </div>
    </div>
  );
}

function Tag({ tone, children }: { tone: 'bad' | 'warn' | 'accent'; children: React.ReactNode }) {
  const c = tone === 'bad' ? 'bg-ms-bad' : tone === 'warn' ? 'bg-ms-warn' : 'bg-ms-accent';
  return <span className={`rounded px-2 py-0.5 text-sm font-bold text-white ${c}`}>{children}</span>;
}

function Home({ w, v, busy, onStart, onStop, onMaterial, onProblem }: { w: Words; v: View; busy: boolean; onStart: (id: string) => void; onStop: () => void; onMaterial: () => void; onProblem: () => void }) {
  const cards = (v.cards || []).filter((c) => c.id !== v.open?.id);
  return (
    <>
      <div className="flex flex-wrap items-end justify-between gap-2">
        <div><div className="text-ms-muted">{w.hello}</div><div className="text-3xl font-extrabold">{v.worker?.name}</div></div>
        <div className="text-right text-lg">{w.today}: <b>{Math.round(v.today?.minutes || 0)}</b> {w.min} · <b>{n(v.today?.pieces || 0)}</b> {w.pcs}</div>
      </div>
      {v.open && (
        <section className="rounded-ms border-4 border-ms-warn bg-ms-surface p-4">
          <div className="mb-2 text-base font-semibold text-ms-warn">{w.working} {v.open.since ? `· ${w.since} ${time(v.open.since)}` : ''}</div>
          <CardLine w={w} c={v.open} pics={v.pictures} />
          <button disabled={busy} onClick={onStop} className={`${big} mt-4 w-full bg-ms-warn text-white`}>{w.finish}</button>
        </section>
      )}
      <div className="grid grid-cols-2 gap-3">
        <button onClick={onMaterial} className={`${big} border-2 border-ms-line bg-ms-surface`}>📦 {w.material}</button>
        <button onClick={onProblem} className={`${big} border-2 border-ms-bad bg-ms-surface text-ms-bad`}>⚠️ {w.problem}</button>
      </div>
      <h2 className="pt-2 text-xl font-extrabold">{w.myJobs}</h2>
      {cards.length === 0 ? <p className="text-lg text-ms-muted">{w.none}</p> : cards.map((c) => (
        <section key={c.id} className="flex flex-wrap items-center justify-between gap-3 rounded-ms border-2 border-ms-line bg-ms-surface p-4">
          <CardLine w={w} c={c} pics={v.pictures} />
          {c.status === 'waiting' && c.available - c.done <= 0
            ? <div className="text-lg font-semibold text-ms-muted">{w.waiting} {c.waiting_for}</div>
            : <button disabled={busy} onClick={() => onStart(c.id)} className={`${big} bg-ms-ok text-white`}>▶ {w.start}</button>}
        </section>
      ))}
    </>
  );
}

function StopForm({ w, card, busy, onBack, onSave }: { w: Words; card: KCard; busy: boolean; onBack: () => void; onSave: (pieces: number) => void }) {
  const room = Math.max(card.available - card.done, 0);
  const [p, setP] = useState(0);
  return (
    <section className="space-y-5 rounded-ms bg-ms-surface p-5 text-center">
      <CardLine w={w} c={card} />
      <h2 className="text-2xl font-extrabold">{w.howMany}</h2>
      <div className="flex items-center justify-center gap-4">
        <button onClick={() => setP(Math.max(p - 1, 0))} className={`${big} h-20 w-20 bg-ms-line text-4xl`}>−</button>
        <input type="number" inputMode="decimal" value={p} onChange={(e) => setP(Math.max(Number(e.target.value) || 0, 0))}
          className="w-32 rounded-ms border-2 border-ms-line bg-ms-bg py-4 text-center text-5xl font-extrabold" />
        <button onClick={() => setP(Math.min(p + 1, room || p + 1))} className={`${big} h-20 w-20 bg-ms-line text-4xl`}>+</button>
      </div>
      <div className="text-lg text-ms-muted">{n(room)} {w.ready}</div>
      <div className="grid grid-cols-2 gap-3">
        <button onClick={onBack} className={`${big} border-2 border-ms-line`}>{w.cancel}</button>
        <button disabled={busy} onClick={() => onSave(p)} className={`${big} bg-ms-ink text-white`}>{w.save}</button>
      </div>
    </section>
  );
}

function CardPick({ w, cards, open, value, onChange }: { w: Words; cards: KCard[]; open?: KCard | null; value: string; onChange: (v: string) => void }) {
  const list = open ? [open, ...cards.filter((c) => c.id !== open.id)] : cards;
  return (
    <label className="block text-left text-lg font-semibold">{w.forCard}
      <select value={value} onChange={(e) => onChange(e.target.value)} className="mt-1 block w-full rounded-ms border-2 border-ms-line bg-ms-bg p-4 text-lg">
        <option value="">{w.noCard}</option>
        {list.map((c) => <option key={c.id} value={c.id}>{c.description} · {c.number}</option>)}
      </select>
    </label>
  );
}

function MaterialForm({ w, cards, open, busy, onBack, onSend }: { w: Words; cards: KCard[]; open?: KCard | null; busy: boolean; onBack: () => void; onSend: (b: Record<string, unknown>) => void }) {
  const [f, setF] = useState({ description: '', qty: '', unit: '', card_id: open?.id || '' });
  const field = 'mt-1 block w-full rounded-ms border-2 border-ms-line bg-ms-bg p-4 text-xl';
  return (
    <section className="space-y-4 rounded-ms bg-ms-surface p-5">
      <h2 className="text-2xl font-extrabold">📦 {w.material}</h2>
      <label className="block text-lg font-semibold">{w.what}<input className={field} value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} /></label>
      <div className="grid grid-cols-2 gap-3">
        <label className="block text-lg font-semibold">{w.qty}<input className={field} type="number" inputMode="decimal" value={f.qty} onChange={(e) => setF({ ...f, qty: e.target.value })} /></label>
        <label className="block text-lg font-semibold">&nbsp;<input className={field} value={f.unit} placeholder={w.unit} onChange={(e) => setF({ ...f, unit: e.target.value })} /></label>
      </div>
      <CardPick w={w} cards={cards} open={open} value={f.card_id} onChange={(v) => setF({ ...f, card_id: v })} />
      <div className="grid grid-cols-2 gap-3">
        <button onClick={onBack} className={`${big} border-2 border-ms-line`}>{w.cancel}</button>
        <button disabled={busy || !f.description.trim()} onClick={() => onSend(f)} className={`${big} bg-ms-ink text-white`}>{w.send}</button>
      </div>
    </section>
  );
}

function ProblemForm({ w, cards, machines, open, busy, onBack, onSend }: { w: Words; cards: KCard[]; machines: { id: string; name: string; code: string; down: boolean }[]; open?: KCard | null; busy: boolean; onBack: () => void; onSend: (b: Record<string, unknown>, file: File | null) => void }) {
  const [kind, setKind] = useState('');
  const [note, setNote] = useState('');
  const [card, setCard] = useState(open?.id || '');
  const [machine, setMachine] = useState('');
  const [file, setFile] = useState<File | null>(null);
  return (
    <section className="space-y-4 rounded-ms bg-ms-surface p-5">
      <h2 className="text-2xl font-extrabold text-ms-bad">⚠️ {w.problem}</h2>
      <div className="grid grid-cols-2 gap-3">
        {Object.entries(w.pKind).map(([k, label]) => (
          <button key={k} onClick={() => setKind(k)} className={`${big} border-2 ${kind === k ? 'border-ms-bad bg-ms-bad text-white' : 'border-ms-line'}`}>{label}</button>
        ))}
      </div>
      {kind === 'machine' && machines.length > 0 && (
        <div>
          <div className="mb-2 text-lg font-bold">{w.whichMachine}</div>
          <div className="grid grid-cols-2 gap-3">
            {machines.filter((m) => !m.down).map((m) => (
              <button key={m.id} onClick={() => setMachine(m.id)} className={`${big} border-2 ${machine === m.id ? 'border-ms-bad bg-ms-bad text-white' : 'border-ms-line'}`}>{m.name}<span className="block text-sm opacity-70">{m.code}</span></button>
            ))}
          </div>
        </div>
      )}
      <div className="flex flex-wrap items-center gap-3">
        <input className="block min-w-0 flex-1 rounded-ms border-2 border-ms-line bg-ms-bg p-4 text-xl" placeholder={w.note} value={note} onChange={(e) => setNote(e.target.value)} />
        <VoiceButton size="lg" onText={(t) => setNote((x) => (x ? `${x} ${t}` : t))} />
      </div>
      <CardPick w={w} cards={cards} open={open} value={card} onChange={setCard} />
      <label className={`${big} block cursor-pointer border-2 border-dashed border-ms-line text-center`}>
        📷 {file ? file.name : w.photo}
        <input type="file" accept="image/*" capture="environment" className="hidden" onChange={(e) => setFile(e.target.files?.[0] || null)} />
      </label>
      <div className="grid grid-cols-2 gap-3">
        <button onClick={onBack} className={`${big} border-2 border-ms-line`}>{w.cancel}</button>
        <button disabled={busy || !kind} onClick={() => onSend({ kind, note, card_id: card, machine_id: kind === 'machine' ? machine : '' }, file)} className={`${big} bg-ms-bad text-white`}>{w.send}</button>
      </div>
    </section>
  );
}
