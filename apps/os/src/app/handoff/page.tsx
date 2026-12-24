'use client';

// Landing page for "Open Minimal Stroke OS" in SalaryBox: swaps the one-time code for this person's own sign-in.
// The code travels in the part of the address after # so it never reaches server logs, and is removed at once.
import { useEffect, useState } from 'react';
import { supabase } from '@/lib/supabase';

// The same id the app keeps for device approval (see HelpBar), made here if this browser has none yet
function deviceId() {
  let id = localStorage.getItem('ms-os-device');
  if (!id) { id = crypto.randomUUID() + crypto.randomUUID().slice(0, 8); localStorage.setItem('ms-os-device', id); }
  return id;
}

export default function Handoff() {
  const [error, setError] = useState('');
  useEffect(() => {
    const code = new URLSearchParams(window.location.hash.slice(1)).get('code') || '';
    window.history.replaceState(null, '', '/handoff');
    (async () => {
      if (!code) { setError('This link is not complete. Open it again from SalaryBox.'); return; }
      const r = await fetch('/api/handoff/finish', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ code, device: deviceId() }) });
      const j = await r.json().catch(() => ({}));
      if (!r.ok || !j.token_hash) { setError(j.error || 'Could not sign you in.'); return; }
      await supabase.auth.signOut({ scope: 'local' }).catch(() => {});
      const { error: e } = await supabase.auth.verifyOtp({ token_hash: j.token_hash, type: 'magiclink' });
      if (e) { setError('Could not sign you in. Try again from SalaryBox.'); return; }
      window.location.replace('/');
    })();
  }, []);
  return (
    <div className="flex min-h-screen items-center justify-center bg-slate-950 px-6 text-center">
      {error ? (
        <div className="max-w-sm">
          <p className="mb-4 font-semibold text-rose-300">{error}</p>
          <a href="/login" className="inline-block rounded-xl bg-white px-6 py-3 font-bold text-slate-950">Sign in with ID and password</a>
        </div>
      ) : <span className="font-bold text-sky-400">Opening Minimal Stroke OS…</span>}
    </div>
  );
}
