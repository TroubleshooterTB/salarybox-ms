# Minimal Stroke OS: going live with real data

**Decided (GM, 23 Dec 2026):** the real app runs on the **live database**, next to SalaryBox. Staff keep their
SalaryBox logins. Attendance, leave and payslips shown in the OS are the real ones. Nothing is typed twice.

**What does not change (GM: "SalaryBox should not be affected till I say so"):** the SalaryBox app, its screens, its tables and its alert bell (OS alerts stay in the OS unless the GM switches `notify.salarybox_bell` on). An OS record never blocks SalaryBox from deleting a person or branch. The OS only **adds** new tables (checked:
no SalaryBox table, function or screen is edited, emptied or deleted). Payroll is never written.

**Rule:** each step marked **APPROVAL** waits for the GM's "go" in chat.

## A. What the GM does (about 20 minutes, once)

| # | What | Where |
|---|---|---|
| A1 | Share a **fresh Odoo backup with files** on Google Drive. | Odoo → Settings → Database → Backup (with filestore). |
| A2 | Make a **Supabase access token** for the move, and add it to GitHub as `LIVE_SUPABASE_ACCESS_TOKEN`. Revoke it after go-live. | supabase.com → Account → Access tokens; GitHub repo → Settings → Secrets → Actions. |
| A3 | Choose a **backup passphrase** and add it to GitHub as `LIVE_BACKUP_PASSPHRASE`. Keep it somewhere safe: it opens the backup taken before the change. | GitHub repo → Settings → Secrets → Actions. |
| A4 | Confirm the live database has **daily backups** (Supabase Pro plan). | Supabase → live project → Database → Backups. |
| A5 | List **who does what**: each person and their role (Sales Head, BDM, Field Sales, Store Manager, Accountant, Stores Keeper…). | Chat. |

The database password is **not** needed and must not be reset.

## B. Steps

| # | Step | Approval | Notes |
|---|---|---|---|
| B1 | **Check live (read-only).** Confirm live still matches what the OS was built on, and list what would be added. | – | Workflow "Live · add Minimal Stroke OS tables", `mode: check`. Writes nothing. |
| B2 | **Rehearse the Odoo import** from the fresh backup on a private copy of the database inside the work session, with real names. Check the counts against Odoo. | – | Real customer data never goes to staging (staging has test logins). The copy is deleted afterwards. |
| B3 | **Add the OS tables to live.** GM's choice: copy-paste the files in `supabase/live/` in order (see its README), after checking today's backup. Or the workflow route (`mode: apply`), which takes its own encrypted backup. | **APPROVAL 1** | Step 00 is read-only; its result is checked before step 01. |
| B4 | **The live OS website** (GM chose a new site, 23 Dec). Set up as in section E, after B3. | **APPROVAL 2** | Staging stays as the test copy. |
| B5 | **People and roles.** Give each person their role from list A5. Everyone else sees only My day and My page. | **APPROVAL 3** | Uses existing SalaryBox logins. |
| B6 | **Import Odoo to live**, real values: catalogue with photos, finishes, contacts, architects and other collaborators, enquiries with notes and follow-ups, quotes with material choices and files, orders, projects and tasks, recruitment list. | **APPROVAL 4** | The loader refuses live unless the bundle is real and the GM's approval line is given. The live key is added for this run only and removed after. |
| B7 | **Match Odoo salespeople to logins** so every enquiry, quote and order lands with the right person. | **APPROVAL 5** (name list) | Unmatched names stay visible to the Sales Head to hand out. |
| B8 | **Settings:** company details, quote terms, discount limits, targets and incentive slabs, Tally ledger names, cash points. | GM | Admin Studio. |
| B9 | **Switch on** the areas for the teams, area by area. | **APPROVAL 6** | Odoo stays open, read-only, for 1–2 months. |
| B10 | **Remove** the access token (A2) and the live import key. | – | – |

## E. The live website (new Vercel project)

It is a **third** Vercel project. The SalaryBox project and the staging project are not touched.

1. Vercel → **Add New… → Project** → import `TroubleshooterTB/salarybox-ms`.
2. **Project name:** `minimal-stroke-os`. **Root Directory:** `apps/os` (keep "Include files outside the root directory" on).
3. **Environment Variables**, from the **live** Supabase project → Project Settings → API (the same project SalaryBox uses):
   - `NEXT_PUBLIC_SUPABASE_URL` = `https://gxekdcwwzebvtxdlddkb.supabase.co`
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY` = the live **anon / publishable** key (the same one the SalaryBox site has)
   - `SUPABASE_SERVICE_ROLE_KEY` = the live **service_role / secret** key (server only; never shared in chat)
   - `CRON_SECRET` = any long random text (lets the daily and 7 pm runs start)
   - `NEXT_PUBLIC_APP_URL` = `https://minimal-stroke-os.vercel.app`
   - `SALARYBOX_URL` = `https://salarybox-ms.vercel.app` (until the "one app" day: attendance, leave, payslips and the SalaryBox admin open in the SalaryBox app, so nobody uses two places)
   - **Never** add `OS_TRY_AS` or `NEXT_PUBLIC_TRAINING_MODE` here.
4. **Settings → Git → Production Branch** = `os-live` (created 23 Dec at the tested version; GM approved its use). Only approved releases are pushed to `os-live`, so work in
   progress on the dev branch never reaches the team. Then **Deploy**.
5. Supabase (live) → Authentication → URL Configuration → add `https://minimal-stroke-os.vercel.app/**` to **Redirect URLs**
   (password reset links). Leave the Site URL as it is, so SalaryBox emails are unchanged.
6. Later (optional): `AI` key `ANTHROPIC_API_KEY` for card and bill reading; push and email keys as in staging-setup §6.

## C. Not from Odoo (Odoo never had them)

- Opening balances, stock and invoices come from **Tally** at the switch date (the Sr. Accountant's Excel export).
- Real costing comes from **Cost_sheet_MS.xlsx** (importer ready).
- Vendors and their rates: from the purchase files or typed in Purchase → Vendors.

## D. After go-live

- Daily for 2 weeks: System health and "Report a problem" are checked; fixes are tested on staging first.
- Staging keeps sample data only, for testing changes before they reach live.
