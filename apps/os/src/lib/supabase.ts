import { createClient } from '@supabase/supabase-js'

// Direct check for environment variables to avoid the 'placeholder' fallback if possible
const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL || 'https://gxekdcwwzebvtxdlddkb.supabase.co'
const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY 

if (!supabaseUrl || !supabaseAnonKey) {
  console.warn('Supabase configuration missing. Falling back to default or placeholder values.');
}

/** A read that the database refused or that never arrived. Screens often show an empty list when a read fails, which
 *  looks like "nothing here"; this tells the page (LoadErrorNotice) so it can say that part of it did not load. */
export interface LoadError { what: string; reason: string }
const LOAD_ERROR_EVENT = 'ms-load-error';
export const loadErrorEvent = LOAD_ERROR_EVENT;
function tell(e: LoadError) {
  if (typeof window !== 'undefined') window.dispatchEvent(new CustomEvent<LoadError>(LOAD_ERROR_EVENT, { detail: e }));
}
const watchedFetch: typeof fetch = async (input, init) => {
  const method = (init?.method || 'GET').toUpperCase();
  const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
  const isRead = (method === 'GET' || method === 'HEAD') && url.includes('/rest/v1/');
  try {
    const res = await fetch(input, init);
    // 406: a single-row read found no row (handled by the screen); 401/403: not this person's to see
    if (isRead && res.status >= 400 && ![401, 403, 406].includes(res.status)) {
      let reason = `error ${res.status}`;
      try { const j = await res.clone().json(); if (j?.code === '42501') return res; reason = j?.message || reason; } catch { /* not json */ }
      tell({ what: decodeURIComponent(url.split('/rest/v1/')[1]?.split('?')[0] || 'data'), reason });
    }
    return res;
  } catch (e) {
    if (isRead) tell({ what: decodeURIComponent(url.split('/rest/v1/')[1]?.split('?')[0] || 'data'), reason: 'no connection' });
    throw e;
  }
};

export const supabase = createClient(
  supabaseUrl, 
  supabaseAnonKey || 'placeholder', 
  {
    global: { fetch: watchedFetch },
    auth: {
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: true
    }
  }
)
