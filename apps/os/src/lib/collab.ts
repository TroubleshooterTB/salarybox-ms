// Collaborators: architects, interior designers, PMCs, builders, purchase managers and developers who bring clients.
// Screens never say fee or incentive for them: it is a collaboration.

export const COLLAB_KINDS: [string, string][] = [
  ['architect', 'Architect'], ['interior_designer', 'Interior designer'], ['pmc', 'PMC'],
  ['builder', 'Builder'], ['purchase_manager', 'Purchase manager'], ['developer', 'Developer'],
];
export const COLLAB_LABEL: Record<string, string> = Object.fromEntries(COLLAB_KINDS);
export const isCollabKind = (k?: string | null) => !!k && k in COLLAB_LABEL;

export const SALUTATIONS = ['Mr.', 'Mrs.', 'Ms.', 'Dr.', 'Ar.', 'ID'];

export const TOUCH_KINDS: [string, string][] = [
  ['visit', 'Visited their office'], ['meeting', 'Met at showroom'], ['call', 'Call'], ['whatsapp', 'WhatsApp'],
  ['showroom', 'Brought a client to the showroom'], ['event', 'Event'], ['gift', 'Festive gift'], ['note', 'Note'],
];
export const TOUCH_LABEL: Record<string, string> = Object.fromEntries(TOUCH_KINDS);

export interface CollaboratorRow {
  id: string; kind: string; salutation: string | null; name: string; is_company: boolean; job_title: string | null;
  city: string | null; notes: string | null; phone: string | null; email: string | null; phone_visible: boolean;
  owner_id: string | null; owner_name: string | null; meet_every_days: number | null; next_meet_on: string | null;
  meet_overdue: boolean; collaborator_id: string | null; collaborator_name: string | null;
  enquiries: number; open_enquiries: number; last_enquiry_at: string | null; orders: number; order_value: number;
  order_value_fy: number; last_order_at: string | null; touches: number; last_touch_at: string | null; created_at: string;
}

export const collabName = (c: { salutation?: string | null; name: string }) => [c.salutation, c.name].filter(Boolean).join(' ');

/** Days until (negative = overdue) a date. */
export function daysTo(d: string | null | undefined): number | null {
  if (!d) return null;
  const t = new Date(d + 'T00:00:00').getTime();
  const today = new Date(); today.setHours(0, 0, 0, 0);
  return Math.round((t - today.getTime()) / 86400000);
}

export interface WaTemplate { name: string; text: string; lang?: 'en' | 'hi' | 'mr' }
export function fillTemplate(t: string, v: Record<string, string | null | undefined>) {
  return t.replace(/\{(\w+)\}/g, (_, k) => (v[k] ?? '').toString()).replace(/\s+([,.])/g, '$1').trim();
}

export function meetText(c: { next_meet_on: string | null }) {
  const d = daysTo(c.next_meet_on);
  if (d == null) return { text: 'No meeting planned', tone: 'text-ms-muted' };
  if (d < 0) return { text: `Meeting ${-d} day${d === -1 ? '' : 's'} late`, tone: 'text-ms-bad font-semibold' };
  if (d === 0) return { text: 'Meet today', tone: 'text-ms-warn font-semibold' };
  return { text: `Meet in ${d} day${d === 1 ? '' : 's'}`, tone: 'text-ms-muted' };
}

