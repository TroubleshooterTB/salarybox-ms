'use client';

// HR workspace: labels and shared lookups.
import { useEffect, useState } from 'react';
import { supabase } from './supabase';

type Tone = 'ok' | 'warn' | 'bad' | 'neutral' | 'accent';

export const STAGE: Record<string, { label: string; tone: Tone }> = {
  new: { label: 'New', tone: 'neutral' }, screening: { label: 'Screening', tone: 'neutral' }, interview: { label: 'Interview', tone: 'accent' },
  offer: { label: 'Offer', tone: 'warn' }, joined: { label: 'Joined', tone: 'ok' }, rejected: { label: 'Not selected', tone: 'bad' }, withdrew: { label: 'Withdrew', tone: 'neutral' },
};
export const OFFER: Record<string, { label: string; tone: Tone }> = {
  to_approve: { label: 'Salary waiting for GM/MD', tone: 'warn' }, approved: { label: 'Approved – send it', tone: 'accent' },
  declined_internal: { label: 'Salary not approved', tone: 'bad' }, sent: { label: 'Sent to candidate', tone: 'accent' },
  accepted: { label: 'Accepted', tone: 'ok' }, declined: { label: 'Declined by candidate', tone: 'bad' }, withdrawn: { label: 'Withdrawn', tone: 'neutral' },
};
export const SOURCE: Record<string, string> = { portal: 'Job portal', referral: 'Referral', walk_in: 'Walk-in', agency: 'Agency', campus: 'Campus', other: 'Other' };
export const STEP: Record<string, string> = { employee: 'Employee', team_leader: 'Team leader', gm: 'GM', md: 'MD' };
export const LETTER: Record<string, string> = {
  salary_certificate: 'Salary certificate', experience: 'Experience letter', relieving: 'Relieving letter', address_proof: 'Address proof letter',
  employment: 'Employment letter', confirmation: 'Confirmation letter', increment: 'Increment letter', offer: 'Offer letter',
};
export const ASSET_KIND: Record<string, string> = { phone: 'Phone', laptop: 'Laptop', tablet: 'Tablet', sim: 'SIM card', tool: 'Tool', vehicle: 'Vehicle', furniture: 'Furniture', other: 'Other' };
export const ASSET_STATUS: Record<string, { label: string; tone: Tone }> = {
  store: { label: 'In store', tone: 'neutral' }, issued: { label: 'With someone', tone: 'accent' }, repair: { label: 'In repair', tone: 'warn' },
  lost: { label: 'Lost', tone: 'bad' }, retired: { label: 'Retired', tone: 'neutral' },
};
export const REVIEW: Record<string, { label: string; tone: Tone }> = {
  self: { label: 'Waiting for the person', tone: 'neutral' }, manager: { label: 'Waiting for the manager', tone: 'warn' },
  to_approve: { label: 'Increment waiting for GM/MD', tone: 'warn' }, approved: { label: 'Approved', tone: 'ok' }, entered: { label: 'Entered in SalaryBox', tone: 'ok' },
};

export interface Person { id: string; full_name: string; department: string | null; job_title: string | null }

/** Everyone HR can see (HR only). */
export function usePeople() {
  const [people, setPeople] = useState<Person[]>([]);
  useEffect(() => {
    supabase.from('hr_people_list').select('id, full_name, department, job_title').eq('active', true).order('full_name').then(({ data }) => setPeople((data as Person[]) || []));
  }, []);
  return people;
}

export function inr(n: number | null | undefined) { return n == null ? '—' : '₹' + Number(n).toLocaleString('en-IN', { maximumFractionDigits: 0 }); }
