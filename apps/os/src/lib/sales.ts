'use client';

// Sales workspace: shared types, settings lists and small helpers.

import { useEffect, useState } from 'react';
import { supabase } from './supabase';

export interface Stage { code: string; name: string; sort: number; probability: number; is_closed: boolean; is_won: boolean }
export interface Coded { code: string; name: string; sort: number }
export interface Segment extends Coded { quote_validity_days: number; advance_pct: number; cover_page: boolean }
export interface Source extends Coded { sla_minutes: number }
export interface LostReason extends Coded { needs_note: boolean }
export interface Brand { id: string; code: string; name: string; tagline: string | null; instagram: string | null; website: string | null }

export interface SalesSettings {
  loaded: boolean;
  stages: Stage[];
  segments: Segment[];
  sources: Source[];
  lostReasons: LostReason[];
  brands: Brand[];
  stageName: (c?: string | null) => string;
  segmentName: (c?: string | null) => string;
  sourceName: (c?: string | null) => string;
  lostName: (c?: string | null) => string;
}

let cache: Omit<SalesSettings, 'stageName' | 'segmentName' | 'sourceName' | 'lostName'> | null = null;

export function useSalesSettings(): SalesSettings {
  const [s, setS] = useState(cache || { loaded: false, stages: [], segments: [], sources: [], lostReasons: [], brands: [] });
  useEffect(() => {
    if (cache) return;
    (async () => {
      const [st, sg, so, lr, br] = await Promise.all([
        supabase.from('lead_stages').select('*').eq('is_active', true).order('sort'),
        supabase.from('sales_segments').select('*').eq('is_active', true).order('sort'),
        supabase.from('lead_sources').select('*').eq('is_active', true).order('sort'),
        supabase.from('lost_reasons').select('*').eq('is_active', true).order('sort'),
        supabase.from('brands').select('id, code, name, tagline, instagram, website').eq('is_active', true).order('sort'),
      ]);
      cache = {
        loaded: true,
        stages: (st.data as Stage[]) || [],
        segments: (sg.data as Segment[]) || [],
        sources: (so.data as Source[]) || [],
        lostReasons: (lr.data as LostReason[]) || [],
        brands: (br.data as Brand[]) || [],
      };
      setS(cache);
    })();
  }, []);
  const name = (list: Coded[]) => (c?: string | null) => (c ? list.find((x) => x.code === c)?.name || c : '—');
  return {
    ...s,
    stageName: name(s.stages),
    segmentName: name(s.segments),
    sourceName: name(s.sources),
    lostName: name(s.lostReasons),
  };
}

export interface LeadRow {
  id: string; title: string; stage_code: string | null; segment_code: string | null; source_code: string | null;
  temperature: 'hot' | 'warm' | 'cold' | null; kind: string; product_interest: string | null;
  brand_id: string | null; brand_code: string | null; owner_id: string | null; owner_name: string | null;
  contact_id: string | null; contact_name: string | null; contact_is_company: boolean | null;
  contact_phone: string | null; contact_email: string | null; phone_visible: boolean;
  city: string | null; expected_value: number | null; probability: number | null;
  lost_reason_code: string | null; lost_note: string | null;
  next_followup_at: string | null; first_response_at: string | null; last_activity_at: string | null;
  deadline: string | null; closed_at: string | null; archived: boolean; scope: string; deleted_at: string | null;
  legacy_odoo_id: number | null; created_at: string; updated_at: string;
  architect_contact_id: string | null; architect_name: string | null; legacy_stage: string | null;
  confidence_pct?: number | null; weighted_value?: number | null; architect_kind?: string | null;
  contact_salutation?: string | null; contact_kind?: string | null; comment_count?: number; open_help?: number;
}

export interface QuoteRow {
  id: string; number: string | null; legacy_number: string | null; quote_type: string | null; state: string;
  revision: number; parent_quote_id: string | null; lead_id: string | null; lead_title: string | null;
  contact_id: string | null; contact_name: string | null; city: string | null;
  salesperson_id: string | null; salesperson_name: string | null; brand_id: string | null; brand_code: string | null;
  brand_name: string | null; segment_code: string | null; quote_date: string | null; valid_until: string | null;
  total_mrp: number | null; discount_pct: number | null; amount_untaxed: number | null; amount_total: number | null;
  max_line_discount: number; approval_status: string; approved_discount_pct: number | null; sent_at: string | null;
  archived: boolean; scope: string; created_at: string; updated_at: string;
}

export const LEAD_COLS = '*';

export const money = (n: number | null | undefined) =>
  n == null ? '—' : '₹' + Math.round(Number(n)).toLocaleString('en-IN');

export const moneyShort = (n: number | null | undefined) => {
  if (n == null) return '—';
  const v = Number(n);
  if (v >= 1e7) return '₹' + (v / 1e7).toFixed(2).replace(/\.?0+$/, '') + ' Cr';
  if (v >= 1e5) return '₹' + (v / 1e5).toFixed(1).replace(/\.0$/, '') + ' L';
  return money(v);
};

export const QUOTE_TYPE: Record<string, string> = {
  selection: 'Selection', primary: 'Primary', for_approval: 'For approval', final_approved: 'Final approved',
};
export const QUOTE_STATE: Record<string, string> = {
  draft: 'Draft', sent: 'Sent', confirmed: 'Confirmed', cancelled: 'Cancelled',
};
export const APPROVAL: Record<string, string> = {
  not_needed: 'Within limit', needed: 'Needs approval', pending: 'Waiting for approval',
  approved: 'Discount approved', rejected: 'Discount declined',
};

export function when(iso: string | null | undefined, withTime = true) {
  if (!iso) return '—';
  const d = new Date(iso);
  const today = new Date();
  const sameDay = d.toDateString() === today.toDateString();
  const tmr = new Date(today); tmr.setDate(today.getDate() + 1);
  const yest = new Date(today); yest.setDate(today.getDate() - 1);
  const time = d.toLocaleTimeString('en-IN', { hour: 'numeric', minute: '2-digit' });
  const day = sameDay ? 'Today' : d.toDateString() === tmr.toDateString() ? 'Tomorrow'
    : d.toDateString() === yest.toDateString() ? 'Yesterday'
      : d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: d.getFullYear() === today.getFullYear() ? undefined : 'numeric' });
  return withTime && !(d.getHours() === 0 && d.getMinutes() === 0) ? `${day}, ${time}` : day;
}

export function ago(iso: string | null | undefined) {
  if (!iso) return '—';
  const m = Math.round((Date.now() - new Date(iso).getTime()) / 60000);
  if (m < 1) return 'just now';
  if (m < 60) return `${m} min ago`;
  const h = Math.round(m / 60);
  if (h < 24) return `${h} h ago`;
  const d = Math.round(h / 24);
  if (d < 60) return `${d} d ago`;
  return when(iso, false);
}

export const isOverdue = (iso: string | null | undefined) => !!iso && new Date(iso).getTime() < Date.now();

/** Value for <input type="datetime-local"> (local time) */
export function toLocalInput(d: Date) {
  const p = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}T${p(d.getHours())}:${p(d.getMinutes())}`;
}
export function inDays(n: number, hour = 11) {
  const d = new Date(); d.setDate(d.getDate() + n); d.setHours(hour, 0, 0, 0); return d;
}

export const telHref = (phone?: string | null) => (phone ? 'tel:' + phone.replace(/[^\d+]/g, '') : undefined);
export function waHref(phone?: string | null, text?: string) {
  if (!phone) return undefined;
  let d = phone.replace(/\D/g, '');
  if (d.length === 10) d = '91' + d;
  return `https://wa.me/${d}${text ? '?text=' + encodeURIComponent(text) : ''}`;
}

export function rpcError(e: { message?: string } | null | undefined) {
  const m = e?.message || '';
  if (/permission denied|row-level security/i.test(m)) return 'You do not have permission to do this.';
  return m || 'Something went wrong.';
}

export const TEMP_TONE: Record<string, 'bad' | 'warn' | 'neutral'> = { hot: 'bad', warm: 'warn', cold: 'neutral' };

/** What the lead is about, without repeating the customer's name (imported leads often have title = name). */
export function leadSubtitle(l: { product_interest?: string | null; title?: string | null; contact_name?: string | null }): string {
  if (l.product_interest) return l.product_interest;
  // The card heading is contact_name || title, so only show the title when it adds something
  return l.title && l.contact_name && l.title !== l.contact_name ? l.title : '';
}
