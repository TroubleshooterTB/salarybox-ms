'use client';

// Record a voice note and, at the same time, write down the words (the browser's own speech service, free).
// Gives back the recording (to keep and play to the salesperson) and the words (to fill the form).
import { useEffect, useRef, useState } from 'react';
import { Mic, Square, Trash2 } from 'lucide-react';

type Lang = 'en-IN' | 'hi-IN' | 'mr-IN';
const LANGS: { code: Lang; label: string }[] = [{ code: 'en-IN', label: 'English' }, { code: 'hi-IN', label: 'हिंदी' }, { code: 'mr-IN', label: 'मराठी' }];
export interface Recording { blob: Blob; seconds: number; words: string }

export default function VoiceNote({ value, onChange }: { value: Recording | null; onChange: (r: Recording | null) => void }) {
  const [on, setOn] = useState(false);
  const [secs, setSecs] = useState(0);
  const [lang, setLang] = useState<Lang>('en-IN');
  const [live, setLive] = useState('');
  const [err, setErr] = useState('');
  const [url, setUrl] = useState('');
  const rec = useRef<MediaRecorder | null>(null);
  const sr = useRef<{ stop(): void } | null>(null);
  const words = useRef('');
  const timer = useRef<ReturnType<typeof setInterval> | null>(null);
  const started = useRef(0);

  useEffect(() => { setLang((localStorage.getItem('ms-os-voice-lang') as Lang) || 'en-IN'); }, []);
  useEffect(() => {
    if (!value) { setUrl(''); return; }
    const u = URL.createObjectURL(value.blob); setUrl(u);
    return () => URL.revokeObjectURL(u);
  }, [value]);

  const start = async () => {
    setErr('');
    if (typeof MediaRecorder === 'undefined' || !navigator.mediaDevices) { setErr('This phone or browser cannot record. Please type instead.'); return; }
    let stream: MediaStream;
    try { stream = await navigator.mediaDevices.getUserMedia({ audio: true }); }
    catch { setErr('Allow the microphone for this site, then try again.'); return; }
    const type = ['audio/webm;codecs=opus', 'audio/webm', 'audio/mp4', 'audio/ogg'].find((t) => MediaRecorder.isTypeSupported?.(t)) || '';
    const m = new MediaRecorder(stream, type ? { mimeType: type } : undefined);
    const chunks: Blob[] = [];
    m.ondataavailable = (e) => { if (e.data.size) chunks.push(e.data); };
    m.onstop = () => {
      stream.getTracks().forEach((t) => t.stop());
      const seconds = Math.round((Date.now() - started.current) / 1000);
      onChange({ blob: new Blob(chunks, { type: m.mimeType || 'audio/webm' }), seconds, words: words.current.trim() });
    };
    words.current = value?.words ? value.words + ' ' : '';
    const C = (window as any).SpeechRecognition || (window as any).webkitSpeechRecognition;
    if (C) {
      const r = new C(); r.lang = lang; r.continuous = true; r.interimResults = true;
      r.onresult = (e: any) => {
        let interim = '';
        for (let i = e.resultIndex; i < e.results.length; i++) {
          const t = e.results[i][0].transcript;
          if (e.results[i].isFinal) words.current += t.trim() + '. '; else interim += t;
        }
        setLive((words.current + interim).slice(-300));
      };
      r.onend = () => { if (rec.current?.state === 'recording') { try { r.start(); } catch { /* ended */ } } };
      try { r.start(); sr.current = r; } catch { sr.current = null; }
    }
    rec.current = m; started.current = Date.now(); setSecs(0); setLive(''); setOn(true);
    m.start(1000);
    timer.current = setInterval(() => {
      const s = Math.round((Date.now() - started.current) / 1000); setSecs(s);
      if (s >= 600) stop();
    }, 500);
  };
  const stop = () => {
    if (timer.current) clearInterval(timer.current);
    setOn(false);
    const r = rec.current; rec.current = null;
    try { sr.current?.stop(); } catch { /* */ }
    sr.current = null;
    setTimeout(() => { if (r && r.state !== 'inactive') r.stop(); }, 400);
  };
  const mmss = (s: number) => `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`;

  return (
    <div className="rounded-ms border border-ms-line bg-ms-surface-2 p-3">
      <div className="flex flex-wrap items-center gap-3">
        <button type="button" onClick={on ? stop : start}
          className={`inline-flex h-14 items-center gap-2 rounded-full px-6 text-base font-semibold ${on ? 'animate-pulse bg-ms-bad text-white' : 'bg-ms-accent text-white hover:opacity-90'}`}>
          {on ? <Square className="h-5 w-5" /> : <Mic className="h-5 w-5" />}
          {on ? `Stop · ${mmss(secs)}` : value ? 'Record again' : 'Record a voice note'}
        </button>
        {!on && (
          <span className="inline-flex overflow-hidden rounded-full border border-ms-line text-xs">
            {LANGS.map((l) => (
              <button type="button" key={l.code} onClick={() => { setLang(l.code); localStorage.setItem('ms-os-voice-lang', l.code); }}
                className={`px-3 py-1.5 font-semibold ${lang === l.code ? 'bg-ms-primary text-ms-on-primary' : 'text-ms-muted'}`}>{l.label}</button>
            ))}
          </span>
        )}
        {value && !on && (
          <button type="button" onClick={() => onChange(null)} className="inline-flex items-center gap-1 text-xs text-ms-muted hover:text-ms-bad">
            <Trash2 className="h-3.5 w-3.5" /> Remove
          </button>
        )}
      </div>
      {on && <p className="mt-2 text-sm text-ms-muted">{live || 'Speak as you would to the salesperson: customer, items, sizes, finishes, discount, payment, when you need it…'}</p>}
      {value && !on && (
        <div className="mt-3 space-y-2">
          {url && <audio controls src={url} className="w-full" />}
          <p className="text-xs text-ms-muted">{mmss(value.seconds)} recorded. The salesperson hears this exactly as you said it.</p>
        </div>
      )}
      {err && <p className="mt-2 text-sm text-ms-bad">{err}</p>}
    </div>
  );
}
