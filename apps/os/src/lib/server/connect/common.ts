// Shared bits for outside services: the signed-in person's own database client, and recording each call's outcome.
import { createClient, type SupabaseClient } from '@supabase/supabase-js';

export const env = (k: string) => process.env[k] || '';

/** A database client that acts as the signed-in person, so every permission rule applies. */
export function userDb(token: string): SupabaseClient {
  const url = env('NEXT_PUBLIC_SUPABASE_URL') || env('SUPABASE_URL');
  return createClient(url, env('NEXT_PUBLIC_SUPABASE_ANON_KEY'), {
    auth: { persistSession: false, autoRefreshToken: false }, global: { headers: { Authorization: `Bearer ${token}` } },
  });
}
export function bearer(req: Request) { return (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, ''); }

export async function mark(db: SupabaseClient, key: string, ok: boolean, error?: string) {
  await db.rpc('os_integration_mark', { p_key: key, p_ok: ok, p_error: error ?? null });
}

/** fetch with a time limit and a readable error that includes the service's own message. */
export async function call<T = unknown>(url: string, init: RequestInit & { timeoutMs?: number } = {}): Promise<T> {
  const r = await fetch(url, { ...init, signal: AbortSignal.timeout(init.timeoutMs ?? 20000) });
  const text = await r.text();
  let body: unknown = text;
  try { body = text ? JSON.parse(text) : null; } catch { /* not JSON */ }
  if (!r.ok) {
    const b = body as { error?: { description?: string; message?: string } | string; message?: string } | null;
    const msg = typeof b === 'string' ? b : (typeof b?.error === 'object' ? (b.error.description || b.error.message) : b?.error) || b?.message || r.statusText;
    throw new Error(`${r.status} ${String(msg).slice(0, 200)}`);
  }
  return body as T;
}
