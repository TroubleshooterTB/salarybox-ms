// Office and admin helpers: labels, file upload under os-files office/, opening a stored file.
import { supabase } from '@/lib/supabase';
import { compressImage } from '@/lib/files';

type Tone = 'neutral' | 'ok' | 'warn' | 'bad' | 'accent';

export const KIND: Record<string, string> = {
  gst: 'GST', tds: 'TDS', pf: 'PF', esi: 'ESI', pt: 'Professional tax', job_work: 'Job work', roc: 'ROC / MCA', income_tax: 'Income tax', licence: 'Licence', other: 'Other',
};
export const REPEAT: Record<string, string> = { monthly: 'Every month', quarterly: 'Every quarter', half_yearly: 'Every 6 months', yearly: 'Every year', once: 'Once' };
export const DOC_KIND: Record<string, string> = {
  lease: 'Lease', licence: 'Licence / approval', registration: 'Registration', agreement: 'Agreement', amc: 'Service contract (AMC)', trademark: 'Trademark', certificate: 'Certificate', other: 'Other',
};
export const POLICY_KIND: Record<string, string> = {
  fire: 'Factory fire', stock: 'Stock', transit: 'Transit (open policy)', staff_accident: 'Staff accident', machinery: 'Machinery', vehicle: 'Vehicle', liability: 'Liability', other: 'Other',
};
export const CLAIM: Record<string, { label: string; tone: Tone }> = {
  intimated: { label: 'Told the insurer', tone: 'warn' }, survey: { label: 'Survey', tone: 'warn' }, documents: { label: 'Papers sent', tone: 'warn' },
  settled: { label: 'Settled', tone: 'ok' }, rejected: { label: 'Rejected', tone: 'bad' }, withdrawn: { label: 'Withdrawn', tone: 'neutral' },
};
export const GATE_KIND: Record<string, string> = { visitor: 'Visitor', vendor_vehicle: 'Vendor vehicle', transporter: 'Transporter', material: 'Material', other: 'Other' };
export const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

export function dueTone(days: number | null | undefined, done = false): Tone {
  if (done) return 'ok';
  if (days == null) return 'neutral';
  if (days < 0) return 'bad';
  if (days <= 7) return 'warn';
  return 'neutral';
}
export function dueText(days: number | null | undefined) {
  if (days == null) return '';
  if (days < 0) return `${-days} day${days === -1 ? '' : 's'} late`;
  if (days === 0) return 'today';
  return `in ${days} day${days === 1 ? '' : 's'}`;
}

export async function uploadOfficeFile(folder: string, original: File): Promise<string> {
  const file = original.type.startsWith('image/') ? await compressImage(original) : original;
  const safe = file.name.replace(/[^a-zA-Z0-9._-]/g, '_').slice(-80);
  const path = `office/${folder}/${crypto.randomUUID()}-${safe}`;
  const { error } = await supabase.storage.from('os-files').upload(path, file, { contentType: file.type || undefined });
  if (error) throw error;
  return path;
}
export async function openStored(path: string) {
  const { data } = await supabase.storage.from('os-files').createSignedUrl(path, 600);
  if (data?.signedUrl) window.open(data.signedUrl, '_blank');
}

import { useEffect, useState } from 'react';
export interface Staff { id: string; full_name: string }
/** Active staff names for owner and deputy pickers. */
export function useStaff() {
  const [s, setS] = useState<Staff[]>([]);
  useEffect(() => {
    supabase.from('profiles').select('id, full_name').eq('is_active', true).order('full_name').then(({ data }) => setS((data as Staff[]) || []));
  }, []);
  return s;
}
