// Google Calendar invites for interviews and customer visits. The queue is filled by the database whenever one is
// booked, moved or cancelled; syncCalendar() works through it. Each event goes on the calendar of the person doing it
// (the interviewer or the salesperson), once they have connected Google on their My page; people who have not are
// covered by the company calendar (GOOGLE_CALENDAR_REFRESH_TOKEN) if that is set, else their invites wait.
// Guests get Google's own invite email (GoDaddy addresses too).
import type { SupabaseClient } from '@supabase/supabase-js';
import { call, env, mark } from './common';
import { googleAccess, googleClientReady, googleReady, googleToken } from './google';
import { open, secretReady } from './secret';

const TOKEN = 'GOOGLE_CALENDAR_REFRESH_TOKEN';
const companyReady = () => googleReady(TOKEN);
/** Ready if the company calendar is set, or people can connect their own. */
export const calendarReady = () => companyReady() || (googleClientReady() && secretReady());
export const personalReady = () => googleClientReady() && secretReady();
const TZ = 'Asia/Kolkata';

interface Pending { id: string; entity_type: string; google_event_id: string | null; cancelled: boolean;
  event: { title: string; start: string; end: string; location: string | null; description: string; attendees: string[] | null } | null }

/** The access token for a person's own calendar (null: not connected), or the company calendar for null. */
async function tokenFor(db: SupabaseClient, user: string | null): Promise<string | null> {
  if (!user) return companyReady() ? googleToken(TOKEN) : null;
  if (!personalReady()) return null;
  const { data } = await db.from('user_google_accounts').select('token_enc').eq('user_id', user).maybeSingle();
  if (!data?.token_enc) return null;
  try { return await googleAccess(open(data.token_enc), `user:${user}`); }
  catch (e) {
    await db.from('user_google_accounts').update({ last_error: (e as Error).message.slice(0, 300), last_error_at: new Date().toISOString() }).eq('user_id', user);
    throw e;
  }
}

export async function syncCalendar(db: SupabaseClient, limit = 40) {
  if (!calendarReady()) return { skipped: 'not set up' };
  const { data: cal } = await db.from('os_settings').select('value').eq('key', 'calendar.id').maybeSingle();
  const companyCal = String(cal?.value || 'primary');
  const { data, error } = await db.rpc('os_calendar_pending', { p_limit: limit });
  if (error) return { error: error.message };
  const rows = (data || []) as Pending[];
  if (!rows.length) return { done: 0, failed: 0 };
  const { data: own } = await db.rpc('os_calendar_owners', { p_ids: rows.map((r) => r.id) });
  const owners = (own || {}) as Record<string, { owner: string | null; held_by: string | null }>;
  let done = 0, failed = 0, waiting = 0;
  for (const p of rows) {
    try {
      const o = owners[p.id] || { owner: null, held_by: null };
      // Whose calendar it should be on now: the person's own when connected, else the company calendar.
      const ownTok = o.owner ? await tokenFor(db, o.owner) : null;
      const holder = ownTok ? o.owner : null;
      const tok = ownTok || await tokenFor(db, null);
      let eventId = p.google_event_id;
      // Moved to another calendar (a new person, or they connected Google): remove it from where it was.
      if (eventId && (o.held_by ?? null) !== holder) {
        const oldTok = await tokenFor(db, o.held_by ?? null).catch(() => null);
        if (oldTok) {
          const oldBase = `https://www.googleapis.com/calendar/v3/calendars/${encodeURIComponent(o.held_by ? 'primary' : companyCal)}/events`;
          await call(`${oldBase}/${encodeURIComponent(eventId)}?sendUpdates=all`, { method: 'DELETE', headers: { Authorization: `Bearer ${oldTok}` } }).catch(() => null);
        }
        eventId = null;
      }
      if (!tok) { waiting++; continue; }      // nobody's calendar to put it on yet: try again on the next run
      const h = { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json' };
      const base = `https://www.googleapis.com/calendar/v3/calendars/${encodeURIComponent(holder ? 'primary' : companyCal)}/events`;
      if (p.cancelled || !p.event) {
        if (eventId) await call(`${base}/${encodeURIComponent(eventId)}?sendUpdates=all`, { method: 'DELETE', headers: h }).catch((e: Error) => { if (!/^(404|410)/.test(e.message)) throw e; });
      } else {
        const body = JSON.stringify({
          summary: p.event.title, location: p.event.location || undefined, description: p.event.description,
          start: { dateTime: p.event.start, timeZone: TZ }, end: { dateTime: p.event.end, timeZone: TZ },
          attendees: (p.event.attendees || []).filter(Boolean).map((email) => ({ email })),
          reminders: { useDefault: true }, extendedProperties: { private: { erp: `${p.entity_type}:${p.id}` } },
        });
        const r = eventId
          ? await call<{ id: string }>(`${base}/${encodeURIComponent(eventId)}?sendUpdates=all`, { method: 'PATCH', headers: h, body })
          : await call<{ id: string }>(`${base}?sendUpdates=all`, { method: 'POST', headers: h, body });
        eventId = r.id;
      }
      await db.rpc('os_calendar_held', { p_id: p.id, p_user: holder });
      await db.rpc('os_calendar_done', { p_id: p.id, p_event_id: eventId, p_ok: true });
      done++;
    } catch (e) {
      failed++;
      await db.rpc('os_calendar_done', { p_id: p.id, p_event_id: null, p_ok: false, p_error: (e as Error).message });
      await mark(db, 'google_calendar', false, (e as Error).message);
    }
  }
  if (done && !failed) await mark(db, 'google_calendar', true);
  return { done, failed, waiting, company: !!env(TOKEN) };
}
