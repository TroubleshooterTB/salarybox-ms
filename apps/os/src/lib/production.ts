'use client';

// Production planning (BOM, routes, work centres) and new product development: types and labels.

export type BomStatus = 'none' | 'draft' | 'checked' | 'locked' | 'superseded';
export type Mode = 'in_house' | 'job_work' | 'bought';

export interface ProdOrderRow {
  id: string; number: string | null; order_kind: 'customer' | 'prototype' | 'exhibition'; status: string;
  design_status: string | null; bom_status: BomStatus; brand_id: string | null; brand_code: string | null;
  contact_name: string | null; released_at: string | null; design_frozen_at: string | null;
  bom_count: number; draft_count: number; issue_count: number; check_due_at: string | null;
  check_assigned_to: string | null; npd_idea_id: string | null;
}

export interface BomRow {
  id: string; order_id: string; order_number: string | null; order_kind: string; order_status: string;
  design_status: string | null; bom_status: BomStatus; brand_id: string | null; brand_code: string | null;
  contact_name: string | null; order_line_id: string; line_sort: number; line_description: string | null;
  line_qty: number; line_dims: Record<string, unknown> | null; customisation_note: string | null;
  product_id: string | null; product_name: string | null; product_code: string | null; product_image: string | null;
  version: number; status: BomStatus; source_sheet_id: string | null; sheet_name: string | null; sheet_type: string | null;
  route_template_id: string | null; route_template_name: string | null; issues: string[]; note: string | null;
  drafted_at: string | null; checked_by: string | null; checked_by_name: string | null; checked_at: string | null;
  locked_by: string | null; locked_by_name: string | null; locked_at: string | null; reopened_reason: string | null;
  line_count: number; step_count: number; check_due_at: string | null; can_edit: boolean; can_reopen: boolean;
}

export interface BomVersion {
  id: string; order_line_id: string; version: number; status: BomStatus; is_current: boolean;
  drafted_at: string | null; checked_at: string | null; locked_at: string | null; reopened_reason: string | null;
}

export interface BomLine {
  id: string; bom_id: string; sort: number; kind: 'material' | 'bought' | 'shade'; material_id: string | null;
  material_code: string | null; material_name: string | null; material_kind: string | null; head_code: string | null;
  head_name: string | null; description: string | null; finish_option_id: string | null; shade_code: string | null;
  shade_name: string | null; shade_family: string | null; shade_image: string | null; shade_maker: string | null;
  slot_key: string | null; slot_name: string | null; material_set_id: string | null; set_label: string | null;
  set_qty: number; qty_per_unit: number | null; wastage_pct: number | null; total_qty: number | null;
  unit: string | null; note: string | null;
}

export interface RouteStep {
  id: string; bom_id: string; seq: number; work_centre_id: string; work_centre_code: string; work_centre_name: string;
  mode: Mode; plant_id: string | null; plant_code: string | null; planned_days: number; note: string | null;
}

export interface MaterialNeed {
  order_id: string; order_number: string | null; bom_status: BomStatus; kind: string; material_id: string | null;
  material_name: string | null; head_code: string | null; item_name: string | null; finish_option_id: string | null;
  shade_code: string | null; shade_name: string | null; unit: string | null; total_qty: number; locked: boolean;
}

export interface WorkCentre {
  id: string; code: string; name: string; plant_id: string | null; plant_code: string | null; plant_name: string | null;
  process: string | null; default_mode: Mode; sort: number; is_active: boolean; notes: string | null; template_count: number;
}

export interface TemplateStep { work_centre_id: string; work_centre_name: string; code: string; mode: Mode; std_days: number; note: string | null }
export interface RouteTemplate {
  id: string; name: string; category_id: string | null; category_name: string | null; brand_id: string | null;
  brand_code: string | null; keywords: string[]; product_type: string | null; is_default: boolean; priority: number;
  is_active: boolean; notes: string | null; steps: TemplateStep[];
}

export type NpdStatus = 'submitted' | 'rejected' | 'in_development' | 'published' | 'dropped';
export type NpdStage = 'concept' | 'drawing' | 'prototype' | 'costing' | 'signoff' | 'publish';

export interface NpdIdea {
  id: string; number: string | null; title: string; description: string | null; brand_id: string | null;
  brand_code: string | null; brand_name: string | null; category_id: string | null; category_name: string | null;
  target_mrp: number | null; expected_per_month: number | null; proposed_by: string | null; proposed_by_name: string | null;
  owner_id: string | null; owner_name: string | null; status: NpdStatus; stage: NpdStage;
  drawing_attachment_id: string | null; prototype_order_id: string | null; prototype_number: string | null;
  prototype_bom_status: BomStatus | null; cost_sheet_id: string | null; cost_sheet_name: string | null;
  cost_sheet_status: string | null; sheet_mrp: number | null; product_id: string | null; product_code: string | null;
  product_name: string | null; packing_notes: string | null; qc_notes: string | null; decision_note: string | null;
  signoff_round: number; shortlisted_at: string | null; published_at: string | null; created_at: string; updated_at: string;
  gate_missing: string[]; can_lead: boolean; is_owner: boolean; my_signer_role: string | null; can_link_sheet: boolean;
}

export interface NpdEvent { id: string; idea_id: string; kind: string; body: string | null; created_by: string | null; created_by_name: string | null; created_at: string }
export interface NpdSignoff {
  id: string; idea_id: string; role_code: string; role_name: string | null; approved: boolean; note: string | null;
  signed_by: string | null; signed_by_name: string | null; signed_at: string; round: number;
}

export const BOM_STATUS: Record<string, string> = {
  none: 'No materials list', draft: 'To check', checked: 'Checked', locked: 'Locked', superseded: 'Replaced',
};
export const BOM_TONE: Record<string, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  none: 'neutral', draft: 'warn', checked: 'accent', locked: 'ok', superseded: 'neutral',
};
export const MODE: Record<Mode, string> = { in_house: 'In-house', job_work: 'Job work', bought: 'Bought in' };
export const MODE_TONE: Record<Mode, 'neutral' | 'ok' | 'warn' | 'accent'> = { in_house: 'ok', job_work: 'warn', bought: 'neutral' };
export const ORDER_KIND: Record<string, string> = { customer: 'Customer order', prototype: 'Prototype', exhibition: 'Exhibition' };
export const LINE_KIND: Record<string, string> = { material: 'Material', bought: 'Bought item', shade: 'Shade' };

export const NPD_STAGES: NpdStage[] = ['concept', 'drawing', 'prototype', 'costing', 'signoff', 'publish'];
export const NPD_STAGE: Record<NpdStage, string> = {
  concept: 'Concept', drawing: 'Drawing', prototype: 'Prototype', costing: 'Costing', signoff: 'Sign-off', publish: 'Publish',
};
export const NPD_STATUS: Record<NpdStatus, string> = {
  submitted: 'Waiting for review', rejected: 'Not taken up', in_development: 'In development', published: 'Published', dropped: 'Dropped',
};
export const NPD_TONE: Record<NpdStatus, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  submitted: 'warn', rejected: 'bad', in_development: 'accent', published: 'ok', dropped: 'neutral',
};
export const NPD_EVENT: Record<string, string> = {
  submitted: 'Submitted', shortlisted: 'Shortlisted', rejected: 'Not taken up', stage: 'Stage', back: 'Sent back',
  comment: 'Comment', drawing: 'Drawing', prototype: 'Prototype', costing: 'Cost sheet', sheet: 'Cost sheet', signoff: 'Sign-off',
  published: 'Published', dropped: 'Dropped', updated: 'Updated',
};

export const qty = (n: number | null | undefined, unit?: string | null) =>
  n == null ? '—' : `${Number(n).toLocaleString('en-IN', { maximumFractionDigits: 3 })}${unit ? ' ' + unit : ''}`;
