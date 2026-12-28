// Shared rules for which days of a leave count against the leave balance.
//
// Policy (agreed Dec 2026):
//  - An employee's weekly off inside a leave is NOT leave; it stays a paid off-day.
//  - A holiday for the employee's branch (or all branches) inside a leave is NOT leave.
//  - The second weekly off (weekly_off_day_2) only applies from SECOND_WEEKLY_OFF_FROM.
//    Before that date those days were working days.
//  - Sandwich rule (HR, from SANDWICH_FROM): a weekly off or holiday (or a run of them) with leave on BOTH sides
//    counts as leave too. Inside one leave request it is charged with that request; between two separate leaves it is
//    charged with whichever of the two is approved second. Payroll pays it as leave, or not at all if a side is absence.

export const SECOND_WEEKLY_OFF_FROM = '2026-12-01';
export const SANDWICH_FROM = '2026-12-01';

type ProfileLike = {
  weekly_off_day?: number | null;
  weekly_off_day_2?: number | null;
  branch?: string | null;
  multiple_branches?: string[] | null;
};

type HolidayLike = { date: string; branch?: string | null };

type LeaveLike = { start_date: string; end_date: string; is_half_day?: boolean | null };

/** Day of week (0 = Sunday) for a YYYY-MM-DD string, independent of time zone. */
const dayOfWeek = (dateStr: string) => new Date(`${dateStr}T00:00:00Z`).getUTCDay();

export const isWeeklyOffDate = (profile: ProfileLike, dateStr: string): boolean => {
  const dow = dayOfWeek(dateStr);
  const off1 = profile.weekly_off_day ?? 0; // default Sunday
  const off2 = profile.weekly_off_day_2 ?? -1;
  if (off1 >= 0 && dow === off1) return true;
  if (off2 >= 0 && dow === off2 && dateStr >= SECOND_WEEKLY_OFF_FROM) return true;
  return false;
};

export const holidayAppliesTo = (h: HolidayLike, profile: ProfileLike): boolean =>
  h.branch == null ||
  h.branch === 'All Branches' ||
  h.branch === profile.branch ||
  !!profile.multiple_branches?.includes(h.branch);

export const isHolidayDate = (profile: ProfileLike, holidays: HolidayLike[], dateStr: string): boolean =>
  holidays.some(h => String(h.date).slice(0, 10) === dateStr && holidayAppliesTo(h, profile));

/** All YYYY-MM-DD dates from start to end inclusive. */
export const datesInRange = (start: string, end: string): string[] => {
  const out: string[] = [];
  const d = new Date(`${start.slice(0, 10)}T00:00:00Z`);
  const last = new Date(`${end.slice(0, 10)}T00:00:00Z`);
  while (d <= last) {
    out.push(d.toISOString().slice(0, 10));
    d.setUTCDate(d.getUTCDate() + 1);
  }
  return out;
};

type OtherLeave = { id?: string; start_date: string; end_date: string; leave_type?: string | null };

const shiftDate = (dateStr: string, days: number) => {
  const d = new Date(`${dateStr.slice(0, 10)}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
};

/**
 * Days to deduct from the balance for a leave: weekly offs and holidays are skipped, half day = 0.5,
 * except sandwiched off-days (see the policy above), which count as full days.
 * `otherLeaves`: the employee's other APPROVED paid leaves (for off-days between two separate leaves).
 * `holidays` should cover about 10 days either side of the leave for that check.
 */
export const chargeableLeaveDays = (
  leave: LeaveLike & { id?: string }, profile: ProfileLike, holidays: HolidayLike[], otherLeaves: OtherLeave[] = [],
): number => {
  const isOff = (d: string) => isWeeklyOffDate(profile, d) || isHolidayDate(profile, holidays, d);
  const dates = datesInRange(leave.start_date, leave.end_date);
  let total = 0;
  for (const dateStr of dates) {
    if (isOff(dateStr)) continue;
    total += leave.is_half_day ? 0.5 : 1;
  }
  if (leave.is_half_day) return total;

  // off-days inside the request, between its first and last working day
  const work = dates.filter(d => !isOff(d));
  if (work.length >= 2) total += dates.filter(d => isOff(d) && d > work[0] && d < work[work.length - 1] && d >= SANDWICH_FROM).length;

  // off-days just before or after the request, when another approved paid leave is on the far side
  const paidOther = otherLeaves.filter(o => o.id !== leave.id && o.leave_type !== 'Unpaid');
  const covered = (d: string) => paidOther.some(o => d >= o.start_date.slice(0, 10) && d <= o.end_date.slice(0, 10));
  for (const dir of [-1, 1]) {
    if (!work.length) break;
    const edge = dir < 0 ? leave.start_date.slice(0, 10) : leave.end_date.slice(0, 10);
    if (isOff(edge)) continue; // the request itself starts/ends on an off-day: not sandwiched
    const block: string[] = [];
    let d = shiftDate(edge, dir);
    while (isOff(d) && block.length < 10) { block.push(d); d = shiftDate(d, dir); }
    if (block.length && covered(d)) total += block.filter(b => b >= SANDWICH_FROM).length;
  }
  return total;
};
