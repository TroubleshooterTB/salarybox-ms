// Purchase and stores: row types and the plain-word labels shown on screen.

export type PoStatus = 'draft' | 'to_approve' | 'approved' | 'sent' | 'partial' | 'received' | 'cancelled';
export type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';

export interface ItemToBuy {
  id: string; order_id: string | null; order_number: string | null; contact_name: string | null;
  item_id: string | null; item_code: string | null; item_name: string; item_kind: string | null;
  finish_option_id: string | null; shade_code: string | null; shade_name: string | null; shade_image: string | null;
  head_code: string | null; description: string | null; qty: number; unit: string | null; need_by: string | null;
  vendor_id: string | null; vendor_name: string | null; rate: number | null; source: 'mrp' | 'reorder' | 'manual' | 'quote';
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
  reorder_manual?: boolean; reorder_auto_min?: number | null; reorder_auto_max?: number | null; usage_90d?: number | null;
  usage_value_90d?: number | null; abc_class?: 'A' | 'B' | 'C' | null; reorder_calc_at?: string | null;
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

export interface Location {
  id: string; code: string; name: string; kind: string; plant_id: string | null; plant_code: string | null; is_active: boolean; sort: number;
  vendor_id?: string | null; branch_id?: string | null; branch_name?: string | null; contact_id?: string | null; contact_name?: string | null;
  address?: string | null; can_edit?: boolean;
}

export const PLACE_KIND: Record<string, string> = {
  store: 'Store', qc: 'Quality check', wip: 'Factory floor', fg: 'Finished goods', vendor: 'Vendors', return: 'Returned to vendor',
  scrap: 'Scrap', adjust: 'Corrections', showroom: 'Showroom', partner: 'Partner', job_work: 'At a vendor', transit: 'On the way',
};
/** Places stock can be moved between by a transfer. */
export const TRANSFER_KINDS = ['store', 'fg', 'showroom', 'partner'];

export type TransferStatus = 'draft' | 'sent' | 'received' | 'cancelled';
export interface Transfer {
  id: string; number: string | null; status: TransferStatus; transfer_date: string; from_location: string; from_code: string; from_name: string;
  from_kind: string; from_address: string | null; to_location: string; to_code: string; to_name: string; to_kind: string; to_address: string | null;
  to_contact_name: string | null; to_gstin: string | null; vehicle_no: string | null; transporter: string | null; note: string | null;
  sent_at: string | null; sent_by_name: string | null; received_at: string | null; received_by_name: string | null; receive_note: string | null;
  cancelled_at: string | null; cancel_reason: string | null; created_at: string; created_by_name: string | null; line_count: number;
  short_qty: number; value: number | null; can_edit: boolean;
}
export interface TransferLine {
  id: string; transfer_id: string; item_id: string; item_code: string; item_name: string; unit: string; hsn: string | null; gst_pct: number | null;
  lot_id: string | null; lot_no: string | null; shade_code: string | null; shade_name: string | null; shade_image: string | null;
  qty: number; received_qty: number | null; short_reason: string | null; note: string | null; sort: number; value: number | null;
}
export const TRANSFER_STATUS: Record<TransferStatus, string> = { draft: 'Draft', sent: 'On the way', received: 'Received', cancelled: 'Cancelled' };
export const TRANSFER_TONE: Record<TransferStatus, Tone> = { draft: 'neutral', sent: 'accent', received: 'ok', cancelled: 'neutral' };

export type CountStatus = 'open' | 'to_approve' | 'done' | 'cancelled';
export interface StockCount {
  id: string; number: string; kind: 'rolling' | 'full'; plant_id: string | null; plant_code: string | null; location_id: string; location_name: string;
  count_date: string; status: CountStatus; submitted_at: string | null; submitted_by_name: string | null; note: string | null; created_at: string;
  line_count: number; to_count: number; to_approve: number; posted: number; diff_value: number | null; can_count: boolean; can_approve: boolean;
}
export type CountLineState = 'to_count' | 'counted' | 'to_approve' | 'recount' | 'posted';
export interface CountLine {
  id: string; count_id: string; item_id: string; item_code: string; item_name: string; unit: string; lot_id: string | null; lot_no: string | null;
  shade_code: string | null; shade_name: string | null; shade_image: string | null; location_id: string; state: CountLineState;
  counted_qty: number | null; counted_by_name: string | null; counted_at: string | null; recounts: number; added: boolean; note: string | null;
  sort: number; system_qty: number | null; diff_qty: number | null; diff_value: number | null; diff_pct: number | null;
  decided_by_name: string | null; decided_at: string | null; posted_at: string | null;
}
export const COUNT_STATUS: Record<CountStatus, string> = { open: 'Counting', to_approve: 'Difference to approve', done: 'Done', cancelled: 'Cancelled' };
export const COUNT_TONE: Record<CountStatus, Tone> = { open: 'accent', to_approve: 'warn', done: 'ok', cancelled: 'neutral' };

export type RfqStatus = 'open' | 'decided' | 'cancelled';
export interface Rfq {
  id: string; number: string; item_id: string | null; item_code: string | null; item_name: string; description: string | null;
  finish_option_id: string | null; shade_code: string | null; shade_name: string | null; qty: number; unit: string | null; need_by: string | null;
  status: RfqStatus; note: string | null; chosen_quote_id: string | null; chosen_vendor_id: string | null; chosen_vendor_name: string | null;
  decision_reason: string | null; decided_by_name: string | null; decided_at: string | null; request_id: string | null; cancel_reason: string | null;
  created_at: string; created_by_name: string | null; vendor_count: number; quote_count: number; best_rate: number | null; can_edit: boolean;
}
export interface RfqQuote {
  id: string; rfq_id: string; vendor_id: string; vendor_name: string; vendor_phone: string | null; vendor_email: string | null;
  status: 'asked' | 'quoted' | 'declined'; rate: number | null; lead_days: number | null; min_qty: number | null; valid_until: string | null;
  expired: boolean | null; note: string | null; quoted_at: string | null; quoted_via: 'link' | 'staff' | null; entered_by_name: string | null;
  cheapest: boolean | null; fastest: boolean | null; on_time_pct: number | null; delivery_rejected_pct: number | null; flagged: boolean | null;
  link_created_at: string | null; link_seen_at: string | null; created_at: string;
}
export const RFQ_STATUS: Record<RfqStatus, string> = { open: 'Asking vendors', decided: 'Vendor chosen', cancelled: 'Cancelled' };
export const RFQ_TONE: Record<RfqStatus, Tone> = { open: 'accent', decided: 'ok', cancelled: 'neutral' };

export const PO_STATUS: Record<PoStatus, string> = {
  draft: 'Draft', to_approve: 'Waiting for approval', approved: 'Approved, not sent', sent: 'Sent to vendor',
  partial: 'Partly delivered', received: 'Fully delivered', cancelled: 'Cancelled',
};
export const PO_TONE: Record<PoStatus, Tone> = {
  draft: 'neutral', to_approve: 'warn', approved: 'accent', sent: 'accent', partial: 'warn', received: 'ok', cancelled: 'neutral',
};

export const SOURCE: Record<ItemToBuy['source'], string> = {
  mrp: 'For an order', reorder: 'Stock below minimum', manual: 'Added by hand', quote: 'From a quote request',
};

export const ITEM_KIND: Record<string, string> = {
  metal: 'Metal', weave: 'Rope / wicker', fabric: 'Fabric', bought: 'Bought-in part', traded: 'Ready-made product to resell',
  other: 'Other', process: 'Process', labour: 'Labour',
};

export const MOVE_REASON: Record<string, string> = {
  receipt: 'Delivered by vendor', qc_pass: 'Passed quality check', qc_reject: 'Rejected, back to vendor',
  issue: 'Given to the factory', return: 'Taken back from the factory', adjust: 'Stock correction', opening: 'Opening stock',
  transfer: 'Moved', scrap: 'Scrapped', count: 'Stock count', job_work_out: 'Sent to a vendor for outside work',
  job_work_back: 'Back from a vendor', job_work_used: 'Used by a vendor on an order',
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
