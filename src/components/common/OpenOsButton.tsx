'use client';

// "Open Minimal Stroke OS": signs the person in to Minimal Stroke OS with their SalaryBox sign-in, no ID or password.
// Shown only to people who have Minimal Stroke OS access. The OS server checks the sign-in, gives back a one-time
// code (valid 60 seconds) and the OS page turns it into the person's own OS sign-in. SalaryBox stays signed in.
import { useEffect, useState } from 'react';
import { ExternalLink, Loader2 } from 'lucide-react';
import { supabase } from '../../lib/supabase';

const OS_URL = (process.env.NEXT_PUBLIC_OS_URL || 'https://minimal-stroke-os.vercel.app').replace(/\/$/, '');

export default function OpenOsButton({ compact = false }: { compact?: boolean }) {
  const [show, setShow] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    let alive = true;
    supabase.rpc('os_my_menu').then(({ data, error: e }) => {
      if (!alive || e || !data) return;
      const m = data as { role_code: string | null; user_type: string | null; super_admin: boolean };
      setShow(!!m.super_admin || (!!m.role_code && m.user_type === 'staff'));
    });
    return () => { alive = false; };
  }, []);
  if (!show) return null;

  const open = async () => {
    setBusy(true); setError('');
    // Open the tab now (a tap opens it; later the browser may block it), then send it to the sign-in link
    const tab = window.open('about:blank', '_blank');
    try {
      const { data: s } = await supabase.auth.getSession();
      const token = s.session?.access_token;
      if (!token) throw new Error('Sign in to SalaryBox again.');
      const r = await fetch(`${OS_URL}/api/handoff/start`, { method: 'POST', headers: { Authorization: `Bearer ${token}` } });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.code) throw new Error(j.error || 'Could not open Minimal Stroke OS.');
      const url = `${OS_URL}/handoff#code=${encodeURIComponent(j.code)}`;
      if (tab && !tab.closed) tab.location.href = url; else window.location.href = url;
    } catch (e) {
      if (tab && !tab.closed) tab.close();
      setError((e as Error).message || 'Could not open Minimal Stroke OS.');
    }
    setBusy(false);
  };

  if (compact) return (
    <button onClick={open} disabled={busy} title={error || 'Open Minimal Stroke OS'}
      className="w-full px-4 py-3 bg-slate-900 text-white text-xs font-bold rounded-xl shadow-lg hover:bg-slate-800 transition flex items-center justify-center gap-1.5 disabled:opacity-60">
      {busy ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <ExternalLink className="w-3.5 h-3.5" />} Open Minimal Stroke OS
    </button>
  );
  return (
    <div className="mb-6">
      <button onClick={open} disabled={busy}
        className="w-full flex items-center justify-between bg-gradient-to-r from-orange-600 to-rose-500 text-white p-4 rounded-3xl shadow-xl shadow-orange-500/20 active:scale-[0.98] transition disabled:opacity-70">
        <span className="text-left">
          <span className="block text-base font-black tracking-tight">Open Minimal Stroke OS</span>
          <span className="block text-[11px] font-semibold text-white/80">Orders, products, tasks — no password needed</span>
        </span>
        {busy ? <Loader2 className="w-5 h-5 animate-spin" /> : <ExternalLink className="w-5 h-5" />}
      </button>
      {error && <p className="mt-2 text-xs font-bold text-rose-400 text-center">{error}</p>}
    </div>
  );
}
