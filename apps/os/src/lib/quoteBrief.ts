// Quote requests (screens): the request's shape and the list of points the salesperson ticks to confirm.
import { type Dims, sizeText, topText } from '@/lib/quoteGuard';
import { money, when } from '@/lib/sales';

export interface BriefItem {
  product_id?: string | null; name?: string | null; qty?: string | number | null; dims?: Dims | null; finish?: string | null; note?: string | null;
  // added by the server when reading
  product_name?: string | null; product_code?: string | null; image_path?: string | null; catalogue_dims?: Dims | null; mrp?: number | null;
}
export interface BriefEvent { kind: string; body: string | null; at: string; by: string | null }
export interface Brief {
  id: string; ref_no: number; asked_by: string; assigned_to: string; lead_id: string | null; customer_name: string | null; customer_phone: string | null;
  city: string | null; brand_id: string | null; segment_code: string | null; items: BriefItem[]; budget: number | null; max_discount_pct: number | null;
  payment_schedule: string | null; delivery_by: string | null; due_at: string | null; urgent: boolean; instructions: string | null; transcript: string | null;
  voice_seconds: number | null; status: 'sent' | 'question' | 'understood' | 'quote_made' | 'done' | 'cancelled'; understood_at: string | null;
  quote_id: string | null; created_at: string; updated_at: string;
  has_voice: boolean; asked_by_name: string | null; recorded_by_name?: string | null; assigned_to_name: string | null; brand_name: string | null; schedule_text: string | null;
  quote_number: string | null; is_asker: boolean; is_maker: boolean; events: BriefEvent[];
}

export const BRIEF_STATUS: Record<Brief['status'], { label: string; tone: 'ok' | 'warn' | 'bad' | 'neutral' | 'accent' }> = {
  sent: { label: 'Waiting to be read', tone: 'warn' },
  question: { label: 'Question asked', tone: 'bad' },
  understood: { label: 'Understood · making it', tone: 'accent' },
  quote_made: { label: 'Quote being made', tone: 'accent' },
  done: { label: 'Quote sent', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' },
};

export interface Point { key: string; text: string; strong?: boolean; voice?: boolean }

export function itemText(it: BriefItem): string {
  const name = it.product_name || it.name || 'Item';
  const qty = Number(it.qty || 1);
  const size = sizeText(it.dims);
  const top = topText(it.dims);
  const cat = it.product_id && it.catalogue_dims ? sizeText(it.catalogue_dims) : '';
  const parts = [`${qty} × ${name}${it.product_code ? ` (${it.product_code})` : ''}`];
  if (size) parts.push(`size ${size}${cat && cat !== size ? ` (catalogue ${cat})` : ''}`);
  else if (cat) parts.push(`catalogue size ${cat}`);
  else if (!it.product_id) parts.push('size not given: ask');
  if (top) parts.push(top.toLowerCase());
  if (it.finish) parts.push(it.finish);
  if (it.note) parts.push(it.note);
  return parts.join(' · ');
}

/** Every point the salesperson must confirm, in order. */
export function briefPoints(b: Brief): Point[] {
  const out: Point[] = [];
  if (b.has_voice) out.push({ key: 'voice', text: `Listen to the voice note from ${b.asked_by_name || 'your manager'} to the end`, voice: true, strong: true });
  out.push({ key: 'customer', text: `Customer: ${b.customer_name || '—'}${b.city ? `, ${b.city}` : ''}${b.brand_name ? ` · ${b.brand_name}` : ''}` });
  b.items.forEach((it, i) => out.push({ key: `item${i}`, text: `Item ${i + 1}: ${itemText(it)}`, strong: true }));
  if (b.budget) out.push({ key: 'budget', text: `Customer's budget is about ${money(b.budget)}` });
  if (b.max_discount_pct != null) out.push({ key: 'discount', text: b.max_discount_pct > 0 ? `Discount: at most ${b.max_discount_pct}%` : 'No discount on this quote', strong: true });
  if (b.schedule_text) out.push({ key: 'payment', text: b.schedule_text });
  if (b.delivery_by) out.push({ key: 'delivery', text: `Customer wants delivery by ${when(b.delivery_by, false)}` });
  if (b.due_at) out.push({ key: 'due', text: `Quote needed by ${when(b.due_at)}${b.urgent ? ' (urgent)' : ''}`, strong: b.urgent });
  (b.instructions || '').split(/(?<=[.!?])\s+|\n+/).map((s) => s.trim()).filter(Boolean)
    .forEach((s, i) => out.push({ key: `note${i}`, text: s }));
  return out;
}
