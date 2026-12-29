'use client';

// Says plainly when part of a page did not load, so an empty list is never mistaken for "nothing here".
// Shown only on staff pages; customer, vendor and partner link pages are left as they are.
import { useEffect, useState } from 'react';
import { usePathname } from 'next/navigation';
import { loadErrorEvent, type LoadError } from '@/lib/supabase';

const PUBLIC = /^\/(c|d|j|k|o|p|s|u|v|show|handoff|login)(\/|$)/;

export default function LoadErrorNotice() {
  const path = usePathname() || '/';
  const [errs, setErrs] = useState<LoadError[]>([]);
  useEffect(() => { setErrs([]); }, [path]);
  useEffect(() => {
    const on = (e: Event) => {
      const d = (e as CustomEvent<LoadError>).detail;
      setErrs((x) => (x.some((y) => y.what === d.what) ? x : [...x, d].slice(-3)));
    };
    window.addEventListener(loadErrorEvent, on);
    return () => window.removeEventListener(loadErrorEvent, on);
  }, []);
  if (!errs.length || PUBLIC.test(path)) return null;
  const offline = errs.every((e) => e.reason === 'no connection');
  return (
    <div role="alert" className="fixed inset-x-0 top-3 z-[60] mx-auto w-[min(40rem,calc(100%-1.5rem))] rounded-xl border border-ms-bad/30 bg-ms-surface px-4 py-3 text-sm text-ms-ink shadow-lg print:hidden">
      <div className="flex items-start gap-3">
        <div className="flex-1">
          <p className="font-semibold text-ms-bad">{offline ? 'No connection: part of this page did not load.' : 'Part of this page did not load.'}</p>
          <p className="mt-0.5 text-ms-muted">
            {offline ? 'Check the internet and refresh the page.' : 'Lists or totals on it may be incomplete. Refresh the page; if this stays, press Report a problem.'}
          </p>
          {!offline && <p className="mt-1 text-xs text-ms-muted">{errs.map((e) => `${e.what}: ${e.reason}`).join(' · ')}</p>}
        </div>
        <button type="button" className="rounded-full px-2 text-ms-muted hover:text-ms-ink" aria-label="Close" onClick={() => setErrs([])}>✕</button>
      </div>
    </div>
  );
}
