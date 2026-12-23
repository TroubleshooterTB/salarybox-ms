# Adding Minimal Stroke OS to the live database: copy, paste, run

These files add the Minimal Stroke OS tables to the **live** Supabase project (the one SalaryBox uses).

- They **only add new tables**. No SalaryBox table, screen, rule or function is changed.
  - This was tested on a copy of the live layout: SalaryBox's tables, access rules and functions came out byte-for-byte the same.
- OS alerts do **not** appear in the SalaryBox bell. A switch can turn that on later, only if you want it.
- Nothing appears for anyone until the OS website is set up and areas are switched on. Every area starts switched off.
- If SalaryBox deletes a person or a branch, the OS never blocks it.

## Before you start
1. Supabase → the **live** project → **Database → Backups**. Check that there is a backup from today.
   - If there isn't one, or your plan has no backups, **stop and tell Claude**.
2. Choose a quiet time, for example after office hours. Each step takes under a minute.

## The steps, in this order
Open each file and copy **all of it**: click into the file, press Ctrl+A, then Ctrl+C. Then in Supabase:

1. Go to **SQL Editor → New query**.
2. Paste the file and press **Run**.
3. Use a **new query** for every file.

| Order | File | What it does | Changes anything? |
|---|---|---|---|
| 1 | `00_check_live_read_only.sql` | Checks live is ready. **Send Claude the result before going on.** | No |
| 2 | `01_add_os_tables_part_1_of_10.sql` | Adds OS tables (part 1) | Adds only |
| 3–11 | `02_…` to `10_add_os_tables_part_10_of_10.sql` | Adds the rest, one file at a time | Adds only |
| 12 | `11_check_result_read_only.sql` | Confirms everything is in. **Send Claude the result.** | No |

- The SQL Editor may save each line as it runs, so a step that shows an error can be **partly** done. That is safe (only new OS tables), and every change records itself when it finishes.
  - If a step shows an error: stop, send Claude the error, run `status_read_only.sql`, and Claude gives you a file that carries on from the right place. Don't run the next file.
- Each step ends by showing "Step NN of 10 done".
- Running a step twice is refused safely, with "Step already run".
- If Supabase says the query is too large to paste, tell Claude. It can split the step into smaller files.

## If you ever need to undo
Restore the backup from step "Before you start", or ask Claude for a removal script that drops only the OS tables. The SalaryBox data is never touched either way.
