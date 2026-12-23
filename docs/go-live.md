# Minimal Stroke OS: going live with real data

**Decided (GM, 23 Dec 2026):** the real app runs on the **live database**, next to SalaryBox. Staff keep their
SalaryBox logins. Attendance, leave and payslips shown in the OS are the real ones. Nothing is typed twice.

**What does not change:** the SalaryBox app, its screens and its tables. The OS only **adds** new tables (checked:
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
| B3 | **Add the OS tables to live.** An encrypted backup is taken first, then the new tables are added. | **APPROVAL 1** | `mode: apply` with the GM's approval line naming the newest change. |
| B4 | **The live OS website.** Connect it to the live database. The "Try as" switch is never set on it. | **APPROVAL 2** | Recommended: a new site (e.g. `minimal-stroke-os.vercel.app`) and keep staging for testing changes first. Or point the staging site at live and lose the test copy. |
| B5 | **People and roles.** Give each person their role from list A5. Everyone else sees only My day and My page. | **APPROVAL 3** | Uses existing SalaryBox logins. |
| B6 | **Import Odoo to live**, real values: catalogue with photos, finishes, contacts, architects and other collaborators, enquiries with notes and follow-ups, quotes with material choices and files, orders, projects and tasks, recruitment list. | **APPROVAL 4** | The loader refuses live unless the bundle is real and the GM's approval line is given. The live key is added for this run only and removed after. |
| B7 | **Match Odoo salespeople to logins** so every enquiry, quote and order lands with the right person. | **APPROVAL 5** (name list) | Unmatched names stay visible to the Sales Head to hand out. |
| B8 | **Settings:** company details, quote terms, discount limits, targets and incentive slabs, Tally ledger names, cash points. | GM | Admin Studio. |
| B9 | **Switch on** the areas for the teams, area by area. | **APPROVAL 6** | Odoo stays open, read-only, for 1–2 months. |
| B10 | **Remove** the access token (A2) and the live import key. | – | – |

## C. Not from Odoo (Odoo never had them)

- Opening balances, stock and invoices come from **Tally** at the switch date (the Sr. Accountant's Excel export).
- Real costing comes from **Cost_sheet_MS.xlsx** (importer ready).
- Vendors and their rates: from the purchase files or typed in Purchase → Vendors.

## D. After go-live

- Daily for 2 weeks: System health and "Report a problem" are checked; fixes are tested on staging first.
- Staging keeps sample data only, for testing changes before they reach live.
