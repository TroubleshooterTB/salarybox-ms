'use client';

// Plays a presentation full screen on a TV or laptop: arrow keys, space or a click move between slides, swipe on a
// phone or tablet, F for full screen, Esc to leave. PrintDeck lays every slide out at 1920 × 1080, one per page, for
// "Save as PDF".
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ChevronLeft, ChevronRight, Maximize, Minimize, X } from 'lucide-react';
import { type Deck, buildSlides } from '@/lib/presentation';
import { H, SlideCanvas, SlideView, W } from './Slides';

type Url = (p: string | null | undefined) => string | undefined;

export function Player({ d, url, onExit, start = 0 }: { d: Deck; url: Url; onExit?: () => void; start?: number }) {
  const slides = useMemo(() => buildSlides(d), [d]);
  const [i, setI] = useState(Math.min(start, slides.length - 1));
  const [full, setFull] = useState(false);
  const [ui, setUi] = useState(true);
  const idle = useRef<ReturnType<typeof setTimeout> | null>(null);
  const touch = useRef<number | null>(null);
  const go = useCallback((n: number) => setI((x) => Math.max(0, Math.min(slides.length - 1, x + n))), [slides.length]);
  const wake = useCallback(() => {
    setUi(true);
    if (idle.current) clearTimeout(idle.current);
    idle.current = setTimeout(() => setUi(false), 2500);
  }, []);
  const toggleFull = useCallback(() => {
    if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
    else document.documentElement.requestFullscreen?.().catch(() => {});
  }, []);
  useEffect(() => {
    const f = () => setFull(!!document.fullscreenElement);
    document.addEventListener('fullscreenchange', f);
    return () => document.removeEventListener('fullscreenchange', f);
  }, []);
  useEffect(() => {
    const k = (e: KeyboardEvent) => {
      if (['ArrowRight', 'PageDown', ' ', 'Enter'].includes(e.key)) { e.preventDefault(); go(1); }
      else if (['ArrowLeft', 'PageUp', 'Backspace'].includes(e.key)) { e.preventDefault(); go(-1); }
      else if (e.key === 'Home') setI(0);
      else if (e.key === 'End') setI(slides.length - 1);
      else if (e.key === 'f' || e.key === 'F') toggleFull();
      else if (e.key === 'Escape' && !document.fullscreenElement) onExit?.();
      wake();
    };
    window.addEventListener('keydown', k);
    wake();
    return () => window.removeEventListener('keydown', k);
  }, [go, slides.length, toggleFull, onExit, wake]);
  // fit 16:9 inside the window
  const [box, setBox] = useState({ w: 1280, h: 720 });
  useEffect(() => {
    const fit = () => {
      const vw = window.innerWidth, vh = window.innerHeight;
      const w = Math.min(vw, (vh * W) / H);
      setBox({ w, h: (w * H) / W });
    };
    fit();
    window.addEventListener('resize', fit);
    return () => window.removeEventListener('resize', fit);
  }, []);
  const s = slides[i];
  return (
    <div className="fixed inset-0 z-[100] flex items-center justify-center bg-black" onMouseMove={wake} style={{ cursor: ui ? 'default' : 'none' }}
      onTouchStart={(e) => { touch.current = e.touches[0].clientX; }}
      onTouchEnd={(e) => { if (touch.current == null) return; const dx = e.changedTouches[0].clientX - touch.current; if (Math.abs(dx) > 50) go(dx < 0 ? 1 : -1); touch.current = null; }}>
      <div style={{ width: box.w, height: box.h }} onClick={(e) => { const r = (e.currentTarget as HTMLDivElement).getBoundingClientRect(); go(e.clientX - r.left < r.width / 3 ? -1 : 1); }}>
        <SlideCanvas><SlideView d={d} slide={s} url={url} n={i + 1} total={slides.length} /></SlideCanvas>
      </div>
      <div className={`absolute bottom-4 left-1/2 flex -translate-x-1/2 items-center gap-2 rounded-full bg-black/70 px-3 py-2 text-white transition-opacity ${ui ? 'opacity-100' : 'pointer-events-none opacity-0'}`}>
        <button type="button" aria-label="Previous slide" className="rounded-full p-2 hover:bg-white/15" onClick={() => go(-1)}><ChevronLeft size={20} /></button>
        <span className="min-w-[64px] text-center text-sm tabular-nums">{i + 1} / {slides.length}</span>
        <button type="button" aria-label="Next slide" className="rounded-full p-2 hover:bg-white/15" onClick={() => go(1)}><ChevronRight size={20} /></button>
        <button type="button" aria-label={full ? 'Leave full screen' : 'Full screen'} className="rounded-full p-2 hover:bg-white/15" onClick={toggleFull}>{full ? <Minimize size={18} /> : <Maximize size={18} />}</button>
        {onExit && <button type="button" aria-label="Close" className="rounded-full p-2 hover:bg-white/15" onClick={() => { if (document.fullscreenElement) document.exitFullscreen().catch(() => {}); onExit(); }}><X size={18} /></button>}
      </div>
    </div>
  );
}

/** Every slide at full size, one per printed page. Opens the print dialog once the pictures have loaded. */
export function PrintDeck({ d, url, auto = true }: { d: Deck; url: Url; auto?: boolean }) {
  const slides = useMemo(() => buildSlides(d), [d]);
  const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!auto || !box.current) return;
    const imgs = Array.from(box.current.querySelectorAll('img'));
    let left = imgs.length;
    let done = false;
    const fire = () => { if (!done) { done = true; setTimeout(() => window.print(), 300); } };
    if (!left) { fire(); return; }
    const one = () => { left -= 1; if (left <= 0) fire(); };
    imgs.forEach((im) => (im.complete ? one() : (im.addEventListener('load', one), im.addEventListener('error', one))));
    const t = setTimeout(fire, 15000);
    return () => clearTimeout(t);
  }, [auto, slides]);
  return (
    <div ref={box} className="ms-print-deck">
      <style>{`@page { size: ${W}px ${H}px; margin: 0 } @media print { html, body { margin: 0 !important; background: #fff } .ms-print-hide { display: none !important } .ms-print-slide { break-after: page; page-break-after: always } }
        @media screen { .ms-print-slide { margin: 0 auto 24px; transform-origin: top left } }`}</style>
      {slides.map((s, k) => (
        <div key={k} className="ms-print-slide" style={{ width: W, height: H }}>
          <SlideCanvas fixed><SlideView d={d} slide={s} url={url} n={k + 1} total={slides.length} /></SlideCanvas>
        </div>
      ))}
    </div>
  );
}
