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
