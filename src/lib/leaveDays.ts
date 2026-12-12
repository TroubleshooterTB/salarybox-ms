// Shared rules for which days of a leave count against the leave balance.
//
// Policy (agreed Dec 2026):
//  - An employee's weekly off inside a leave is NOT leave; it stays a paid off-day.
//  - A holiday for the employee's branch (or all branches) inside a leave is NOT leave.
//  - The second weekly off (weekly_off_day_2) only applies from SECOND_WEEKLY_OFF_FROM.
//    Before that date those days were working days.

export const SECOND_WEEKLY_OFF_FROM = '2026-12-01';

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

/** Days to deduct from the balance for a leave: weekly offs and holidays are skipped, half day = 0.5. */
export const chargeableLeaveDays = (leave: LeaveLike, profile: ProfileLike, holidays: HolidayLike[]): number => {
  let total = 0;
  for (const dateStr of datesInRange(leave.start_date, leave.end_date)) {
    if (isWeeklyOffDate(profile, dateStr) || isHolidayDate(profile, holidays, dateStr)) continue;
    total += leave.is_half_day ? 0.5 : 1;
  }
  return total;
};
