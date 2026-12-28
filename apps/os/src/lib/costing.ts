'use client';

// Costing: rate master, cost sheets, costing requests. Types and labels for the screens.
// Costs, rates and margins are readable only by costing staff (row-level security and guarded functions);
// Sales screens read costing_request_list, which carries the price and never the cost.

import { allRows } from '@/lib/allRows';
export type ReqStatus = 'new' | 'in_progress' | 'need_info' | 'waiting_approval' | 'costed' | 'approved' | 'cancelled';
export const REQ_STATUS: Record<ReqStatus, string> = {
  new: 'New', in_progress: 'In progress', need_info: 'Waiting for Sales', waiting_approval: 'With GM / MD',
  costed: 'Price ready', approved: 'Price approved', cancelled: 'Cancelled',
};
export const REQ_TONE: Record<ReqStatus, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  new: 'accent', in_progress: 'accent', need_info: 'warn', waiting_approval: 'warn', costed: 'ok', approved: 'ok', cancelled: 'bad',
};
export const SHEET_STATUS: Record<string, string> = {
  draft: 'Draft', submitted: 'With GM / MD', approved: 'Approved', superseded: 'Old version', rejected: 'Sent back',
};
export const SHEET_TONE: Record<string, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  draft: 'neutral', submitted: 'warn', approved: 'ok', superseded: 'neutral', rejected: 'bad',
};
export const MATERIAL_KIND: Record<string, string> = {
  metal: 'Metal', weave: 'Wicker / rope', fabric: 'Fabric', process: 'Process', labour: 'Labour', other: 'Other',
};
export const UNITS = ['kg', 'm', 'pc', 'sqft', 'set', 'lot'];
export const MATERIAL_FIELDS: [string, string][] = [
  ['frame', 'Frame'], ['weave', 'Wicker / rope'], ['fabric', 'Fabric'], ['finish', 'Finish / coating'], ['top', 'Top (glass / stone / wood)'],
  ['cushion', 'Cushion'],
];
export const DIM_FIELDS: [string, string][] = [['w', 'W'], ['d', 'D'], ['h', 'H'], ['sh', 'SH'], ['bh', 'BH'], ['dia', 'Dia']];

export interface RequestRow {
  id: string; number: string; status: ReqStatus; title: string; brand_id: string | null; brand_code: string | null;
  lead_id: string | null; lead_title: string | null; contact_name: string | null; quote_id: string | null; quote_number: string | null;
  base_product_id: string | null; base_product_name: string | null; base_product_code: string | null; similar_to: string | null;
  dims: Record<string, string>; dims_text: string | null; qty: number; materials: Record<string, string>; notes: string | null;
  required_by: string | null; urgent: boolean; expected_discount_pct: number | null; requested_by: string; requested_by_name: string | null;
  assigned_to: string | null; assigned_name: string | null; engineer_id: string | null; engineer_name: string | null;
  due_at: string | null; paused_at: string | null; overdue: boolean; unit_mrp: number | null; price_note: string | null;
  priced_at: string | null; used_quote_id: string | null; used_quote_number: string | null; used_at: string | null;
  cancel_reason: string | null; created_at: string; updated_at: string; sheet_id: string | null;
  mine: boolean; can_cancel: boolean; can_use: boolean; is_sales_side: boolean; is_costing: boolean;
}

export interface QueueRow {
  id: string; number: string; status: ReqStatus; title: string; brand_code: string | null; qty: number; urgent: boolean;
  required_by: string | null; due_at: string | null; paused_at: string | null; overdue: boolean; escalation_level: number;
  requested_by_name: string | null; assigned_to: string | null; assigned_name: string | null; engineer_id: string | null;
  engineer_name: string | null; sheet_id: string | null; unit_cost: number | null; suggested_mrp: number | null;
  offered_unit_mrp: number | null; margin_pct: number | null; floor_pct: number | null; approval_reason: string | null;
  expected_discount_pct: number | null; priced_at: string | null; turnaround_hours: number | null; created_at: string;
  mine: boolean; tagged_me: boolean;
}

export interface EventRow { id: string; request_id: string; kind: string; body: string | null; internal: boolean; created_by_name: string | null; created_at: string }
export const EVENT_LABEL: Record<string, string> = {
  created: 'Asked for costing', assigned: 'Assigned', tagged: 'Production Engineer tagged', started: 'Cost sheet started',
  need_info: 'Asked Sales for details', info_given: 'Sales answered', comment: 'Comment', priced: 'Priced',
  to_approval: 'Sent to GM / MD', approved: 'Price approved', declined: 'Price sent back', cancelled: 'Cancelled',
  used: 'Added to quotation', escalated: 'Escalated', overdue: 'Overdue',
};

export interface SheetLine {
  id?: string; line_type: 'material' | 'fixed'; sort?: number;
  material_id?: string | null; code?: string | null; name?: string | null; unit?: string | null; kind?: string | null;
  qty?: number | null; wastage_pct?: number | null; wastage_override?: number | null; rate?: number | null; total_qty?: number | null;
  head_code?: string | null; cost?: number | null; note?: string | null;
}
export interface Channel { code: string; name: string; discount_pct: number; extra_loss_pct: number | null; net: number; margin_pct: number | null; net_current: number | null; margin_current: number | null }
export interface SheetView {
  id: string; family_id: string; version: number; kind: 'standard' | 'custom'; source: string; status: string;
  name: string; type_label: string | null; size_label: string | null; dims: Record<string, string>; product_id: string | null;
  brand_id: string | null; category_id: string | null; price_group: string | null; image_path: string | null; notes: string | null;
  lines: SheetLine[]; material_cost: number; fixed_cost: number; total_cost: number; factory_expense: number; transport: number;
  grand_total: number; unit_cost: number; multiplier: number; price: number; gst_pct: number; suggested_mrp: number;
  current_mrp: number | null; margin_at_mrp: number | null; margin_at_current_mrp: number | null; floor_pct: number | null;
  channels: Channel[]; missing_rates: number; approved_unit_cost: number | null; approved_mrp: number | null; variance: number | null;
  excel_total: number | null; excel_grand_total: number | null; excel_price: number | null; zoho_cost: string | null; suggested_price_ref: string | null;
  approved_at: string | null; decision_note: string | null; submitted_at: string | null;
  product: { id: string; name: string; code: string | null; mrp: number | null } | null;
  brand_code: string | null; category_name: string | null; request: { id: string; number: string; status: string } | null;
  versions: { id: string; version: number; status: string; unit_cost: number; approved_unit_cost: number | null; approved_mrp: number | null; approved_at: string | null; created_at: string }[];
  price_changes: { id: string; old_mrp: number | null; new_mrp: number; effective_on: string; status: string }[];
  can_edit: boolean; can_submit: boolean; can_decide: boolean; can_new_version: boolean; can_price_change: boolean; is_top_exec: boolean;
}

export interface SheetListRow {
  id: string; family_id: string; version: number; kind: string; source: string; status: string; name: string; type_label: string | null;
  size_label: string | null; product_id: string | null; product_name: string | null; product_code: string | null; current_mrp: number | null;
  brand_code: string | null; category_name: string | null; price_group: string | null; image_path: string | null;
  total_cost: number; unit_cost: number; suggested_mrp: number; approved_unit_cost: number | null; approved_mrp: number | null;
  variance: number | null; margin_at_mrp: number | null; excel_total: number | null; excel_diff: number | null;
  needs_product_link: boolean; updated_at: string;
}

export interface MaterialRow {
  id: string; code: string; name: string; kind: string; unit: string; wastage_pct: number | null; wastage_used: number;
  is_active: boolean; notes: string | null; rate: number | null; rate_from: string | null; proposed: number; sheet_count: number;
  cost_group?: CostGroup | null; is_one_off?: boolean;
}
// the cost accountant's sheet: material columns in this order, then the cost heads in their own order
export type CostGroup = 'al' | 'ms' | 'ss' | 'wicker' | 'rope' | 'fabric';
export const COST_GROUPS: { code: CostGroup; label: string; unit: string }[] = [
  { code: 'al', label: 'Aluminium', unit: 'kg' }, { code: 'ms', label: 'Mild steel (MS)', unit: 'kg' }, { code: 'ss', label: 'Stainless steel (SS)', unit: 'kg' },
  { code: 'wicker', label: 'Wicker', unit: 'kg' }, { code: 'rope', label: 'Rope', unit: 'kg' }, { code: 'fabric', label: 'Fabric', unit: 'm' },
];
export interface RateRow {
  id: string; material_id: string; material_code: string; material_name: string; unit: string; rate: number; effective_from: string;
  status: 'proposed' | 'approved' | 'rejected'; note: string | null; proposed_by_name: string | null; proposed_at: string;
  decided_by_name: string | null; decided_at: string | null; decision_note: string | null; applied_at: string | null; current_rate: number | null;
}

export const pct = (n: number | null | undefined, d = 1) => (n == null || Number.isNaN(Number(n)) ? '—' : `${Number(n).toFixed(d)}%`);
export const rupees = (n: number | null | undefined) =>
  n == null ? '—' : '₹' + Math.round(Number(n)).toLocaleString('en-IN');

/** "4 h left", "3 h late", "Paused" */
export function slaLabel(due: string | null, paused: string | null, closed = false): { text: string; tone: 'ok' | 'warn' | 'bad' | 'neutral' } {
  if (closed) return { text: 'Done', tone: 'ok' };
  if (paused) return { text: 'Paused: waiting for Sales', tone: 'neutral' };
  if (!due) return { text: 'No target', tone: 'neutral' };
  const h = (new Date(due).getTime() - Date.now()) / 3600000;
  if (h < 0) return { text: `${Math.ceil(-h)} h late`, tone: 'bad' };
  if (h < 4) return { text: `${Math.max(1, Math.floor(h))} h left`, tone: 'warn' };
  return { text: `${Math.floor(h)} h left`, tone: 'ok' };
}

export const isOpenReq = (s: ReqStatus) => s === 'new' || s === 'in_progress' || s === 'need_info';

/** Every row of the material list (costing grades and store items), read in pages: live has more than 1,000. */
export function allMaterials<T = MaterialRow>(cols = '*', activeOnly = false): Promise<T[]> {
  return allRows<T>('cost_material_list', cols, activeOnly ? { is_active: true } : {}, ['kind', 'name', 'id']);
}
