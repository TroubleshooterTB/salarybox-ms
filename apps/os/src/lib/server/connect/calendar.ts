// Google Calendar invites for interviews and customer visits. The queue is filled by the database whenever one is
// booked, moved or cancelled; sync() works through it. Guests get Google's own invite email (GoDaddy addresses too).
import type { SupabaseClient } from '@supabase/supabase-js';
import { call, mark } from './common';
import { googleReady, googleToken } from './google';

const TOKEN = 'GOOGLE_CALENDAR_REFRESH_TOKEN';
export const calendarReady = () => googleReady(TOKEN);
const TZ = 'Asia/Kolkata';

interface Pending { id: string; entity_type: string; google_event_id: string | null; cancelled: boolean;
  event: { title: string; start: string; end: string; location: string | null; description: string; attendees: string[] | null } | null }

export async function syncCalendar(db: SupabaseClient, limit = 40) {
  if (!calendarReady()) return { skipped: 'not set up' };
  const { data: cal } = await db.from('os_settings').select('value').eq('key', 'calendar.id').maybeSingle();
  const calId = encodeURIComponent(String(cal?.value || 'primary'));
  const { data, error } = await db.rpc('os_calendar_pending', { p_limit: limit });
  if (error) return { error: error.message };
  let done = 0, failed = 0;
  for (const p of (data || []) as Pending[]) {
    try {
      const h = { Authorization: `Bearer ${await googleToken(TOKEN)}`, 'Content-Type': 'application/json' };
      const base = `https://www.googleapis.com/calendar/v3/calendars/${calId}/events`;
      let eventId = p.google_event_id;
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
      await db.rpc('os_calendar_done', { p_id: p.id, p_event_id: eventId, p_ok: true });
      done++;
    } catch (e) {
      failed++;
      await db.rpc('os_calendar_done', { p_id: p.id, p_event_id: null, p_ok: false, p_error: (e as Error).message });
      await mark(db, 'google_calendar', false, (e as Error).message);
    }
  }
  if (done && !failed) await mark(db, 'google_calendar', true);
  return { done, failed };
}
