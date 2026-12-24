'use client';

// Turns on the offline helper (service worker) and sends walk-ins written down while offline once the network and
// sign-in are back. Mounted once in the root layout; shows nothing.
import { useEffect } from 'react';
import { supabase } from '@/lib/supabase';
import { readWalkins, writeWalkins } from '@/lib/offline';

let sending = false;
export async function sendWalkins() {
  if (sending || !navigator.onLine) return;
  const list = readWalkins();
  if (!list.some((x) => !x.error)) return;
  const { data: s } = await supabase.auth.getSession();
  if (!s.session) return;
  sending = true;
  try {
    for (const w of list.filter((x) => !x.error)) {
      const { error } = await supabase.rpc('os_lead_save', {
        p_id: null,
        p: {
          contact: { name: w.name, phone: w.phone, email: w.email || '', city: w.city || '', is_company: false },
          segment_code: w.segment || 'showroom', source_code: w.source || 'walk_in', product_interest: w.interest || '',
          note: [w.note, `Written down offline on ${new Date(w.at).toLocaleString('en-IN')}`].filter(Boolean).join('\n'),
          next_followup_at: new Date(Date.now() + 86400000).toISOString(),
        },
      });
      const now = readWalkins();
      if (error) {
        if (/fetch|network/i.test(error.message)) break;               // still no network: try later
        writeWalkins(now.map((x) => x.id === w.id ? { ...x, error: error.message } : x));
      } else writeWalkins(now.filter((x) => x.id !== w.id));
    }
  } finally { sending = false; }
}

export default function OfflineSupport() {
  useEffect(() => {
    if (process.env.NODE_ENV === 'production' && 'serviceWorker' in navigator) {
      navigator.serviceWorker.register('/sw.js').catch(() => null);
    }
    sendWalkins();
    const on = () => { sendWalkins(); };
    window.addEventListener('online', on);
    const t = setInterval(on, 60000);
    return () => { window.removeEventListener('online', on); clearInterval(t); };
  }, []);
  return null;
}
