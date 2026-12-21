// Purchase and stores: row types and the plain-word labels shown on screen.

export type PoStatus = 'draft' | 'to_approve' | 'approved' | 'sent' | 'partial' | 'received' | 'cancelled';
export type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';

export interface ItemToBuy {
  id: string; order_id: string | null; order_number: string | null; contact_name: string | null;
  item_id: string | null; item_code: string | null; item_name: string; item_kind: string | null;
  finish_option_id: string | null; shade_code: string | null; shade_name: string | null; shade_image: string | null;
  head_code: string | null; description: string | null; qty: number; unit: string | null; need_by: string | null;
  vendor_id: string | null; vendor_name: string | null; rate: number | null; source: 'mrp' | 'reorder' | 'manual';
  status: 'open' | 'on_po' | 'cancelled'; po_line_id: string | null; po_id: string | null; po_number: string | null;
  note: string | null; created_at: string; late: boolean;
}

export interface PoRow {
  id: string; number: string | null; vendor_id: string; vendor_name: string; vendor_phone: string | null; vendor_email: string | null;
  vendor_gstin: string | null; vendor_address: string | null; plant_id: string | null; plant_code: string | null; plant_name: string | null;
  plant_address: string | null; status: PoStatus; order_date: string; due_date: string | null; notes: string | null;
  subtotal: number | null; gst_amount: number | null; total: number | null; flags: string[];
  submitted_at: string | null; submitted_by_name: string | null; approved_at: string | null; approved_by_name: string | null;
  approval_note: string | null; sent_at: string | null; sent_via: string | null; cancelled_at: string | null; cancel_reason: string | null;
  created_at: string; created_by_name: string | null; created_by: string | null; line_count: number; late: boolean;
  can_edit: boolean; can_approve: boolean; can_receive: boolean; sees_rates: boolean;
  vendor_confirmed_date: string | null; vendor_proposed_date: string | null; vendor_note: string | null; vendor_updated_at: string | null;
  link_created_at: string | null; link_seen_at: string | null;
}

export interface PoLine {
  id: string; po_id: string; sort: number; item_id: string | null; item_code: string | null; track_lots: boolean | null;
  finish_option_id: string | null; shade_code: string | null; shade_name: string | null; shade_image: string | null;
  head_code: string | null; description: string | null; vendor_code: string | null; qty: number; unit: string | null;
  rate: number | null; agreed_rate: number | null; gst_pct: number; amount: number | null; due_date: string | null;
  order_id: string | null; order_number: string | null; received_qty: number; accepted_qty: number; rejected_qty: number; to_receive: number;
}

export interface ReceiptLine {
  id: string; grn_id: string; grn_number: string; received_at: string; challan_ref: string | null; grn_note: string | null;
  grn_status: 'in_qc' | 'done'; received_by_name: string | null; po_id: string; po_number: string | null; vendor_name: string;
  po_line_id: string; description: string | null; item_id: string | null; unit: string | null; order_id: string | null;
  order_number: string | null; qty: number; lot_id: string | null; lot_no: string | null; shade_code: string | null;
  shade_name: string | null; shade_image: string | null; passed_qty: number; rejected_qty: number; qc_status: 'pending' | 'done';
  qc_note: string | null; qc_by_name: string | null; qc_at: string | null;
}

export interface Vendor {
  id: string; name: string; phone: string | null; email: string | null; street: string | null; city: string | null; state: string | null;
  pincode: string | null; gstin: string | null; notes: string | null; pan: string | null; payment_days: number; is_msme: boolean;
  udyam_no: string | null; lead_days: number; contact_person: string | null; is_active: boolean; bank_name: string | null;
  bank_account: string | null; bank_ifsc: string | null; item_count: number; open_pos: number; can_edit: boolean;
}

export interface VendorItem {
  id: string; vendor_id: string; vendor_name: string; item_id: string; item_code: string; item_name: string; unit: string;
  vendor_code: string | null; rate: number | null; min_qty: number | null; lead_days: number | null; preferred: boolean; updated_at: string;
}

export interface StockItem {
  id: string; code: string; name: string; kind: string; unit: string; is_stocked: boolean; track_lots: boolean;
  purchase_unit: string | null; purchase_factor: number; reorder_min: number | null; reorder_max: number | null; hsn: string | null;
  gst_pct: number; is_active: boolean; product_id: string | null; finish_option_id: string | null;
  store_qty: number; qc_qty: number; wip_qty: number; reserved_qty: number; on_order_qty: number; requested_qty: number;
  avg_cost: number | null; stock_value: number | null; below_min: boolean; vendor_id: string | null; can_edit: boolean;
}

export interface OnHand {
  item_id: string; item_code: string; item_name: string; unit: string; lot_id: string | null; lot_no: string | null;
  vendor_batch: string | null; received_on: string | null; finish_option_id: string | null; shade_code: string | null;
  shade_name: string | null; shade_image: string | null; location_id: string; location_code: string; location_name: string;
  location_kind: string; qty: number; reserved: number;
}

export interface StockMove {
  id: string; moved_at: string; item_id: string; item_name: string; unit: string; lot_id: string | null; lot_no: string | null;
  shade_code: string | null; shade_name: string | null; qty: number; from_location: string; from_name: string;
  to_location: string; to_name: string; reason: string; unit_cost: number | null; order_id: string | null;
  order_number: string | null; ref_type: string | null; ref_id: string | null; note: string | null; created_by_name: string | null;
}

export interface MaterialStatus {
  order_id: string; order_number: string | null; item_id: string; item_name: string; unit: string; finish_option_id: string | null;
  shade_code: string | null; shade_name: string | null; shade_image: string | null; need_qty: number; reserved_qty: number;
  issued_qty: number; short_qty: number; on_po_qty: number; po_due: string | null; lots: string | null; po_not_approved: boolean;
}

export interface Location { id: string; code: string; name: string; kind: string; plant_id: string | null; plant_code: string | null; is_active: boolean; sort: number }

export const PO_STATUS: Record<PoStatus, string> = {
  draft: 'Draft', to_approve: 'Waiting for approval', approved: 'Approved, not sent', sent: 'Sent to vendor',
  partial: 'Partly delivered', received: 'Fully delivered', cancelled: 'Cancelled',
};
export const PO_TONE: Record<PoStatus, Tone> = {
  draft: 'neutral', to_approve: 'warn', approved: 'accent', sent: 'accent', partial: 'warn', received: 'ok', cancelled: 'neutral',
};

export const SOURCE: Record<ItemToBuy['source'], string> = {
  mrp: 'For an order', reorder: 'Stock below minimum', manual: 'Added by hand',
};

export const ITEM_KIND: Record<string, string> = {
  metal: 'Metal', weave: 'Rope / wicker', fabric: 'Fabric', bought: 'Bought-in part', traded: 'Ready-made product to resell',
  other: 'Other', process: 'Process', labour: 'Labour',
};

export const MOVE_REASON: Record<string, string> = {
  receipt: 'Delivered by vendor', qc_pass: 'Passed quality check', qc_reject: 'Rejected, back to vendor',
  issue: 'Given to the factory', return: 'Taken back from the factory', adjust: 'Stock correction', opening: 'Opening stock',
  transfer: 'Moved', scrap: 'Scrapped',
};

export const UNITS = ['kg', 'm', 'pc', 'nos', 'sqft', 'set', 'lot', 'ltr'];

/** 12.5 kg, 3 nos — trims trailing zeros. */
export function qty(n: number | null | undefined, unit?: string | null) {
  if (n == null) return '—';
  const v = Math.round(Number(n) * 1000) / 1000;
  return v.toLocaleString('en-IN', { maximumFractionDigits: 3 }) + (unit ? ' ' + unit : '');
}

/** ₹1,234.50 with paise when there are any. */
export function rate(n: number | null | undefined) {
  if (n == null) return '—';
  return '₹' + Number(n).toLocaleString('en-IN', { minimumFractionDigits: 0, maximumFractionDigits: 2 });
}

export function shadeText(code?: string | null, name?: string | null) {
  return [code, name].filter(Boolean).join(' ');
}

/** Due date in words: "today", "in 3 days", "2 days late". */
export function dueText(d: string | null | undefined) {
  if (!d) return '';
  const day = new Date(d + (d.length === 10 ? 'T00:00:00' : ''));
  const today = new Date(); today.setHours(0, 0, 0, 0);
  const diff = Math.round((day.getTime() - today.getTime()) / 86400000);
  if (diff === 0) return 'today';
  if (diff === 1) return 'tomorrow';
  if (diff > 1) return `in ${diff} days`;
  return `${-diff} day${diff === -1 ? '' : 's'} late`;
}

export function shortDate(d: string | null | undefined) {
  if (!d) return '—';
  return new Date(d + (d.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('en-IN', { day: 'numeric', month: 'short' });
}
