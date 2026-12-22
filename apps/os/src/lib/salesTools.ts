'use client';

// Sales tools: share links, offers, commission, visits. Shared helpers.
import { supabase } from './supabase';
import { rpcError } from './sales';

export type ShareKind = 'book' | 'product' | 'card' | 'approval';

/** Make a link for a customer and return its full address. */
export async function makeShareLink(kind: ShareKind, ref: string, lead?: string | null): Promise<{ url?: string; error?: string }> {
  const { data, error } = await supabase.rpc('os_share_make', { p_kind: kind, p_ref: ref, p_lead: lead || null });
  if (error) return { error: rpcError(error) };
  return { url: `${window.location.origin}/s/${data}` };
}

export const SHARE_LABEL: Record<ShareKind, string> = { book: 'Catalogue', product: 'Product', card: 'Visiting card', approval: 'Approval page' };

export const VISIT_KIND: Record<string, string> = {
  site_visit: 'Site visit', home_consult: 'Home consultation', showroom: 'Showroom visit', measurement: 'Measurement',
};
export const VISIT_STATUS: Record<string, { label: string; tone: 'ok' | 'warn' | 'bad' | 'neutral' | 'accent' }> = {
  booked: { label: 'Booked', tone: 'accent' }, done: { label: 'Done', tone: 'ok' },
  cancelled: { label: 'Cancelled', tone: 'neutral' }, no_show: { label: 'Customer not there', tone: 'warn' },
};
export const COMMISSION_STATUS: Record<string, { label: string; tone: 'ok' | 'warn' | 'neutral' }> = {
  to_approve: { label: 'To approve', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, paid: { label: 'Paid', tone: 'ok' },
};
export const CAMPAIGN_STATUS: Record<string, { label: string; tone: 'ok' | 'warn' | 'bad' | 'neutral' }> = {
  to_approve: { label: 'Waiting for the GM', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' },
  declined: { label: 'Declined', tone: 'bad' }, stopped: { label: 'Stopped', tone: 'neutral' },
};

export function monthStart(d = new Date()) { return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-01`; }
export function monthLabel(m: string) { return new Date(m + 'T00:00:00').toLocaleDateString('en-IN', { month: 'long', year: 'numeric' }); }
export function lastMonths(n: number) {
  const out: string[] = []; const d = new Date(); d.setDate(1);
  for (let i = 0; i < n; i++) { out.push(monthStart(d)); d.setMonth(d.getMonth() - 1); }
  return out;
}

/** Copy to the clipboard, falling back quietly. */
export async function copyText(t: string) { try { await navigator.clipboard.writeText(t); return true; } catch { return false; } }
