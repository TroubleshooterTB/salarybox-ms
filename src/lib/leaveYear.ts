// Which year's leave balance the app shows.
// The new year's leave starts on 6 January, not 1 January: December's salary is processed in the first days of
// January, and people still apply for their December leaves from the December balance until then.
// A leave itself is always counted against the year it starts in (a December leave comes off the December balance).

/** Day in January from which the new year's leave is shown. */
export const LEAVE_YEAR_STARTS_ON_JAN = 6;

/** Today's date in India as YYYY-MM-DD, whatever the phone's own time zone. */
export function todayInIndia(now: Date = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Kolkata', year: 'numeric', month: '2-digit', day: '2-digit' }).format(now);
}

/** The leave year to show today: last year until 5 January, this year from 6 January. */
export function shownLeaveYear(now: Date = new Date()): number {
  const [y, m, d] = todayInIndia(now).split('-').map(Number);
  return m === 1 && d < LEAVE_YEAR_STARTS_ON_JAN ? y - 1 : y;
}

/** The leave year a leave is counted in: the year of its start date. */
export function leaveYearOf(date: string): number {
  return Number(date.slice(0, 4));
}
