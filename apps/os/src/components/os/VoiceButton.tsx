'use client';

// Speak instead of typing: a microphone button that turns speech into text, in English, Hindi or Marathi.
// Uses the phone's or browser's own speech service (free); hidden where the browser has none.
import { useEffect, useRef, useState } from 'react';
import { Mic, Square } from 'lucide-react';

type Lang = 'en-IN' | 'hi-IN' | 'mr-IN';
const LANGS: { code: Lang; label: string }[] = [{ code: 'en-IN', label: 'EN' }, { code: 'hi-IN', label: 'हि' }, { code: 'mr-IN', label: 'म' }];

interface SR { lang: string; continuous: boolean; interimResults: boolean; start(): void; stop(): void;
  onresult: ((e: { resultIndex: number; results: ArrayLike<{ isFinal: boolean; 0: { transcript: string } }> }) => void) | null;
  onend: (() => void) | null; onerror: ((e: { error: string }) => void) | null }

export function speechSupported() {
  return typeof window !== 'undefined' && !!((window as any).SpeechRecognition || (window as any).webkitSpeechRecognition);
}

/** onText gets the final words of each sentence; the caller appends them where they belong. */
export default function VoiceButton({ onText, size = 'md', title = 'Speak instead of typing', defaultLang, label, stopLabel }:
  { onText: (t: string) => void; size?: 'md' | 'lg'; title?: string; defaultLang?: 'en' | 'hi' | 'mr'; label?: string; stopLabel?: string }) {
  const [ok, setOk] = useState(false);
  const [on, setOn] = useState(false);
  const [lang, setLang] = useState<Lang>('en-IN');
  const [live, setLive] = useState('');
  const [err, setErr] = useState('');
  const rec = useRef<SR | null>(null);
  useEffect(() => {
    setOk(speechSupported());
    // a language picked on the microphone wins; else the screen's language (e.g. the costing screens in Hindi or Marathi)
    const fromScreen: Lang | null = defaultLang ? (`${defaultLang}-IN` as Lang) : null;
    setLang((localStorage.getItem('ms-os-voice-lang') as Lang) || fromScreen || 'en-IN');
  }, [defaultLang]);
  if (!ok) return null;
  const start = () => {
    const C = (window as any).SpeechRecognition || (window as any).webkitSpeechRecognition;
    const r: SR = new C();
    r.lang = lang; r.continuous = true; r.interimResults = true;
    r.onresult = (e) => {
      let interim = '';
      for (let i = e.resultIndex; i < e.results.length; i++) {
        const t = e.results[i][0].transcript;
        if (e.results[i].isFinal) onText(t.trim()); else interim += t;
      }
      setLive(interim);
    };
    r.onerror = (e) => setErr(e.error === 'not-allowed' ? 'Allow the microphone for this site' : e.error === 'no-speech' ? '' : 'Could not hear. Try again.');
    r.onend = () => { setOn(false); setLive(''); };
    rec.current = r; setErr(''); setOn(true);
    try { r.start(); } catch { setOn(false); }
  };
  const big = size === 'lg';
  return (
    <span className="inline-flex flex-wrap items-center gap-1.5">
      <button type="button" title={title} aria-label={title} onClick={() => (on ? rec.current?.stop() : start())}
        className={`inline-flex items-center justify-center gap-1.5 rounded-full font-semibold transition ${big ? 'h-14 px-5 text-base' : 'h-9 px-3 text-xs'} ${on ? 'animate-pulse bg-ms-bad text-white' : 'bg-ms-accent-soft text-ms-accent hover:bg-ms-accent hover:text-white'}`}>
        {on ? <Square className={big ? 'h-5 w-5' : 'h-3.5 w-3.5'} /> : <Mic className={big ? 'h-5 w-5' : 'h-3.5 w-3.5'} />}
        {on ? stopLabel || 'Stop' : label || 'Speak'}
      </button>
      {!on && (
        <span className="inline-flex overflow-hidden rounded-full border border-ms-line text-[11px]">
          {LANGS.map((l) => (
            <button type="button" key={l.code} onClick={() => { setLang(l.code); localStorage.setItem('ms-os-voice-lang', l.code); }}
              className={`px-2 py-1 font-semibold ${lang === l.code ? 'bg-ms-primary text-ms-on-primary' : 'text-ms-muted'}`}>{l.label}</button>
          ))}
        </span>
      )}
      {live && <span className="text-xs italic text-ms-muted">{live}…</span>}
      {err && <span className="text-xs text-ms-bad">{err}</span>}
    </span>
  );
}
