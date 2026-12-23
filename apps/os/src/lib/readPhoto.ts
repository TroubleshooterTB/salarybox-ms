// Client side: shrink a photo and send it to the reader. Returns the fields, or a plain error to show.
import { supabase } from '@/lib/supabase';
import { compressImage } from '@/lib/files';

export async function readPhoto<T>(file: File, kind: 'card' | 'bill'): Promise<{ fields?: T; error?: string }> {
  try {
    const small = await compressImage(file);
    const buf = new Uint8Array(await small.arrayBuffer());
    let bin = ''; for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
    const { data: s } = await supabase.auth.getSession();
    const r = await fetch('/api/os/read', {
      method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${s.session?.access_token || ''}` },
      body: JSON.stringify({ kind, mime: small.type || 'image/jpeg', data: btoa(bin) }),
    });
    const j = await r.json().catch(() => ({}));
    if (!r.ok) return { error: j.error || 'Could not read this photo. Please type the details.' };
    return { fields: j.fields as T };
  } catch { return { error: 'No connection. Please type the details.' }; }
}
