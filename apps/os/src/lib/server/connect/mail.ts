// Reads company mailboxes. Gmail (Google Workspace) mailboxes use Google sign-in: the mailbox's setting holds that
// account's refresh token. GoDaddy and other mailboxes use IMAP with an app password in the mailbox's setting.
// Each run reads only new mail (at most 25 per mailbox), from the last message it saw.
import type { SupabaseClient } from '@supabase/supabase-js';
import { ImapFlow } from 'imapflow';
import { simpleParser } from 'mailparser';
import { call, env } from './common';
import { googleReady, googleToken } from './google';

export interface Mailbox { code: string; kind: string; address: string; provider: 'gmail' | 'imap'; imap_host: string | null; imap_port: number | null;
  username: string | null; secret_env: string; enabled: boolean; cursor: string | null }
interface Mail { message_id: string; thread_key?: string | null; from_name: string | null; from_email: string | null; subject: string | null; body: string;
  received_at: string | null; attachments: { name: string; size: number }[] }

const MAX = 25;
const clean = (s: string) => s.replace(/\r/g, '').replace(/\n{3,}/g, '\n\n').trim().slice(0, 20000);
export const mailboxReady = (m: Pick<Mailbox, 'provider' | 'secret_env'>) => (m.provider === 'gmail' ? googleReady(m.secret_env) : !!env(m.secret_env));

async function readImap(m: Mailbox): Promise<{ mails: Mail[]; cursor: string | null }> {
  const client = new ImapFlow({ host: m.imap_host || 'imap.secureserver.net', port: m.imap_port || 993, secure: true,
    auth: { user: m.username || m.address, pass: env(m.secret_env) }, logger: false });
  await client.connect();
  const mails: Mail[] = [];
  let last = Number(m.cursor || 0);
  const lock = await client.getMailboxLock('INBOX');
  try {
    const uids = last ? await client.search({ uid: `${last + 1}:*` }, { uid: true })
      : await client.search({ since: new Date(Date.now() - 2 * 86400e3) }, { uid: true });
    const pick = (uids || []).filter((u) => u > last).sort((a, b) => a - b).slice(0, MAX);
    for (const uid of pick) {
      const msg = await client.fetchOne(String(uid), { source: true }, { uid: true });
      if (!msg || !msg.source) continue;
      const p = await simpleParser(msg.source);
      const from = p.from?.value?.[0];
      mails.push({ message_id: p.messageId || `uid:${uid}`, thread_key: (p.inReplyTo as string) || p.messageId || null, from_name: from?.name || null,
        from_email: from?.address || null, subject: p.subject || null, body: clean(p.text || ''), received_at: p.date ? p.date.toISOString() : null,
        attachments: (p.attachments || []).map((a) => ({ name: a.filename || 'file', size: a.size })) });
      last = Math.max(last, uid);
    }
  } finally { lock.release(); await client.logout().catch(() => {}); }
  return { mails, cursor: last ? String(last) : m.cursor };
}

type GPart = { mimeType?: string; filename?: string; body?: { data?: string; size?: number }; parts?: GPart[] };
const b64 = (s?: string) => (s ? Buffer.from(s.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8') : '');
function gText(p: GPart): string {
  if (p.mimeType === 'text/plain' && p.body?.data) return b64(p.body.data);
  for (const c of p.parts || []) { const t = gText(c); if (t) return t; }
  if (p.mimeType === 'text/html' && p.body?.data) return b64(p.body.data).replace(/<style[\s\S]*?<\/style>/gi, '').replace(/<[^>]+>/g, ' ').replace(/&nbsp;/g, ' ');
  return '';
}
const gFiles = (p: GPart): { name: string; size: number }[] => [
  ...(p.filename ? [{ name: p.filename, size: p.body?.size || 0 }] : []), ...(p.parts || []).flatMap(gFiles)];

async function readGmail(m: Mailbox): Promise<{ mails: Mail[]; cursor: string | null }> {
  const h = { Authorization: `Bearer ${await googleToken(m.secret_env)}` };
  const since = Number(m.cursor || 0) || Math.floor(Date.now() / 1000) - 2 * 86400;
  const list = await call<{ messages?: { id: string }[] }>(
    `https://gmail.googleapis.com/gmail/v1/users/me/messages?maxResults=${MAX}&q=${encodeURIComponent(`in:inbox after:${since}`)}`, { headers: h });
  const mails: Mail[] = [];
  let newest = since;
  for (const { id } of (list.messages || []).reverse()) {
    const g = await call<{ id: string; threadId: string; internalDate: string; payload: GPart & { headers: { name: string; value: string }[] } }>(
      `https://gmail.googleapis.com/gmail/v1/users/me/messages/${id}?format=full`, { headers: h });
    const hd = (n: string) => g.payload.headers.find((x) => x.name.toLowerCase() === n)?.value || '';
    const fromRaw = hd('from');
    const email = (fromRaw.match(/<([^>]+)>/)?.[1] || fromRaw).trim();
    mails.push({ message_id: hd('message-id') || `gmail:${g.id}`, thread_key: `gmail:${g.threadId}`, from_name: fromRaw.replace(/<[^>]+>/, '').replace(/"/g, '').trim() || null,
      from_email: email || null, subject: hd('subject') || null, body: clean(gText(g.payload)), received_at: new Date(Number(g.internalDate)).toISOString(),
      attachments: gFiles(g.payload) });
    newest = Math.max(newest, Math.floor(Number(g.internalDate) / 1000));
  }
  return { mails, cursor: String(newest) };
}

export async function pollMailboxes(db: SupabaseClient, only?: string) {
  let q = db.from('mailboxes').select('*').eq('enabled', true);
  if (only) q = q.eq('code', only);
  const { data, error } = await q;
  if (error) return { error: error.message };
  const out: Record<string, unknown> = {};
  for (const m of (data || []) as Mailbox[]) {
    if (!mailboxReady(m)) { out[m.code] = 'password or sign-in not saved on the server'; continue; }
    try {
      const { mails, cursor } = m.provider === 'gmail' ? await readGmail(m) : await readImap(m);
      let added = 0;
      for (const mail of mails) {
        const r = await db.rpc('os_mail_receive', { p_code: m.code, p: mail });
        if (!r.error) added++;
      }
      await db.rpc('os_mailbox_cursor', { p_code: m.code, p_cursor: cursor, p_ok: true });
      out[m.code] = added;
    } catch (e) {
      await db.rpc('os_mailbox_cursor', { p_code: m.code, p_cursor: null, p_ok: false, p_error: (e as Error).message });
      out[m.code] = { error: (e as Error).message };
    }
  }
  return out;
}
