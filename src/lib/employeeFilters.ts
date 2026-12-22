import { supabase } from './supabase';

// Who appears in month-based registers (Attendance Matrix, Payroll, Salary Register).
//
// Rule (agreed Dec 2026): an employee is on the rolls for a month if they are
// active, or if they are inactive but their Date of Leaving falls in or after
// that month, so their final month's attendance and salary still show.
// An inactive employee with no Date of Leaving is hidden everywhere.
// is_active null counts as active (same as the Staff screen).

type RollsProfile = { is_active?: boolean | null; date_of_leaving?: string | null };

/** month0 is 0-indexed (0 = January). */
export const isOnRollsInMonth = (p: RollsProfile, year: number, month0: number): boolean => {
  if (p.is_active !== false) return true;
  if (!p.date_of_leaving) return false;
  const monthStart = `${year}-${String(month0 + 1).padStart(2, '0')}-01`;
  return String(p.date_of_leaving).slice(0, 10) >= monthStart;
};

// Partner logins (dealers, franchises, architects) share the people list with staff once Minimal Stroke OS is live,
// but they are not employees: they never appear in attendance, leave, loans, payroll or the staff list.
// The database answers which logins are partners (os_non_staff_ids). Where it cannot answer (before the ERP is
// switched on), nobody is hidden, so the lists stay exactly as they are today.
let partnerIds: Promise<Set<string>> | null = null;
const loadPartnerIds = (): Promise<Set<string>> => {
  if (!partnerIds) {
    partnerIds = Promise.resolve(supabase.rpc('os_non_staff_ids'))
      .then(({ data, error }) => new Set<string>(error || !Array.isArray(data) ? [] : (data as string[])))
      .catch(() => new Set<string>());
  }
  return partnerIds;
};

/** The same rows without partner logins. */
export async function staffOnly<T extends { id: string }>(rows: T[] | null | undefined): Promise<T[]> {
  if (!rows) return [];
  const hide = await loadPartnerIds();
  return hide.size ? rows.filter((r) => !hide.has(r.id)) : rows;
}
