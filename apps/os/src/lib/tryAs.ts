'use client';
// Try as a person (staging only). The Super Admin's own sign-in is kept in this browser while they look around as
// someone else, and "Back to my account" restores it.
import { supabase } from '@/lib/supabase';
import { serverCall } from '@/lib/connect';

const KEY = 'ms-os-try-as';
export type TryAsState = { back: string; name: string; role: string };

export function tryAsState(): TryAsState | null {
  if (typeof window === 'undefined') return null;
  try { return JSON.parse(localStorage.getItem(KEY) || 'null'); } catch { return null; }
}

export async function startTryAs(person: { id: string; name: string; role: string }): Promise<string | null> {
  const current = tryAsState();
  const { data: s } = await supabase.auth.getSession();
  const back = current?.back || s.session?.refresh_token;
  if (!back) return 'Sign in first';
  const r = await serverCall<{ token_hash?: string }>('/api/os/try-as', { user_id: person.id });
  if (r.error || !r.token_hash) return r.error || 'Could not sign in as this person';
  localStorage.setItem(KEY, JSON.stringify({ back, name: person.name, role: person.role }));
  const { error } = await supabase.auth.verifyOtp({ token_hash: r.token_hash, type: 'email' });
  if (error) { if (!current) localStorage.removeItem(KEY); return error.message; }
  return null;
}

/** Switch straight to another person: back to the Super Admin first, then on. */
export async function switchTryAs(person: { id: string; name: string; role: string }): Promise<string | null> {
  const err = await endTryAs(false);
  if (err) return err;
  return startTryAs(person);
}

export async function endTryAs(go = true): Promise<string | null> {
  const st = tryAsState();
  if (!st) return null;
  const { data, error } = await supabase.auth.refreshSession({ refresh_token: st.back });
  if (error || !data.session) {
    localStorage.removeItem(KEY);
    await supabase.auth.signOut();
    return 'Your own sign-in had expired. Please sign in again.';
  }
  localStorage.removeItem(KEY);
  if (go) window.location.href = '/studio/try-as';
  return null;
}
