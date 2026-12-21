// Outside work (job work): row types and the plain-word labels shown on screen.

import type { Tone } from '@/lib/purchase';

export type NeedStatus = 'open' | 'on_challan' | 'sent' | 'back' | 'cancelled';
export type ChallanStatus = 'draft' | 'to_approve' | 'approved' | 'sent' | 'partial' | 'back' | 'cancelled';
export type VendorStatus = 'received' | 'in_progress' | 'ready';

export interface OutsideNeed {
  id: string; order_id: string | null; order_number: string | null; contact_name: string | null; order_line_id: string | null;
  work_centre_id: string; work_centre_code: string; work_centre_name: string; description: string; qty: number; unit: string;
  note: string | null; vendor_id: string | null; vendor_name: string | null; send_by: string | null; due_back: string | null;
  status: NeedStatus; created_at: string; late_to_send: boolean; challan_id: string | null; challan_number: string | null;
  challan_status: ChallanStatus | null; vendor_status: VendorStatus | null; late_back: boolean;
}

export interface Challan {
  id: string; number: string | null; vendor_id: string; vendor_name: string; vendor_phone: string | null; vendor_email: string | null;
  vendor_gstin: string | null; vendor_address: string | null; work_centre_id: string; work_centre_name: string; plant_id: string | null;
  plant_name: string | null; plant_address: string | null; status: ChallanStatus; challan_date: string | null; due_back: string | null;
  transport: string | null; notes: string | null; flags: string[]; needs_approval: boolean; total_value: number | null;
  submitted_at: string | null; approved_at: string | null; approved_by_name: string | null; approval_note: string | null;
  sent_at: string | null; sent_by_name: string | null; closed_at: string | null; cancelled_at: string | null; cancel_reason: string | null;
  vendor_status: VendorStatus | null; vendor_status_at: string | null; vendor_proposed_date: string | null; vendor_note: string | null;
  created_at: string; created_by_name: string | null; created_by: string | null; late: boolean; line_count: number;
  pieces: number; pieces_out: number; order_numbers: string | null; link_created_at: string | null; link_seen_at: string | null;
  can_edit: boolean; can_approve: boolean; can_receive: boolean; can_change_vendor: boolean; sees_rates: boolean;
}

export interface ChallanLine {
  id: string; challan_id: string; sort: number; kind: 'pieces' | 'material'; need_id: string | null; order_id: string | null;
  order_number: string | null; contact_name: string | null; item_id: string | null; item_code: string | null; lot_id: string | null;
  lot_no: string | null; shade_code: string | null; shade_name: string | null; shade_image: string | null; description: string;
  note: string | null; hsn: string | null; qty: number; unit: string; rate: number | null; agreed_rate: number | null; value: number | null;
  qty_back: number; qty_rejected: number; qty_returned: number; qty_used: number; still_out: number;
}

export interface ChallanReturn {
  id: string; challan_id: string; line_id: string; description: string; kind: 'pieces' | 'material'; unit: string;
  qty_ok: number; qty_rejected: number; qty_returned: number; reason: string | null; vendor_challan_ref: string | null;
  received_at: string; received_by_name: string | null;
}

export interface VendorProcess {
  id: string; vendor_id: string; vendor_name: string; work_centre_id: string; work_centre_code: string; work_centre_name: string;
  rate: number | null; unit: string; lead_days: number | null; preferred: boolean; notes: string | null; updated_at: string;
}

export interface VendorScore {
  vendor_id: string; vendor_name: string; delivery_lines: number; delivery_on_time_pct: number | null; delivery_rejected_pct: number | null;
  outside_returns: number; outside_on_time_pct: number | null; outside_rejected_pct: number | null; avg_days_late: number | null;
  open_late: number; on_time_pct: number | null; flagged: boolean;
}

export interface LinkEvent { id: string; ref_type: string; ref_id: string; action: string; body: string; created_at: string }

export interface OrderOutsideWork {
  id: string; order_id: string; order_line_id: string | null; description: string; work_centre_name: string; qty: number;
  status: NeedStatus; send_by: string | null; due_back: string | null; vendor_name: string | null; challan_number: string | null;
  vendor_status: VendorStatus | null; qty_rejected: number; late: boolean;
}

export const CHALLAN_STATUS: Record<ChallanStatus, string> = {
  draft: 'Not sent yet', to_approve: 'Waiting for approval', approved: 'Approved, ready to send', sent: 'At the vendor',
  partial: 'Partly back', back: 'All back', cancelled: 'Cancelled',
};
export const CHALLAN_TONE: Record<ChallanStatus, Tone> = {
  draft: 'neutral', to_approve: 'warn', approved: 'accent', sent: 'accent', partial: 'warn', back: 'ok', cancelled: 'neutral',
};
export const VENDOR_STATUS: Record<VendorStatus, string> = {
  received: 'Vendor has it', in_progress: 'Work going on', ready: 'Ready to collect',
};
export const NEED_STATUS: Record<NeedStatus, string> = {
  open: 'Not sent yet', on_challan: 'On a challan', sent: 'At the vendor', back: 'Back', cancelled: 'Cancelled',
};
export const PROCESS_UNITS: Record<string, string> = { piece: 'per piece', kg: 'per kg', sqft: 'per sq ft', set: 'per set', m: 'per metre' };

// One line of what outside work an order step is at: used on the order and production pages.
export function outsideStatusText(w: OrderOutsideWork, fmt: (d: string | null) => string): { text: string; tone: Tone } {
  if (w.status === 'back') return w.qty_rejected > 0
    ? { text: `Back · ${Number(w.qty_rejected)} rejected`, tone: 'bad' }
    : { text: 'Back', tone: 'ok' };
  if (w.status === 'sent') return {
    text: `At ${w.vendor_name || 'the vendor'}${w.due_back ? ' · due ' + fmt(w.due_back) : ''}${w.vendor_status ? ' · ' + VENDOR_STATUS[w.vendor_status].toLowerCase() : ''}`,
    tone: w.late ? 'bad' : w.vendor_status === 'ready' ? 'ok' : 'accent',
  };
  if (w.status === 'on_challan') return { text: `On challan ${w.challan_number || ''}, not sent yet`.replace('  ', ' '), tone: 'warn' };
  if (w.status === 'cancelled') return { text: 'Cancelled', tone: 'neutral' };
  return { text: `Not sent yet${w.send_by ? ' · send by ' + fmt(w.send_by) : ''}`, tone: w.late ? 'bad' : 'neutral' };
}

export const pct = (n: number | null | undefined) => (n == null ? '—' : `${Math.round(Number(n))}%`);
