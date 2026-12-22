// Phase 6a: after-sales. Types and labels shared by the service screens.
import type { Slot } from '@/lib/install';

export type TicketStatus = 'open' | 'cover_check' | 'waiting_customer' | 'to_fix' | 'resolved' | 'cancelled';
export type TicketKind = 'transit_damage' | 'defect' | 'installation' | 'wear' | 'care' | 'low_rating' | 'other';
export type Cover = 'covered' | 'not_covered' | 'goodwill';
export type ChargeStatus = 'none' | 'quoted' | 'accepted' | 'declined' | 'paid' | 'waived';
export type SpareStatus = 'to_arrange' | 'ordered' | 'ready' | 'fitted';

export interface TicketRow {
  id: string; number: string; order_id: string; order_number: string | null; order_line_id: string | null; line_name: string | null;
  contact_name: string | null; site_city: string | null; brand_code: string | null; kind: TicketKind; source: string; title: string;
  priority: 'normal' | 'urgent'; owner_id: string | null; owner_name: string | null; status: TicketStatus; in_warranty: boolean | null;
  cover: Cover | null; disputed_at: string | null; charge_status: ChargeStatus; charge_total: number; paid_amount: number;
  visit_on: string | null; visit_slot: Slot | null; visit_team_id: string | null; team_name: string | null; respond_by: string;
  due_at: string; first_response_at: string | null; escalation_level: number; resolved_at: string | null; created_at: string;
  updated_at: string; late: boolean; spares_open: number; files: number;
}

export interface TicketLine {
  id: string; sort: number; kind: 'work' | 'spare'; rate_id: string | null; product_id: string | null; description: string;
  shade: string | null; qty: number; rate: number; gst_rate: number; amount: number; spare_status: SpareStatus | null;
}

export interface WarrantyPart { part: string; material: string; months: number; until: string | null }
export interface TicketDetail {
  ticket: TicketRow & {
    body: string | null; warranty: { starts_on: string | null; in_warranty: boolean | null;
      pieces: { line_id: string; name: string; qty: number; set_no: number | null; parts: WarrantyPart[] }[] } | null;
    cover_by_name: string | null; cover_at: string | null; cover_note: string | null; dispute_note: string | null;
    charge_sent_at: string | null; charge_reply_at: string | null; charge_reply_by: string | null; paid_on: string | null;
    paid_mode: string | null; paid_ref: string | null; waive_reason: string | null; visit_note: string | null;
    resolution: string | null; cancelled_reason: string | null; order_status: string; delivered_at: string | null;
    installed_at: string | null; report_id: string | null;
  };
  lines: TicketLine[];
  events: { kind: string; body: string | null; by: string | null; at: string }[];
  pieces: { id: string; name: string; qty: number }[];
  can: { work: boolean; cover: boolean; manage: boolean; waive: boolean; pay: boolean; plan: boolean; spares: boolean; resolve: boolean };
  company: { upi: string | null };
}

export interface ServiceRate { id: string; code: string; name: string; unit: string; rate: number; gst_rate: number; hsn: string | null; active: boolean; sort: number }

export const STATUS: Record<TicketStatus, { label: string; tone: 'neutral' | 'ok' | 'warn' | 'bad' | 'accent' }> = {
  open: { label: 'New: call the customer', tone: 'accent' },
  cover_check: { label: 'Warranty check', tone: 'warn' },
  waiting_customer: { label: 'Waiting for the customer', tone: 'neutral' },
  to_fix: { label: 'To fix', tone: 'accent' },
  resolved: { label: 'Resolved', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

export const KIND: Record<TicketKind, string> = {
  transit_damage: 'Damaged on delivery', defect: 'Broken or not working', installation: 'Installation problem',
  wear: 'Wear and tear', care: 'Care or re-cushioning', low_rating: 'Low rating', other: 'Other',
};
export const STAFF_KINDS: TicketKind[] = ['defect', 'transit_damage', 'installation', 'wear', 'care', 'other'];

export const SOURCE: Record<string, string> = {
  staff: 'opened by staff', customer_link: "from the customer's link", damage_report: 'damage report', install_issue: 'from the installer',
  rating: 'from a low rating', partner: 'from a partner',
};

export const COVER: Record<Cover, string> = { covered: 'Covered by warranty', not_covered: 'Not covered', goodwill: 'Free, as goodwill' };

export const CHARGE: Record<ChargeStatus, string> = {
  none: 'No charge', quoted: 'Charge sent, waiting for the customer', accepted: 'Customer accepted, to collect',
  declined: 'Customer said no', paid: 'Paid', waived: 'Waived by the GM',
};

export const SPARE: Record<SpareStatus, string> = { to_arrange: 'To arrange', ordered: 'Ordered', ready: 'Ready', fitted: 'Fitted' };

export const PAY_MODES: Record<string, string> = { upi: 'UPI', bank: 'Bank transfer', cash: 'Cash', card: 'Card', cheque: 'Cheque', razorpay: 'Payment link' };

export const EVENT: Record<string, string> = {
  opened: 'Opened', note: 'Note', called: 'Customer called', to_check: 'Sent for warranty check', cover: 'Warranty decision',
  dispute: 'Decision disputed', lines: 'Charge lines', charge_sent: 'Charge sent', charge_accepted: 'Charge accepted',
  charge_declined: 'Charge declined', charge_back: 'Charge taken back', waived: 'Charge waived', paid: 'Payment', visit: 'Visit',
  spare: 'Spare part', resolved: 'Resolved', reopened: 'Reopened', reassigned: 'Handed over', priority: 'Priority',
  cancelled: 'Cancelled', late: 'Late',
};

/** What happens next, in a few words, for lists and the ticket header. */
export function nextStep(t: Pick<TicketRow, 'status' | 'first_response_at' | 'cover' | 'charge_status' | 'disputed_at' | 'visit_on' | 'spares_open'>): string {
  if (t.status === 'resolved' || t.status === 'cancelled') return '';
  if (!t.first_response_at) return 'Call the customer';
  if (t.disputed_at) return 'Operations to settle the warranty decision';
  if (t.status === 'cover_check') return 'QC to decide warranty cover';
  if (t.charge_status === 'quoted') return 'Waiting for the customer to accept the charge';
  if (t.charge_status === 'accepted') return 'Collect the charge, then fix';
  if (t.charge_status === 'declined') return 'Customer said no: resolve or change the charge';
  if (!t.cover && t.status === 'open') return 'Send for the warranty check';
  if (t.cover === 'not_covered' && t.charge_status === 'none') return 'Add the charge and send it';
  if (t.spares_open > 0) return 'Arrange the spare parts';
  if (!t.visit_on) return 'Plan the visit';
  return 'Fix and resolve';
}
