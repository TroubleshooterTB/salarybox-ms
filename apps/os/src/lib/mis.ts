// Reports (MIS): shared types and small helpers. Every figure is worked out by the database from what the other
// workspaces record; these screens only show it.

export type Attention = { kind: string; severity: number; title: string; cause: string; link: string; days: number };

export type Overview = {
  on: string;
  bookings: {
    this_month: number; this_month_count: number; last_month: number; last_month_same_day: number; target: number;
    by_brand: { brand: string | null; amount: number }[]; by_month: { month: string; amount: number }[];
  };
  order_book: { count: number; amount: number; by_stage: { booked: number; design: number; production: number; ready: number } };
  on_time: { delivered: number; on_time: number; pct: number | null; target: number };
  cash?: { collected_month: number; collected_today: number; by_mode: Record<string, number>; to_collect: number; over_60: number; to_pay_week: number };
  pipeline: { open_quotes: number; open_value: number; new_leads_week: number; leads_waiting: number };
  factory: { cards_open: number; cards_late: number; fpy_pct: number | null };
  today: { dispatches: number; installations: number; approvals: number };
  attention: Attention[];
  can?: { money: boolean; targets: boolean };
};

export const KIND_LABEL: Record<string, string> = {
  late_order: 'Late order', balance: 'Payment', late_po: 'Purchase', service: 'After-sales', costing: 'Costing',
  quote: 'Quote', export: 'Export',
};

export const sevTone = (s: number) => (s >= 3 ? 'bad' : s === 2 ? 'warn' : 'neutral') as 'bad' | 'warn' | 'neutral';

export const pct = (v: number | null | undefined) => (v == null ? '—' : `${Number(v).toLocaleString('en-IN', { maximumFractionDigits: 1 })}%`);

/** Change against an earlier figure, in words: "+12% on last month". */
export function change(now: number, before: number, what: string) {
  if (!before) return now ? `nothing ${what}` : '';
  const d = Math.round(((now - before) / before) * 100);
  return `${d >= 0 ? '+' : ''}${d}% on ${what}`;
}

export const MODE_LABEL: Record<string, string> = { cash: 'Cash', bank: 'Bank transfer', upi: 'UPI', cheque: 'Cheque', card: 'Card', razorpay: 'Online link' };

export function monthStart(d = new Date()) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-01`;
}
export function iso(d: Date) {
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}
export const monthName = (m: string) => new Date(m + 'T00:00:00').toLocaleDateString('en-IN', { month: 'long', year: 'numeric' });

export type Scorecard = {
  id: string; user_id: string; full_name: string; department: string | null; month: string; role_code: string; role_name: string | null;
  metrics: { metric: string; label: string; actual: number | null; target: number | null; weight: number; score: number | null }[];
  auto_score: number | null; rating: number | null; rating_note: string | null; rated_by_name: string | null; rated_at: string | null;
  score: number | null; status: 'to_review' | 'reviewed' | 'approved'; approved_by_name: string | null; approved_at: string | null;
  reports_to: string | null; manager_name: string | null; can_rate: boolean; can_approve: boolean;
};

export const SC_STATUS: Record<Scorecard['status'], { label: string; tone: 'warn' | 'neutral' | 'ok' }> = {
  to_review: { label: 'Waiting for the manager', tone: 'warn' },
  reviewed: { label: 'Rated, waiting for the GM', tone: 'neutral' },
  approved: { label: 'Approved', tone: 'ok' },
};
