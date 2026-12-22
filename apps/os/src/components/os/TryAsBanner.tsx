'use client';
// Shown on every page while the Super Admin is looking at the staging app as someone else.
import { useEffect, useState } from 'react';
import { endTryAs, tryAsState, type TryAsState } from '@/lib/tryAs';
import useStore from '@/store';

export default function TryAsBanner() {
  const { session } = useStore();
  const [st, setSt] = useState<TryAsState | null>(null);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState('');
  useEffect(() => { setSt(tryAsState()); }, [session]);
  if (!st) return null;
  return (
    <div className="fixed bottom-3 left-1/2 z-[100] flex max-w-[95vw] -translate-x-1/2 items-center gap-3 rounded-full bg-[#e8452c] px-4 py-2 text-sm font-semibold text-white shadow-lg">
      <span className="truncate">You are seeing the app as {st.name}{st.role ? ` · ${st.role}` : ''}</span>
      <button disabled={busy} className="shrink-0 rounded-full bg-white px-3 py-1 text-[#121316]"
        onClick={async () => { setBusy(true); const e = await endTryAs(); if (e) { setMsg(e); setBusy(false); setSt(null); } }}>
        {busy ? 'Going back…' : 'Back to my account'}
      </button>
      {msg && <span>{msg}</span>}
    </div>
  );
}
