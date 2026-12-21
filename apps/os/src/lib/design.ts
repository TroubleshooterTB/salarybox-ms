'use client';

// Kickoff tasks, design jobs, drawings and change requests: types and labels.

export interface TaskRow {
  id: string; order_id: string; order_number: string | null; order_ref: string | null; order_status: string;
  contact_name: string | null; site_city: string | null; brand_code: string | null; segment_code: string | null;
  department_code: string; title: string; description: string | null; assign_role: string | null; assign_role_name: string | null;
  assigned_to: string | null; assigned_name: string | null; due_at: string | null; status: 'open' | 'done' | 'skipped';
  note: string | null; done_by: string | null; done_by_name: string | null; done_at: string | null; created_at: string;
  overdue: boolean; mine: boolean; can_close: boolean; can_manage: boolean;
  lines: { description: string | null; qty: number; placement: string | null; note: string | null; dims: Record<string, unknown> | null }[];
  site_ready_date: string | null; installation_needed: boolean | null; swing_hanging: string | null;
}

export interface JobRow {
  id: string; order_id: string; order_number: string | null; order_ref: string | null; order_status: string;
  contact_name: string | null; site_city: string | null; brand_code: string | null; brand_name: string | null;
  segment_code: string | null; salesperson_id: string | null; salesperson_name: string | null;
  designer_id: string | null; designer_name: string | null; status: JobStatus; brief: string | null; due_at: string | null;
  started_at: string | null; frozen_at: string | null; frozen_by_name: string | null; reopened_count: number; created_at: string;
  overdue: boolean; line_count: number; waiting_customer: number; waiting_lead: number; open_changes: number;
  freeze_missing: string[]; can_edit: boolean; is_lead: boolean; is_sales_side: boolean;
}
export type JobStatus = 'open' | 'in_progress' | 'customer_review' | 'frozen' | 'cancelled';

export interface MaterialSet { qty: number; note: string | null; choices: { slot: string; option: string; code: string | null; image: string | null }[] }
export interface JobLine {
  id: string; job_id: string; order_line_id: string; sort: number; description: string | null; qty: number;
  dims: Record<string, unknown> | null; placement: string | null; customisation_note: string | null;
  product_name: string | null; product_code: string | null; line_brand_code: string | null;
  needs_customer_drawing: boolean; needs_technical_drawing: boolean; note: string | null; material_sets: MaterialSet[];
}

export interface OutputRow {
  id: string; job_id: string; order_line_id: string | null; kind: OutputKind; version: number; status: OutputStatus;
  note: string | null; created_at: string; created_by_name: string | null; sent_at: string | null; decided_at: string | null;
  decided_by_name: string | null; decision_method: string | null; decision_note: string | null;
  attachment_id: string; bucket: string; path: string; filename: string; mime_type: string | null;
  proof_id: string | null; proof_bucket: string | null; proof_path: string | null; proof_filename: string | null;
}
export type OutputKind = 'customer_drawing' | 'render' | 'technical_drawing' | 'other';
export type OutputStatus = 'draft' | 'sent' | 'approved' | 'declined' | 'superseded';

export interface ChangeRow {
  id: string; order_id: string; order_ref: string | null; contact_name: string | null; order_line_id: string | null;
  line_description: string | null; description: string; after_freeze: boolean; cost_note: string | null;
  status: 'open' | 'approved' | 'declined'; raised_by: string | null; raised_by_name: string | null; raised_at: string;
  decided_by: string | null; decided_by_name: string | null; decided_at: string | null; decision_note: string | null;
  can_decide: boolean;
}

export const TASK_STATUS: Record<string, string> = { open: 'Open', done: 'Done', skipped: 'Not needed' };
export const DEPARTMENT: Record<string, string> = {
  operations: 'Operations', purchase: 'Purchase', production: 'Production', logistics: 'Logistics',
  installation: 'Installation', design: 'Design', sales: 'Sales', finance: 'Accounts',
};
export const JOB_STATUS: Record<string, string> = {
  open: 'Not started', in_progress: 'In progress', customer_review: 'With the customer', frozen: 'Signed off', cancelled: 'Cancelled',
};
export const JOB_TONE: Record<string, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  open: 'neutral', in_progress: 'accent', customer_review: 'warn', frozen: 'ok', cancelled: 'bad',
};
export const OUTPUT_KIND: Record<OutputKind, string> = {
  customer_drawing: 'Customer drawing', render: '3D render', technical_drawing: 'Technical drawing', other: 'Other',
};
export const OUTPUT_STATUS: Record<OutputStatus, string> = {
  draft: 'Draft', sent: 'With the customer', approved: 'Approved', declined: 'Changes asked', superseded: 'Replaced',
};
export const OUTPUT_TONE: Record<OutputStatus, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  draft: 'neutral', sent: 'warn', approved: 'ok', declined: 'bad', superseded: 'neutral',
};
export const DECISION_METHOD: Record<string, string> = {
  whatsapp: 'WhatsApp message', email: 'Email', signed_sheet: 'Signed drawing', in_person: 'In person', internal: 'Design Lead',
};
export const CHANGE_STATUS: Record<string, string> = { open: 'Waiting for Operations', approved: 'Approved', declined: 'Declined' };

/** "Due 24 Dec", "Due today", "2 days late" */
export function dueLabel(due: string | null, closed = false): string {
  if (!due) return 'No due date';
  const d = new Date(due);
  if (closed) return 'Due ' + d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });
  const days = Math.floor((new Date(d.toDateString()).getTime() - new Date(new Date().toDateString()).getTime()) / 86400000);
  if (days === 0) return 'Due today';
  if (days === 1) return 'Due tomorrow';
  if (days < 0) return `${-days} day${days === -1 ? '' : 's'} late`;
  return 'Due ' + d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });
}

/** "W 2400 × D 900 × SH 420" from a line's dims */
export function dimsText(d: Record<string, unknown> | null | undefined): string {
  if (!d) return '';
  const order = ['l', 'length', 'w', 'width', 'd', 'depth', 'h', 'height', 'sh', 'bh', 'dia'];
  return Object.entries(d).filter(([, v]) => v != null && v !== '')
    .sort(([a], [b]) => (order.indexOf(a.toLowerCase()) + 99) % 99 - (order.indexOf(b.toLowerCase()) + 99) % 99)
    .map(([k, v]) => `${k.toUpperCase()} ${v}`).join(' × ');
}
