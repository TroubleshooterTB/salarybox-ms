'use client';

// A short message at the bottom of the screen, with "Undo" for 10 seconds where an action can be taken back.
// Any screen calls showToast(text, undo?) instead of asking "Are you sure?" first.
import { useEffect, useState } from 'react';

interface T { id: number; text: string; undo?: () => Promise<void> | void; ms: number }
const EVT = 'ms-os-toast';
let seq = 0;

export function showToast(text: string, undo?: () => Promise<void> | void, ms = 10000) {
  if (typeof window === 'undefined') return;
  window.dispatchEvent(new CustomEvent<T>(EVT, { detail: { id: ++seq, text, undo, ms } }));
}

export default function ToastHost() {
  const [items, setItems] = useState<T[]>([]);
  useEffect(() => {
    const on = (e: Event) => {
      const t = (e as CustomEvent<T>).detail;
      setItems((x) => [...x.slice(-2), t]);
      setTimeout(() => setItems((x) => x.filter((y) => y.id !== t.id)), t.ms);
    };
    window.addEventListener(EVT, on);
    return () => window.removeEventListener(EVT, on);
  }, []);
  if (!items.length) return null;
  return (
    <div className="pointer-events-none fixed inset-x-0 bottom-20 z-[60] flex flex-col items-center gap-2 px-4 print:hidden md:bottom-6">
      {items.map((t) => (
        <div key={t.id} className="pointer-events-auto flex max-w-md items-center gap-4 rounded-full bg-[#1f1915] px-5 py-2.5 text-sm text-white shadow-ms-lg">
          <span className="min-w-0 truncate">{t.text}</span>
          {t.undo && (
            <button className="shrink-0 font-bold text-[#ffb59f] hover:text-white" onClick={async () => {
              setItems((x) => x.filter((y) => y.id !== t.id));
              try { await t.undo!(); } catch (err) { showToast((err as Error).message || 'Could not undo'); }
            }}>Undo</button>
          )}
          <button aria-label="Close" className="shrink-0 text-white/50 hover:text-white" onClick={() => setItems((x) => x.filter((y) => y.id !== t.id))}>×</button>
        </div>
      ))}
    </div>
  );
}
