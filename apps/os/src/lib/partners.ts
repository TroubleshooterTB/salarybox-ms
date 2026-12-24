'use client';

// Partners and franchises: shared types, labels and helpers for the Network workspace and the partner portal.
// The database decides who sees what (partner staff never get dealer prices); these only shape the screens.

export type PartnerType = 'dealer' | 'franchise_master' | 'franchise_unit' | 'export_partner' | 'architect';
export type PartnerStatus = 'applied' | 'kyc' | 'agreement' | 'active' | 'suspended' | 'exited';
export type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';

export const TYPE_LABEL: Record<PartnerType, string> = {
  dealer: 'Dealer',
  franchise_master: 'Master franchise',
  franchise_unit: 'Urban Jula franchise unit',
  export_partner: 'Export partner',
  architect: 'Architect / designer',
};

export const STATUS: Record<PartnerStatus, { label: string; tone: Tone; help: string }> = {
  applied: { label: 'Applied', tone: 'neutral', help: 'Application received' },
  kyc: { label: 'Checking papers', tone: 'warn', help: 'GST, PAN, bank and shop photos being checked' },
  agreement: { label: 'Agreement', tone: 'warn', help: 'Agreement sent for signing' },
  active: { label: 'Active', tone: 'ok', help: 'Can order and receive leads' },
  suspended: { label: 'Suspended', tone: 'bad', help: 'Orders blocked; can still see their account' },
  exited: { label: 'Closed', tone: 'neutral', help: 'Partnership ended; logins switched off' },
};
export const STATUS_FLOW: PartnerStatus[] = ['applied', 'kyc', 'agreement', 'active'];

export type PartnerOrderStatus = 'draft' | 'to_review' | 'on_hold' | 'accepted' | 'declined' | 'cancelled';
export const ORDER_STATUS: Record<PartnerOrderStatus, { label: string; tone: Tone }> = {
  draft: { label: 'Not sent yet', tone: 'neutral' },
  to_review: { label: 'Being priced by us', tone: 'warn' },
  on_hold: { label: 'On hold for payment', tone: 'bad' },
  accepted: { label: 'Accepted', tone: 'ok' },
  declined: { label: 'Declined', tone: 'bad' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

/** Where a booked order is, in words a partner understands. */
export function orderProgress(status: string | null | undefined): string {
  switch (status) {
    case 'booked': case 'released': return 'Order booked';
    case 'in_design': return 'Drawings being made';
    case 'in_production': return 'Being made in the factory';
    case 'ready': return 'Ready to send';
    case 'dispatched': return 'On the way';
    case 'delivered': return 'Delivered';
    case 'installed': return 'Installed';
    case 'cancelled': return 'Cancelled';
    default: return status ? status.replace(/_/g, ' ') : '—';
  }
}

export const LEDGER_LABEL: Record<string, string> = {
  invoice: 'Invoice',
  payment: 'Payment received',
  credit_note: 'Credit note',
  fee: 'Franchise fee',
  deposit_in: 'Security deposit received',
  deposit_refund: 'Security deposit refunded',
  royalty_due: 'Royalty to your master franchise',
  royalty_earned: 'Royalty from your units',
  lead_commission: 'Incentive on a lead you passed us',
  territory_commission: 'Incentive on a sale in your territory',
  scheme_credit: 'Scheme credit',
  architect_fee: 'Architect fee earned',
  architect_fee_paid: 'Architect fee paid',
  adjustment: 'Adjustment',
};

export const LEAD_STAGE: Record<string, { label: string; tone: Tone }> = {
  new: { label: 'New', tone: 'accent' },
  contacted: { label: 'Contacted', tone: 'neutral' },
  quoted: { label: 'Quote sent', tone: 'warn' },
  won: { label: 'Won', tone: 'ok' },
  lost: { label: 'Lost', tone: 'neutral' },
};

export const QUOTE_STATUS: Record<string, { label: string; tone: Tone }> = {
  draft: { label: 'Draft', tone: 'neutral' },
  sent: { label: 'Sent', tone: 'warn' },
  won: { label: 'Won', tone: 'ok' },
  lost: { label: 'Lost', tone: 'neutral' },
};

export interface PartnerBrand { brand_id: string; brand: string; discount_pct: number; monthly_target: number | null; active: boolean }
export interface PartnerLogin { user_id: string; name: string | null; phone: string | null; type: string; active: boolean; max_discount_pct: number | null }
export interface PartnerRow {
  id: string; name: string; phone: string | null; email: string | null; partner_type: PartnerType; status: PartnerStatus;
  parent_id: string | null; parent_name: string | null; model: 'fofo' | 'foco' | null;
  city: string | null; pincode: string | null; gstin: string | null; pan: string | null; address: string | null;
  lat: number | null; lng: number | null; radius_km: number | null;
  credit_days: number; credit_limit: number; deposit_amount: number; fee_amount: number;
  agreement_from: string | null; agreement_to: string | null;
  royalty_pct: number | null; lead_commission_pct: number | null; territory_commission_pct: number | null; architect_fee_pct: number | null;
  status_note: string | null; brands: PartnerBrand[]; territory: { brand_id: string; pincode: string }[];
  logins: PartnerLogin[]; orders: number; renewal_due: boolean; created_at: string;
}

export interface PartnerOrderRow {
  id: string; number: string | null; partner_id: string; partner_name: string; status: PartnerOrderStatus;
  deliver_to: 'store' | 'customer'; customer_name: string | null; site_city: string | null; hold_reason: string | null;
  decision_note: string | null; created_at: string; submitted_at: string | null; total: number | null; total_mrp: number | null;
  order_id: string | null; order_number: string | null; order_status: string | null; promised_date: string | null;
  forecast_date: string | null; dispatched_at: string | null; delivered_at: string | null; lines: number; custom_lines: number;
}

export interface Exposure {
  balance: number; open_orders: number; used: number; limit: number; available: number; overdue: number; credit_days: number; deposit: number;
}

export interface CatalogueItem {
  id: string; code: string | null; name: string; brand: string | null; brand_id: string; mrp: number;
  dims: Record<string, unknown> | null; image_path: string | null; net: number | null;
}

/** "120 × 80 × 75 cm" from a product's dims object (keys vary: l/w/h, length/depth/height, dia). */
export function dimsText(d: Record<string, unknown> | null | undefined): string {
  if (!d) return '';
  const pick = (...k: string[]) => { for (const x of k) { const v = d[x]; if (v !== undefined && v !== null && v !== '') return String(v); } return null; };
  const dia = pick('dia', 'diameter');
  // Catalogue sizes are kept as l (length), w (depth), h; older ones as w (width), d (depth), h
  const hasL = pick('l', 'length') !== null;
  const l = hasL ? pick('l', 'length') : pick('w', 'width');
  const w = hasL ? pick('w', 'd', 'depth', 'b') : pick('d', 'depth', 'b'); const h = pick('h', 'height');
  const parts = dia ? [`Ø ${dia}`, h].filter(Boolean) : [l, w, h].filter(Boolean);
  // Sizes are kept in millimetres (a bar chair is 560 × 1050); only small numbers are centimetres.
  const big = parts.some((x) => Number(String(x).replace(/[^0-9.]/g, '')) >= 300);
  return parts.length ? `${parts.join(' × ')} ${big ? 'mm' : 'cm'}` : '';
}

const CART_KEY = 'ms-partner-cart';
export interface CartLine { product_id?: string; description: string; qty: number; finish_note?: string; mrp?: number | null; net?: number | null; image_path?: string | null }
export function readCart(): CartLine[] {
  if (typeof window === 'undefined') return [];
  try { return JSON.parse(localStorage.getItem(CART_KEY) || '[]') as CartLine[]; } catch { return []; }
}
export function writeCart(lines: CartLine[]) {
  localStorage.setItem(CART_KEY, JSON.stringify(lines));
  window.dispatchEvent(new Event('ms-cart'));
}

export const REQUEST_KIND: Record<string, string> = {
  training: 'Training', marketing_kit: 'Marketing kit', display: 'Display pieces', account: 'Account question', complaint: 'Complaint', other: 'Something else',
};
export const REQUEST_STATUS: Record<string, { label: string; tone: 'neutral' | 'ok' | 'warn' | 'bad' | 'accent' }> = {
  open: { label: 'Waiting', tone: 'warn' }, in_progress: { label: 'Being worked on', tone: 'accent' }, approved: { label: 'Approved', tone: 'ok' },
  done: { label: 'Answered', tone: 'ok' }, declined: { label: 'Declined', tone: 'bad' },
};
export interface PartnerRequest {
  id: string; number: string; partner_id: string | null; partner_name: string | null; showroom_id: string | null; showroom_name: string | null;
  kind: string; subject: string; body: string | null; item_list: { product_id: string; name: string; code: string | null; qty: string; note: string | null }[];
  status: string; owner_role: string | null; owner_name: string | null; due_at: string; late: boolean; answer: string | null; answered_at: string | null;
  answered_by_name: string | null; partner_order_id: string | null; partner_order_number: string | null; created_at: string; created_by_name: string | null;
  can_answer: boolean; can_approve: boolean;
}
