// Phase 5a: packing, GST tax invoice, balance, dispatch gate, shipments. Types and labels shared by the screens.
import { supabase } from '@/lib/supabase';

export interface Storage { days: number; amount: number; gst: number; total: number; waiver_pct: number; per_day?: number; starts_on: string | null }
export interface Due { order_total: number; storage: Storage; invoice_total: number | null; invoice_number: string | null;
  total: number; paid: number; pending: number; balance: number }
export interface Gate { ok: boolean; reasons: string[]; pay_first: boolean; paid: boolean; invoice: boolean; boxes: number;
  released: boolean; release_note: string | null }

export interface DispatchOrder {
  order_id: string; number: string | null; status: string; segment_code: string | null; salesperson_id: string | null;
  salesperson_name: string | null; contact_name: string | null; site_address: string | null; site_city: string | null;
  site_pincode: string | null; site_contact_name: string | null; site_contact_phone: string | null; installation_needed: boolean | null;
  promised_date: string | null; forecast_date: string | null; ready_at: string | null; balance_requested_at: string | null;
  dispatched_at: string | null; delivered_at: string | null; dispatch_release_at: string | null; dispatch_release_note: string | null;
  storage_waiver_pct: number; storage_waiver_note: string | null;
  boxes: number; boxes_out: number; open_cards: number; invoice_number: string | null; invoice_id: string | null;
  invoice_status: 'draft' | 'issued' | null; gate: Gate; due: Due | null;
  can_dispatch: boolean; can_invoice: boolean; can_release: boolean; can_waive: boolean;
}

export interface OrderBox {
  id: string; order_id: string; order_number: string | null; contact_name: string | null; site_city: string | null;
  order_line_id: string | null; seq: number; of_total: number; code: string; label: string;
  l_cm: number | null; w_cm: number | null; h_cm: number | null; kg: number | null;
  status: 'packed' | 'loaded' | 'delivered'; shipment_id: string | null; packed_at: string; packed_by_name: string | null;
  loaded_at: string | null; delivered_at: string | null;
}

export interface Shipment {
  id: string; order_id: string; order_number: string | null; contact_name: string | null; site_city: string | null;
  site_address: string | null; mode: ShipMode; carrier: string | null; ref: string | null; vehicle: string | null;
  driver_name: string | null; driver_phone: string | null; freight: number | null; insured: boolean;
  status: 'booked' | 'loaded' | 'delivered' | 'cancelled'; booked_at: string; booked_by_name: string | null;
  loaded_at: string | null; delivered_at: string | null; received_by_name: string | null; delivery_note: string | null;
  boxes: number; boxes_loaded: number;
  awb?: string | null; tracking_url?: string | null; tracking_status?: string | null; last_tracked_at?: string | null;
}

export interface Invoice {
  id: string; number: string | null; kind: string; status: 'draft' | 'issued' | 'cancelled'; order_id: string;
  order_number: string | null; salesperson_id: string | null; salesperson_name: string | null; invoice_date: string | null;
  bill_to_name: string; bill_to_address: string | null; bill_to_gstin: string | null; ship_to_address: string | null;
  pos_state_code: string; inter_state: boolean; taxable: number; cgst: number; sgst: number; igst: number; round_off: number;
  total: number; advance_adjusted: number; balance_payable: number; storage_days: number; eway_bill: string | null; irn: string | null;
  note: string | null; issued_at: string | null; issued_by_name: string | null; cancelled_at: string | null; cancel_reason: string | null;
  created_at: string; payments: { voucher: string | null; amount: number; on: string; mode: string }[]; brand_code: string | null;
  can_edit: boolean;
  currency?: string | null; fx_rate?: number | null; foreign_total?: number | null; lut?: boolean | null;
}
export interface InvoiceLine {
  id: string; invoice_id: string; sort: number; description: string; hsn: string; qty: number; unit: string; rate: number;
  taxable: number; gst_rate: number; cgst: number; sgst: number; igst: number; total: number;
}

export type ShipMode = 'porter' | 'shiprocket' | 'shiprocket_cargo' | 'transporter' | 'own_pickup' | 'customer_pickup';
export const SHIP_MODE: Record<ShipMode, string> = {
  porter: 'Porter (local)', shiprocket: 'Shiprocket (courier)', shiprocket_cargo: 'Shiprocket Cargo (part truck)', transporter: 'Transporter (truck)',
  own_pickup: 'Our own vehicle', customer_pickup: 'Customer collects',
};

export const STAGE: Record<string, { label: string; tone: 'neutral' | 'ok' | 'warn' | 'bad' | 'accent' }> = {
  in_production: { label: 'Being made', tone: 'neutral' },
  ready: { label: 'Ready', tone: 'accent' },
  dispatched: { label: 'On the way', tone: 'warn' },
  delivered: { label: 'Delivered', tone: 'ok' },
};

// GST state codes, for the place of supply.
export const GST_STATES: Record<string, string> = {
  '01': 'Jammu & Kashmir', '02': 'Himachal Pradesh', '03': 'Punjab', '04': 'Chandigarh', '05': 'Uttarakhand', '06': 'Haryana',
  '07': 'Delhi', '08': 'Rajasthan', '09': 'Uttar Pradesh', '10': 'Bihar', '11': 'Sikkim', '12': 'Arunachal Pradesh',
  '13': 'Nagaland', '14': 'Manipur', '15': 'Mizoram', '16': 'Tripura', '17': 'Meghalaya', '18': 'Assam', '19': 'West Bengal',
  '20': 'Jharkhand', '21': 'Odisha', '22': 'Chhattisgarh', '23': 'Madhya Pradesh', '24': 'Gujarat',
  '26': 'Dadra & Nagar Haveli and Daman & Diu', '27': 'Maharashtra', '29': 'Karnataka', '30': 'Goa', '31': 'Lakshadweep',
  '32': 'Kerala', '33': 'Tamil Nadu', '34': 'Puducherry', '35': 'Andaman & Nicobar', '36': 'Telangana', '37': 'Andhra Pradesh',
  '38': 'Ladakh',
};
export const stateName = (code: string | null | undefined) => (code ? `${code} · ${GST_STATES[code] || 'Other'}` : '—');

export interface CompanyProfile {
  legal_name: string; gstin: string | null; pan?: string | null; address: string | null; city: string | null; state?: string | null;
  phone: string | null; email: string | null; upi?: string | null;
  bank?: { name?: string; account?: string; ifsc?: string; branch?: string } | null;
}
export async function loadCompany(): Promise<CompanyProfile | null> {
  const { data } = await supabase.from('os_settings').select('value').eq('key', 'company.profile').maybeSingle();
  return (data?.value as CompanyProfile) || null;
}

// UPI payment link (scanned as a QR by any UPI app). Amount in rupees.
export function upiHref(upi: string, payee: string, amount: number, note: string) {
  const q = new URLSearchParams({ pa: upi, pn: payee, am: Math.round(amount).toFixed(2), cu: 'INR', tn: note.slice(0, 60) });
  return `upi://pay?${q.toString()}`;
}

// Indian amount in words, for the invoice ("Rupees One Lakh Eighteen Thousand Only").
const ONES = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen',
  'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'];
const TENS = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
const two = (n: number) => (n < 20 ? ONES[n] : `${TENS[Math.floor(n / 10)]}${n % 10 ? ' ' + ONES[n % 10] : ''}`);
const three = (n: number) => `${n >= 100 ? ONES[Math.floor(n / 100)] + ' Hundred' + (n % 100 ? ' ' : '') : ''}${n % 100 ? two(n % 100) : ''}`;
export function rupeesInWords(amount: number) {
  let n = Math.round(Math.abs(amount));
  if (n === 0) return 'Rupees Zero Only';
  const parts: string[] = [];
  const crore = Math.floor(n / 10000000); n %= 10000000;
  const lakh = Math.floor(n / 100000); n %= 100000;
  const thousand = Math.floor(n / 1000); n %= 1000;
  if (crore) parts.push(`${three(crore)} Crore`);
  if (lakh) parts.push(`${two(lakh)} Lakh`);
  if (thousand) parts.push(`${two(thousand)} Thousand`);
  if (n) parts.push(three(n));
  return `Rupees ${parts.join(' ')} Only`;
}

export const cm = (b: { l_cm: number | null; w_cm: number | null; h_cm: number | null }) =>
  b.l_cm && b.w_cm && b.h_cm ? `${b.l_cm} × ${b.w_cm} × ${b.h_cm} cm` : 'Size not set';

/** "1 box", "3 boxes" — plain counts instead of "box(es)". */
export function count(n: number, one: string, many: string): string {
  return `${n} ${n === 1 ? one : many}`;
}
