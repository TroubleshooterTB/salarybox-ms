// Server-only helpers for keeping a person's Google sign-in: AES-256-GCM encryption with GOOGLE_TOKEN_KEY (any long
// random text saved on the server), and a signed, short-lived "state" for the sign-in round trip.
import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, timingSafeEqual } from 'crypto';
import { env } from './common';

const key = () => createHash('sha256').update(env('GOOGLE_TOKEN_KEY')).digest();
export const secretReady = () => env('GOOGLE_TOKEN_KEY').length >= 24;

export function seal(plain: string): string {
  const iv = randomBytes(12);
  const c = createCipheriv('aes-256-gcm', key(), iv);
  const body = Buffer.concat([c.update(plain, 'utf8'), c.final()]);
  return [iv, c.getAuthTag(), body].map((b) => b.toString('base64url')).join('.');
}
export function open(sealed: string): string {
  const [iv, tag, body] = sealed.split('.').map((s) => Buffer.from(s, 'base64url'));
  const d = createDecipheriv('aes-256-gcm', key(), iv);
  d.setAuthTag(tag);
  return Buffer.concat([d.update(body), d.final()]).toString('utf8');
}

const mac = (s: string) => createHmac('sha256', key()).update(s).digest('base64url');
/** "<user>.<time>.<signature>": proves the sign-in was started by this person in the last 10 minutes. */
export function stateFor(userId: string) { const s = `${userId}.${Date.now()}`; return `${s}.${mac(s)}`; }
export function stateUser(state: string): string | null {
  const [u, t, sig] = state.split('.');
  if (!u || !t || !sig) return null;
  const want = Buffer.from(mac(`${u}.${t}`)); const got = Buffer.from(sig);
  if (want.length !== got.length || !timingSafeEqual(want, got)) return null;
  if (Date.now() - Number(t) > 10 * 60e3) return null;
  return u;
}

/** Where Google sends people back after they allow calendar access (listed on the OAuth client in Google Cloud). */
export const redirectUri = (req: { nextUrl: { origin: string } }) => `${env('NEXT_PUBLIC_APP_URL') || req.nextUrl.origin}/api/os/connect/google/callback`;
