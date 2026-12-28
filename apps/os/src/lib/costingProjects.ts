// Types and small helpers for costing projects (a client's spec pack costed as one job).
export interface ProjectTotals {
  items: number; pieces: number; confirmed: number; to_check: number; to_cost: number; excluded: number;
  cost: number; mrp: number; net: number; below_floor: number; open_questions: number;
}
export interface ProjectListRow {
  id: string; number: string; name: string; client: string | null; status: ProjectStatus; read_status: ReadStatus; due_on: string | null;
  owner_name: string | null; owner_id: string | null; created_at: string; updated_at: string; brand_code: string | null; totals: ProjectTotals; mine: boolean;
}
export type ProjectStatus = 'to_cost' | 'waiting_approval' | 'approved' | 'sent' | 'cancelled';
export type ReadStatus = 'none' | 'reading' | 'done' | 'failed';
export interface ItemCheck { code: string; level: 'block' | 'warn'; text: string }
export interface ItemFigures { unit_cost: number | null; sheet_mrp: number | null; unit_mrp: number | null; unit_net: number | null; margin_pct: number | null; floor_pct: number | null; missing_rates: number | null; lines: number | null }
export interface ScaleLine { id: string; line_type: string; name: string; new_qty?: number; new_cost?: number; factor?: number }
export interface ProjectItem {
  id: string; sort: number; item_code: string | null; name: string; grp: string; location: string | null; qty: number; unit: string | null;
  qty_schedule: number | null; qty_spec: number | null; dims: Record<string, number>; dims_text: string | null; materials: string | null;
  finish: string | null; notes: string | null; pages: string | null; supply: 'make' | 'buy_in' | 'exclude';
  candidates: { sheet_id: string; name: string; type_label: string | null; size_label: string | null; unit_cost: number | null; why: string | null }[];
  base_sheet_id: string | null; sheet_id: string | null; buy_cost: number | null; buy_note: string | null; buy_margin_pct: number | null; offer_mrp: number | null;
  scale: { base_name: string; base_size: string | null; base_dims_known: boolean; change_pct: number | null; base_unit_cost: number | null; scaled_unit_cost: number | null; lines: ScaleLine[] | null } | null;
  status: 'to_cost' | 'to_check' | 'confirmed'; issues: string[]; acknowledged: string[]; unit_cost: number | null; unit_mrp: number | null;
  confirmed_at: string | null; figures: ItemFigures; checks: ItemCheck[]; sheet_status: string | null; base_name: string | null; base_label: string | null;
  past: { sheet_id: string; name: string; unit_cost: number | null; suggested_mrp: number | null; created_at: string; notes: string | null }[];
}
export interface ProjectQuestion {
  id: string; sort: number; item_codes: string | null; question: string; why: string | null; assumption: string | null;
  priority: 'high' | 'medium' | 'low'; status: 'open' | 'answered' | 'dropped'; answer: string | null; source: string;
  route: 'costing' | 'designer' | 'client'; routed_at: string | null; answer_from: string | null; answered_at: string | null;
}
export interface ProjectView {
  id: string; number: string; name: string; client: string | null; designer: string | null; city: string | null; revision: string | null;
  brand_id: string | null; brand_code: string | null; lead_id: string | null; enquiry_id: string | null; lead_title: string | null; enquiry_title: string | null;
  expected_discount_pct: number; status: ProjectStatus; owner_id: string | null; owner_name: string | null; due_on: string | null; notes: string | null;
  summary: { project?: Record<string, string | null>; requirements?: string[]; scope_note?: string | null; header_issues?: string[]; files?: string[]; skipped?: string[]; pages?: number };
  read_status: ReadStatus; read_error: string | null; read_at: string | null; approval_reason: string | null; decision_note: string | null;
  totals: ProjectTotals; approval_value: number; can_edit: boolean; can_reopen: boolean; can_decide: boolean; can_send: boolean;
  items: ProjectItem[]; questions: ProjectQuestion[]; events: { kind: string; body: string | null; at: string; by: string | null; item_code: string | null }[];
}

export const STATUS_TONE: Record<ProjectStatus, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  to_cost: 'accent', waiting_approval: 'warn', approved: 'ok', sent: 'neutral', cancelled: 'bad',
};
export const STATUS_LABEL: Record<ProjectStatus, string> = {
  to_cost: 'Costing', waiting_approval: 'With GM / MD', approved: 'Approved', sent: 'Sent to Sales', cancelled: 'Cancelled',
};
export const GROUP_LABEL: Record<string, string> = {
  seating: 'Seating', table: 'Tables', casegood: 'Casegoods', cushion: 'Cushions', lighting: 'Lighting', accessory: 'Accessories', rug: 'Rugs', other: 'Other',
};
export const dimsText = (d: Record<string, number> | null | undefined) => {
  if (!d) return '';
  const parts = [d.dia ? `Ø${d.dia}` : '', d.l ? `W${d.l}` : '', d.w ? `D${d.w}` : '', d.h ? `H${d.h}` : '', d.sh ? `SH${d.sh}` : '', d.bh ? `BH${d.bh}` : ''].filter(Boolean);
  return parts.length ? parts.join(' × ') + ' mm' : '';
};
export const progress = (t: ProjectTotals) => (t.items ? Math.round((t.confirmed / t.items) * 100) : 0);
