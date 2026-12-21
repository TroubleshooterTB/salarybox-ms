// Daily plan, skills, machines, promised dates, delay messages, priority. Labels in plain words.
type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';

export interface PlanPerson { name: string; level: Level; day: number }
export interface PlanCard {
  id: string; number: string; order_number: string | null; description: string; left: number; status: string; priority: number;
  plan_start: string; plan_finish: string; due_date: string | null; late: boolean;
}
export interface PlanCentre {
  id: string; name: string; heads: number; listed: number; minutes: number; machines_down: number; planned: number;
  backlog_days: number; open_cards: number; people: PlanPerson[]; cards: PlanCard[];
  machines: { id: string; name: string; status: MachineStatus }[];
}
export interface DailyPlan {
  day: string; today: string; planned_at: string | null; can_replan: boolean; short_pct: number; centres: PlanCentre[];
}

export type Level = 'trainee' | 'skilled' | 'expert';
export const LEVEL: Record<Level | 'none', string> = { trainee: 'Learning', skilled: 'Skilled', expert: 'Expert', none: 'Remove' };
export const LEVEL_TONE: Record<Level, Tone> = { trainee: 'warn', skilled: 'ok', expert: 'accent' };
export interface Skill {
  id: string; profile_id: string; full_name: string; employee_id: string | null; department: string | null; work_centre_id: string;
  work_centre_name: string; level: Level | null; is_home: boolean; proposed_level: Level | 'none' | null; proposed_home: boolean | null;
  proposed_at: string | null; proposed_by_name: string | null; proposal_note: string | null; approved_at: string | null;
  approved_by_name: string | null; can_approve: boolean;
}
export interface CentreTime {
  work_centre_id: string; work_centre_name: string; sort: number; id: string | null; category_id: string | null; category_name: string | null;
  minutes_per_piece: number | null; note: string | null; actual_minutes: number | null; can_edit: boolean;
}

export type MachineStatus = 'running' | 'down' | 'retired';
export const MACHINE_STATUS: Record<MachineStatus, string> = { running: 'Running', down: 'Down', retired: 'No longer used' };
export const MACHINE_TONE: Record<MachineStatus, Tone> = { running: 'ok', down: 'bad', retired: 'neutral' };
export interface ServicePlan {
  id: string; task: string; every_days: number | null; every_hours: number | null; last_done_on: string | null; last_done_hours: number | null;
  is_active: boolean; due_on: string | null; hours_left: number | null;
}
export interface Machine {
  id: string; code: string; name: string; work_centre_id: string | null; work_centre_name: string | null; plant_id: string | null;
  plant_code: string | null; make: string | null; model: string | null; serial_no: string | null; bought_on: string | null;
  status: MachineStatus; hours_run: number; note: string | null; down_since: string | null; plans: ServicePlan[];
  next_service: string | null; down_hours_90: number | null; breakdowns_year: number; cost_year: number | null;
  can_edit: boolean; can_record: boolean;
}
export const EVENT_KIND: Record<string, string> = { breakdown: 'Breakdown', service: 'Service done', repair: 'Repaired', hours: 'Hours reading' };
export interface MachineEvent {
  id: string; machine_id: string; kind: string; plan_task: string | null; problem_id: string | null; started_at: string; ended_at: string | null;
  hours_reading: number | null; cost: number | null; vendor_name: string | null; note: string | null; created_by_name: string | null; created_at: string;
}

export interface CoatingNeed {
  id: string; order_id: string | null; order_number: string | null; contact_name: string | null; description: string; qty: number; unit: string;
  shade: string; send_by: string | null; due_back: string | null; status: string; vendor_id: string | null; vendor_name: string | null;
  order_priority: string | null; promised_date: string | null; ready_qty: number; late_to_send: boolean;
}

export type Priority = 'normal' | 'requested' | 'high';
export const PRIORITY: Record<Priority, string> = { normal: 'Normal', requested: 'Priority asked for', high: 'Priority order' };
export interface OrderPromise {
  order_id: string; number: string | null; status: string; salesperson_id: string | null; salesperson_name: string | null; contact_name: string | null;
  promised_date: string | null; promise_note: string | null; promise_set_by_name: string | null; forecast_date: string | null;
  forecast_reason: string | null; forecast_at: string | null; days_late: number | null; priority: Priority; priority_reason: string | null;
  priority_requested_at: string | null; priority_requested_by_name: string | null; priority_decided_at: string | null;
  priority_decided_by_name: string | null; priority_note: string | null; open_notice_id: string | null; can_request: boolean; can_decide: boolean;
}
export const NOTICE_STATUS: Record<string, string> = { draft: 'To send', sent: 'Message sent', called: 'Customer called', changed: 'Date changed', dismissed: 'No message needed' };
export const NOTICE_TONE: Record<string, Tone> = { draft: 'warn', sent: 'ok', called: 'ok', changed: 'accent', dismissed: 'neutral' };
export interface DelayNotice {
  id: string; order_id: string; order_number: string | null; contact_name: string | null; contact_phone_raw: string | null;
  salesperson_id: string | null; salesperson_name: string | null; promised_date: string | null; forecast_date: string; reason: string | null;
  message: string | null; status: string; handled_at: string | null; handled_by_name: string | null; handled_note: string | null;
  escalated_at: string | null; created_at: string; can_handle: boolean; phone_visible: boolean;
}

export function hours(min: number | null | undefined) {
  const h = (Number(min) || 0) / 60;
  return `${h >= 10 ? Math.round(h) : Math.round(h * 10) / 10} h`;
}
export function dayLabel(d: string, today: string) {
  const diff = Math.round((new Date(d).getTime() - new Date(today).getTime()) / 86400000);
  if (diff === 0) return 'Today';
  if (diff === 1) return 'Tomorrow';
  return new Date(d).toLocaleDateString('en-IN', { weekday: 'short', day: 'numeric', month: 'short' });
}
export function addDays(d: string, n: number) {
  const x = new Date(d + 'T00:00:00'); x.setDate(x.getDate() + n);
  return `${x.getFullYear()}-${String(x.getMonth() + 1).padStart(2, '0')}-${String(x.getDate()).padStart(2, '0')}`;
}
