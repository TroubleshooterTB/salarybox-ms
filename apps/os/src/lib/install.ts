// Installation jobs, teams, customer reports and the customer link: shared types and plain-word labels.

export interface CheckItem { item: string; done: boolean }
export interface JobItem { name: string; qty: number; note?: string | null }

export interface Installation {
  id: string; order_id: string; order_number: string | null; order_status: string; contact_name: string | null;
  site_address: string | null; site_city: string | null; site_pincode: string | null; site_contact_name: string | null;
  site_contact_phone: string | null; site_access: string | null; site_notes: string | null; swing_hanging: string | null;
  salesperson_id: string | null; salesperson_name: string | null; promised_date: string | null; ready_at: string | null;
  dispatched_at: string | null; delivered_at: string | null;
  status: InstallStatus; site_check: SiteCheck; site_check_note: string | null; site_check_at: string | null;
  team_id: string | null; team_name: string | null; team_kind: 'own' | 'contractor' | null; team_phone: string | null;
  scheduled_on: string | null; slot: Slot | null; plan_note: string | null; planned_at: string | null; customer_told_at: string | null;
  arrived_at: string | null; arrived_lat: number | null; arrived_lng: number | null; checklist: CheckItem[];
  done_at: string | null; signed_by_name: string | null; photo_consent: boolean | null; done_note: string | null; done_by_name: string | null;
  cancel_reason: string | null; created_at: string; items: JobItem[]; boxes: number; open_issues: number;
  can_plan: boolean; can_act: boolean; is_mine: boolean;
}

export interface Team {
  id: string; name: string; kind: 'own' | 'contractor'; lead_id: string | null; lead_name: string | null; member_ids: string[];
  members: { id: string; name: string }[]; contractor_id: string | null; contractor_name: string | null; phone: string | null;
  area: string | null; is_active: boolean; can_edit: boolean;
}

export interface CustomerReport {
  id: string; order_id: string; order_number: string | null; contact_name: string | null; site_city: string | null;
  salesperson_id: string | null; salesperson_name: string | null; installation_id: string | null;
  kind: 'feedback' | 'damage' | 'install_issue'; rating: number | null; body: string | null; source: string; reporter_name: string | null;
  status: 'open' | 'handled'; handled_at: string | null; handled_by_name: string | null; handled_note: string | null; created_at: string; files: number;
}

export type InstallStatus = 'to_plan' | 'planned' | 'on_site' | 'done' | 'cancelled';
export type SiteCheck = 'not_needed' | 'needed' | 'ok' | 'failed';
export type Slot = 'morning' | 'afternoon' | 'full_day';

export const INSTALL_STATUS: Record<InstallStatus, { label: string; tone: 'neutral' | 'ok' | 'warn' | 'bad' | 'accent' }> = {
  to_plan: { label: 'To plan', tone: 'warn' },
  planned: { label: 'Planned', tone: 'accent' },
  on_site: { label: 'At site', tone: 'accent' },
  done: { label: 'Installed', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};
export const SITE_CHECK: Record<SiteCheck, string> = {
  not_needed: 'No site check needed', needed: 'Site check needed', ok: 'Site checked: ready', failed: 'Site not ready',
};
export const SLOT: Record<Slot, string> = { morning: 'Morning', afternoon: 'Afternoon', full_day: 'Full day' };
export const REPORT_KIND: Record<CustomerReport['kind'], string> = {
  feedback: 'Rating', damage: 'Damage after delivery', install_issue: 'Problem at installation',
};

/** Monday of the week that holds `d` (dates as YYYY-MM-DD, local). */
export function weekStart(d: Date) {
  const x = new Date(d.getFullYear(), d.getMonth(), d.getDate());
  const wd = (x.getDay() + 6) % 7;
  x.setDate(x.getDate() - wd);
  return x;
}
export const ymd = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
export const addDays = (d: Date, n: number) => { const x = new Date(d); x.setDate(x.getDate() + n); return x; };
export const dayLabel = (iso: string | null | undefined) =>
  iso ? new Date(iso + (iso.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' }) : '—';

/** The WhatsApp message telling the customer their installation date. */
export function installMessage(j: Pick<Installation, 'contact_name' | 'order_number' | 'scheduled_on' | 'slot' | 'team_name'>, link?: string) {
  const name = (j.contact_name || '').split(' ')[0] || 'there';
  return `Hello ${name}, your installation for order ${j.order_number || ''} is planned on ${dayLabel(j.scheduled_on)}` +
    `${j.slot ? ' (' + SLOT[j.slot].toLowerCase() + ')' : ''}. Our team${j.team_name ? ' (' + j.team_name + ')' : ''} will call before coming.` +
    `${link ? ' Follow your order here: ' + link : ''} – Minimal Stroke`;
}

/** Messages a salesperson sends the customer at each stage, with their order link. */
export function stageMessage(stage: 'link' | 'ready' | 'dispatched' | 'delivered', name: string | null, number: string | null, link: string) {
  const n = (name || '').split(' ')[0] || 'there';
  const t = {
    link: `Hello ${n}, you can follow your order ${number || ''} here: ${link}`,
    ready: `Hello ${n}, good news: your order ${number || ''} is ready at our factory. See the balance and how to pay here: ${link}`,
    dispatched: `Hello ${n}, your order ${number || ''} is on the way. Vehicle and driver details: ${link}`,
    delivered: `Hello ${n}, thank you for choosing us. Your warranty card, care guide and invoice for order ${number || ''} are here: ${link}`,
  }[stage];
  return `${t} – Minimal Stroke`;
}
