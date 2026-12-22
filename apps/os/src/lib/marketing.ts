'use client';

// Marketing workspace: labels and who may do what.
import { useEffect, useState } from 'react';
import { supabase } from './supabase';

type Tone = 'ok' | 'warn' | 'bad' | 'neutral' | 'accent';

export const CHANNEL: Record<string, string> = {
  meta_ads: 'Facebook / Instagram ads', google_ads: 'Google ads', instagram: 'Instagram (no ads)', exhibition: 'Exhibition / event',
  print: 'Print / hoarding', whatsapp: 'WhatsApp', email: 'Email', referral: 'Referral', other: 'Other',
};
export const POST_CHANNEL: Record<string, string> = {
  instagram: 'Instagram', facebook: 'Facebook', youtube: 'YouTube', website: 'Website', whatsapp: 'WhatsApp status', pinterest: 'Pinterest', linkedin: 'LinkedIn',
};
export const POST_STATUS: Record<string, { label: string; tone: Tone }> = {
  draft: { label: 'Draft', tone: 'neutral' }, to_approve: { label: 'Waiting for the GM', tone: 'warn' },
  approved: { label: 'Approved', tone: 'ok' }, changes: { label: 'Changes asked', tone: 'bad' },
  published: { label: 'Posted', tone: 'accent' }, dropped: { label: 'Dropped', tone: 'neutral' },
};
export const BROADCAST_STATUS: Record<string, { label: string; tone: Tone }> = {
  draft: { label: 'Draft', tone: 'neutral' }, to_approve: { label: 'Waiting for the GM', tone: 'warn' },
  approved: { label: 'Approved', tone: 'ok' }, queued: { label: 'Ready to send', tone: 'accent' }, cancelled: { label: 'Cancelled', tone: 'neutral' },
};
export const SPEND_KIND: Record<string, string> = { ads: 'Ads', stall: 'Stall / venue', travel: 'Travel', printing: 'Printing', samples: 'Display pieces / samples', other: 'Other' };
export const ASSET_KIND: Record<string, string> = { photo: 'Photo', video: 'Video', catalogue: 'Catalogue', brochure: 'Brochure', logo: 'Logo', other: 'Other' };

/** Marketing staff edit; only the GM or MD approve posts and broadcasts. */
export function useMarketingRole() {
  const [role, setRole] = useState({ staff: false, top: false, ready: false });
  useEffect(() => {
    Promise.all([supabase.rpc('os_marketing_staff'), supabase.rpc('os_is_top_exec', {})]).then(([s, t]) =>
      setRole({ staff: !!s.data, top: !!t.data, ready: true }));
  }, []);
  return role;
}

export function stars(n: number) { return '★'.repeat(n) + '☆'.repeat(5 - n); }
