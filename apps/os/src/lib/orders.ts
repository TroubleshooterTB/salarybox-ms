'use client';

// Orders workspace: types, labels and the kickoff gate as the server reports it.

export interface OrderRow {
  id: string; number: string | null; legacy_number: string | null; quote_id: string | null; quote_number: string | null;
  quote_ref: string | null; lead_id: string | null; lead_title: string | null; contact_id: string | null;
  contact_name: string | null; salesperson_id: string | null; salesperson_name: string | null; brand_id: string | null;
  brand_code: string | null; brand_name: string | null; segment_code: string | null; order_date: string; status: string;
  price_includes_gst: boolean; total_mrp: number | null; amount_untaxed: number | null; amount_total: number;
  advance_pct: number; advance_due: number; paid_verified: number; paid_pending: number; balance_due: number;
  site_address: string | null; site_city: string | null; site_pincode: string | null; site_contact_name: string | null;
  site_contact_phone: string | null; phone_visible: boolean; site_ready_date: string | null; site_access: string | null;
  installation_needed: boolean | null; swing_hanging: string | null; site_notes: string | null;
  po_kind: string | null; po_ref: string | null; po_attachment_id: string | null; po_status: string;
  po_submitted_at: string | null; po_verified_at: string | null; po_note: string | null;
  materials_status: string; materials_method: string | null; materials_proof_id: string | null;
  materials_approved_at: string | null; released_at: string | null; release_override: boolean;
  release_reason: string | null; cancelled_at: string | null; cancel_reason: string | null; imported: boolean;
  legacy_stage: string | null; scope: string; created_at: string; updated_at: string;
  advance_ok: boolean; po_ok: boolean; materials_ok: boolean; site_ok: boolean | null; payments_pending: number;
  has_uj: boolean;
  order_kind: 'customer' | 'prototype' | 'exhibition'; bom_status: 'none' | 'draft' | 'checked' | 'locked'; design_status: string;
}

export interface PaymentRow {
  id: string; order_id: string; order_number: string | null; order_ref: string | null; contact_name: string | null;
  salesperson_id: string | null; salesperson_name: string | null; brand_id: string | null; kind: string; mode: string;
  amount: number; received_on: string; reference: string | null; attachment_id: string | null; note: string | null;
  status: 'pending' | 'verified' | 'rejected'; voucher_number: string | null; recorded_by: string | null;
  recorded_by_name: string | null; verified_by: string | null; verified_by_name: string | null; verified_at: string | null;
  decision_note: string | null; created_at: string; order_total: number; advance_due: number;
}

export interface Gate {
  advance: { ok: boolean; due: number; verified: number; pending: number };
  po: { ok: boolean; status: string; kind: string | null };
  materials: { ok: boolean; status: string; gaps: { id: string; line: string; qty: number; set_qty: number; empty_sets: number }[] };
  site: { ok: boolean; missing: string[] };
  all_ok: boolean;
  open: number;
}

export const ORDER_STATUS: Record<string, string> = {
  booked: 'Waiting for start-up checks', released: 'Released', in_design: 'In design', in_production: 'In production',
  ready: 'Ready', dispatched: 'Dispatched', delivered: 'Delivered', closed: 'Closed', cancelled: 'Cancelled',
};
export const STATUS_TONE: Record<string, 'neutral' | 'ok' | 'warn' | 'bad' | 'accent'> = {
  booked: 'warn', released: 'ok', in_design: 'accent', in_production: 'accent', ready: 'accent',
  dispatched: 'accent', delivered: 'ok', closed: 'neutral', cancelled: 'bad',
};
export const PAY_MODE: Record<string, string> = {
  cash: 'Cash', cheque: 'Cheque', upi: 'UPI', card: 'Card', bank: 'Bank transfer', razorpay: 'Razorpay',
};
export const PAY_KIND: Record<string, string> = { advance: 'Advance', balance: 'Balance', other: 'Other' };
export const PO_STATUS: Record<string, string> = {
  missing: 'Not uploaded', submitted: 'Waiting for verification', verified: 'Verified', rejected: 'Declined',
};
export const MAT_METHOD: Record<string, string> = {
  whatsapp: 'WhatsApp message', email: 'Email', signed_sheet: 'Signed material sheet', in_person: 'In person (photo of sign-off)',
};
export const HANGING: Record<string, string> = { ceiling: 'Ceiling hook', stand: 'Stand', wall: 'Wall bracket', none: 'Not a hanging swing' };

/** The four chips shown on lists, from the order row (the full gate comes from os_order_gate). */
export function chips(o: Pick<OrderRow, 'advance_ok' | 'po_ok' | 'materials_ok' | 'site_ok' | 'po_status' | 'payments_pending'>) {
  return [
    { key: 'advance', label: 'Advance', ok: o.advance_ok, waiting: !o.advance_ok && o.payments_pending > 0 },
    { key: 'po', label: 'PO', ok: o.po_ok, waiting: o.po_status === 'submitted' },
    { key: 'materials', label: 'Materials', ok: o.materials_ok, waiting: false },
    { key: 'site', label: 'Site', ok: !!o.site_ok, waiting: false },
  ];
}

export const orderRef = (o: { number: string | null; legacy_number?: string | null }) => o.number || o.legacy_number || 'Order';

// ── Where an order really is: its own status, or for orders imported from Odoo (status stays 'released')
// the factory's MOs, else the last Odoo stage.
export interface FactoryByOrder {
  order_id: string; mo_numbers: string | null; parts: number; first_mo_id: string | null;
  factory_stage?: 'in_production' | 'ready' | 'delivered' | null; items_total?: number; items_ready?: number; work_status?: string | null;
}
export const ODOO_STAGE: Record<string, 'in_production' | 'ready' | 'delivered'> = {
  'PO Sent To Factory': 'in_production', 'Finished Goods- Ready For Delivery': 'ready', 'Delivery Done': 'delivered',
};
export const STAGE_LABEL: Record<string, string> = {
  booked: 'Waiting to start', released: 'Started', in_design: 'In design', in_production: 'In the factory', ready: 'Ready',
  dispatched: 'On the way', delivered: 'Delivered', closed: 'Closed', cancelled: 'Cancelled',
};
export function orderStage(o: Pick<OrderRow, 'status' | 'legacy_stage'>, f?: FactoryByOrder | null): string {
  if (o.status !== 'released') return o.status;
  if (f?.factory_stage) return f.factory_stage;
  return (o.legacy_stage && ODOO_STAGE[o.legacy_stage]) || 'released';
}
