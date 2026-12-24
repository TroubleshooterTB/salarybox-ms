'use client';

// Plays the first-time tour for the current screen once, and again when "Show me around" is pressed in Help.
import { useCallback, useEffect, useState } from 'react';
import { usePathname } from 'next/navigation';
import { Button } from '@ms/ui/components';
import { supabase } from '@/lib/supabase';
import { tourFor, tourSeenKey, type Tour } from '@/lib/tours';
import type { Action } from '@/lib/os';

export const TOUR_EVENT = 'ms-tour-start';
type Can = (module: string, action: Action) => boolean;

function findTarget(sel?: string): DOMRect | null {
  if (!sel) return null;
  for (const el of Array.from(document.querySelectorAll(sel))) {
    const r = (el as HTMLElement).getBoundingClientRect();
    if (r.width > 0 && r.height > 0) return r;
  }
  return null;
}

export default function GuidedTour({ can }: { can: Can }) {
  const path = usePathname();
  const [uid, setUid] = useState<string | null>(null);
  const [tour, setTour] = useState<Tour | null>(null);
  const [i, setI] = useState(0);
  const [rect, setRect] = useState<DOMRect | null>(null);

  useEffect(() => { supabase.auth.getSession().then(({ data }) => setUid(data.session?.user.id || null)); }, []);

  const allowed = useCallback((t: Tour | null) => !!t && (!t.module || can(t.module[0], t.module[1])), [can]);

  // Start once per person per device, a moment after the screen has loaded.
  useEffect(() => {
    setTour(null);
    if (!uid) return;
    const t = tourFor(path);
    if (!allowed(t) || localStorage.getItem(tourSeenKey(uid, t!.id))) return;
    const h = setTimeout(() => { setTour(t); setI(0); }, 1500);
    return () => clearTimeout(h);
  }, [path, uid, allowed]);

  useEffect(() => {
    const start = () => { const t = tourFor(path); if (allowed(t)) { setTour(t); setI(0); } };
    window.addEventListener(TOUR_EVENT, start);
    return () => window.removeEventListener(TOUR_EVENT, start);
  }, [path, allowed]);

  const step = tour?.steps[i];
  useEffect(() => {
    if (!step) return;
    const place = () => setRect(findTarget(step.target));
    const el = step.target ? document.querySelector(step.target) : null;
    if (el) (el as HTMLElement).scrollIntoView({ block: 'nearest' });
    place();
    window.addEventListener('resize', place); window.addEventListener('scroll', place, true);
    return () => { window.removeEventListener('resize', place); window.removeEventListener('scroll', place, true); };
  }, [step]);

  if (!tour || !step) return null;
  const end = () => { if (uid) localStorage.setItem(tourSeenKey(uid, tour.id), new Date().toISOString()); setTour(null); };
  const last = i === tour.steps.length - 1;

  // Card goes below the highlighted part, or above it when there is no room; in the middle when nothing is pointed at.
  const W = Math.min(360, window.innerWidth - 24);
  let style: React.CSSProperties = { left: (window.innerWidth - W) / 2, top: Math.max(24, window.innerHeight / 2 - 110), width: W };
  if (rect) {
    const below = rect.bottom + 12 + 200 < window.innerHeight;
    const left = Math.min(Math.max(12, rect.left), window.innerWidth - W - 12);
    style = { left, width: W, ...(below ? { top: rect.bottom + 12 } : { bottom: window.innerHeight - rect.top + 12 }) };
  }
  return (
    <div className="fixed inset-0 z-[80] print:hidden" role="dialog" aria-modal="true" aria-label={step.title}>
      {rect
        ? <div className="pointer-events-none fixed rounded-[12px] ring-4 ring-ms-accent transition-all"
            style={{ left: rect.left - 6, top: rect.top - 6, width: rect.width + 12, height: rect.height + 12, boxShadow: '0 0 0 9999px rgba(20,16,12,.45)' }} />
        : <div className="fixed inset-0 bg-[rgba(20,16,12,.45)]" />}
      <div className="fixed rounded-ms border border-ms-line bg-ms-surface p-4 text-ms-ink shadow-xl" style={style}>
        <p className="text-xs font-semibold text-ms-muted">{i + 1} of {tour.steps.length}</p>
        <p className="mt-1 text-base font-extrabold">{step.title}</p>
        <p className="mt-1 text-sm text-ms-muted">{step.body}</p>
        <div className="mt-3 flex items-center gap-2">
          <Button size="sm" onClick={() => (last ? end() : setI(i + 1))}>{last ? 'Got it' : 'Next'}</Button>
          {i > 0 && <Button size="sm" variant="ghost" onClick={() => setI(i - 1)}>Back</Button>}
          {!last && <button className="ml-auto text-xs text-ms-muted underline" onClick={end}>Skip the tour</button>}
        </div>
      </div>
    </div>
  );
}
