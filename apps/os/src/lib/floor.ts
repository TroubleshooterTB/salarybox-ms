// Factory floor: job cards, time, checks, rework, requests, problems. Labels in plain words.
type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';

export type CardStatus = 'waiting' | 'ready' | 'in_progress' | 'done' | 'cancelled';
export const CARD_STATUS: Record<CardStatus, string> = { waiting: 'Waiting for the step before', ready: 'Ready to start', in_progress: 'Being made', done: 'Done', cancelled: 'Cancelled' };
export const CARD_SHORT: Record<CardStatus, string> = { waiting: 'Waiting', ready: 'Ready', in_progress: 'Being made', done: 'Done', cancelled: 'Cancelled' };
export const CARD_TONE: Record<CardStatus, Tone> = { waiting: 'neutral', ready: 'accent', in_progress: 'warn', done: 'ok', cancelled: 'neutral' };

export interface JobCard {
  id: string; number: string; kind: 'make' | 'rework'; status: CardStatus; order_id: string | null; order_number: string | null;
  order_line_id: string | null; bom_id: string | null; route_step_id: string | null; parent_card_id: string | null; parent_number: string | null;
  work_centre_id: string; work_centre_code: string; work_centre_name: string; plant_id: string | null; plant_code: string | null; seq: number;
  description: string; note: string | null; qty: number; done_qty: number; passed_qty: number; failed_qty: number; available_qty: number;
  good_qty: number; needs_check: boolean; to_check_qty: number; priority: number; assigned_to: string | null; assigned_name: string | null;
  planned_start: string | null; due_date: string | null; late: boolean; prev_step_name: string | null; working_now: string | null;
  minutes_total: number; started_at: string | null; finished_at: string | null; cancel_reason: string | null; created_at: string;
  can_run: boolean; can_check: boolean;
}

export interface TimeLog {
  id: string; job_card_id: string; card_number: string; order_id: string | null; worker_id: string; worker_name: string;
  started_at: string; ended_at: string | null; minutes: number; pieces: number; via: 'tablet' | 'supervisor' | 'system'; note: string | null;
  kiosk_name: string | null; hour_cost: number | null; cost: number | null;
}

export interface ChecklistItem { id?: string; label: string; kind: 'pass' | 'measure' | 'photo'; min_value: number | null; max_value: number | null; unit: string | null; required: boolean }
export interface Checklist {
  id: string; name: string; work_centre_id: string; work_centre_name: string; category_id: string | null; category_name: string | null;
  is_active: boolean; note: string | null; items: ChecklistItem[]; can_edit: boolean;
}
export interface Inspection {
  id: string; job_card_id: string; card_number: string; order_number: string | null; work_centre_name: string; qty_checked: number;
  qty_passed: number; qty_failed: number; results: { label: string; ok: boolean; value?: number | null }[]; cause: string | null; note: string | null;
  inspected_by_name: string | null; created_at: string;
}

export type ReworkStatus = 'to_approve' | 'rework' | 'scrap' | 'use_as_is';
export const REWORK_STATUS: Record<ReworkStatus, string> = { to_approve: 'Waiting for a decision', rework: 'Sent for rework', scrap: 'Scrapped', use_as_is: 'Used as they are' };
export const REWORK_TONE: Record<ReworkStatus, Tone> = { to_approve: 'warn', rework: 'accent', scrap: 'bad', use_as_is: 'ok' };
export interface ReworkRequest {
  id: string; job_card_id: string; card_number: string; description: string; work_centre_id: string; work_centre_name: string;
  order_id: string | null; order_number: string | null; qty: number; cause: string | null; status: ReworkStatus; decided_by_name: string | null;
  decided_at: string | null; decision_note: string | null; rework_card_id: string | null; rework_card_number: string | null; created_at: string;
  inspected_by_name: string | null; can_decide: boolean;
}

export interface MaterialRequest {
  id: string; job_card_id: string | null; card_number: string | null; order_id: string | null; order_number: string | null;
  work_centre_name: string | null; item_name: string | null; description: string; qty: number | null; unit: string | null; note: string | null;
  status: 'open' | 'done' | 'cancelled'; requested_by_name: string | null; kiosk_name: string | null; closed_by_name: string | null;
  closed_at: string | null; close_note: string | null; created_at: string; can_close: boolean;
}

export const PROBLEM_KIND: Record<string, string> = { machine: 'Machine down', defect: 'Defect found', drawing: 'Drawing not clear', material: 'Material problem', other: 'Other problem' };
export interface Problem {
  id: string; kind: string; job_card_id: string | null; card_number: string | null; order_number: string | null; work_centre_name: string | null;
  kiosk_name: string | null; note: string | null; reported_by_name: string | null; status: 'open' | 'closed'; closed_by_name: string | null;
  closed_at: string | null; close_note: string | null; created_at: string; can_close: boolean;
}

export interface Kiosk {
  id: string; name: string; plant_id: string | null; plant_code: string | null; plant_name: string | null; work_centre_ids: string[];
  work_centre_names: string | null; lang: 'en' | 'hi' | 'mr'; is_active: boolean; has_link: boolean; last_seen_at: string | null; can_edit: boolean;
}
export const LANG: Record<string, string> = { en: 'English', hi: 'हिन्दी (Hindi)', mr: 'मराठी (Marathi)' };

export interface FloorWorker {
  id: string; full_name: string; employee_id: string | null; job_title: string | null; department: string | null; branch: string | null;
  has_badge: boolean; badge_code: string | null; badge_issued_at: string | null;
}

export type StepStatus = 'bought' | 'not_planned' | 'to_send' | 'at_vendor' | CardStatus;
export const STEP_STATUS: Record<string, string> = {
  bought: 'Bought in', not_planned: 'Not planned', to_send: 'To send out', at_vendor: 'At the vendor', ...CARD_SHORT,
};
export const STEP_TONE: Record<string, Tone> = { bought: 'neutral', not_planned: 'neutral', to_send: 'neutral', at_vendor: 'accent', ...CARD_TONE };
export interface StepProgress {
  order_id: string; order_line_id: string; line_description: string; line_qty: number; line_sort: number; route_step_id: string; seq: number;
  mode: 'in_house' | 'job_work' | 'bought'; work_centre_id: string; work_centre_name: string; note: string | null; card_id: string | null;
  card_number: string | null; card_status: CardStatus | null; done_qty: number | null; good_qty: number | null; due_date: string | null;
  finished_at: string | null; working_now: string | null; need_id: string | null; need_status: string | null; due_back: string | null;
  back_qty: number | null; step_status: string;
}

export interface CostActual {
  order_id: string; order_number: string; amount_untaxed: number | null; planned_cost: number | null; material_cost: number;
  labour_cost: number; labour_minutes: number; outside_cost: number;
}

export function pcs(n: number | null | undefined) {
  const v = Number(n || 0);
  return (Number.isInteger(v) ? String(v) : String(Math.round(v * 1000) / 1000));
}
export function hm(minutes: number | null | undefined) {
  const m = Math.round(Number(minutes || 0));
  if (m < 60) return `${m} min`;
  return `${Math.floor(m / 60)} h ${m % 60 ? (m % 60) + ' min' : ''}`.trim();
}
