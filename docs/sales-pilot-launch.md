# Sales pilot on live: plan and approval points

**What:** only the Sales area of Minimal Stroke OS goes live, and only for the sales team, with real data.

**What stays unchanged:**
- The SalaryBox app employees use every day. Its screens and code are not touched.
- SalaryBox data is only read. Payroll is never written.
- Only **new** tables are added to the live database.

**Odoo:** runs alongside for 2–3 weeks as a fallback and history reference. Nobody has to type the same work in both.

**Rule:** every step marked **APPROVAL** waits for the GM's "go" in chat. Nothing is done on live without it.

## Before the pilot (on staging, sample data)

| # | Step | Who | Time |
|---|---|---|---|
| S1 | Test the new sales screens on staging: forecast, collaborators, team discussion, ask for help, my incentive, quote pictures, WhatsApp messages (testing guide, Part H). | GM, Sales Head and 1–2 salespeople | 1–2 days |
| S2 | Fix what the test finds, and test again. | Claude | Same day |
| S3 | **Decide:** who is in the pilot (names and roles), and the incentive slabs and this month's targets. | GM | 30 min |

## Going live (one working day once S1–S3 are done)

| # | Step | Approval | Notes |
|---|---|---|---|
| L1 | GM shares a **fresh Odoo backup** (Google Drive). | – | Same way as before. It never goes into the code. It is deleted afterwards. |
| L2 | Rehearse the full import on staging from that backup, with real names. Check that the record counts match. | – | Staging only. Counts go to the GM. |
| L3 | Add the ERP tables to the **live** database through the same guarded migration workflow staging uses. | **APPROVAL 1** | These are all new tables. Existing SalaryBox tables gain no required columns. They were tested first on staging, which has the same structure as live. A database backup is taken just before. |
| L4 | Create the live Minimal Stroke OS website (a new Vercel project for `apps/os`, connected to the live database). | **APPROVAL 2** | Separate from the SalaryBox website. The "Try as" switch is **never** set on it. |
| L5 | Give the pilot people their sales roles (Sales Head, BDM, Field Sales, Store Manager…) using their existing SalaryBox logins. | **APPROVAL 3** (list of names → roles) | Everyone else sees no change. |
| L6 | Import real Odoo data into live (no masking): catalogue with photos, finishes, contacts, enquiries, quotes, collaborators and history. | **APPROVAL 4** | The loader is locked to staging today. It is unlocked for live only for this one run, by a flag that needs the GM's go. Counts are checked against Odoo afterwards. |
| L7 | Match Odoo salesperson names to people (e.g. "Sakshi Kankriya" → her login), so every imported enquiry lands in the right pipeline. | **APPROVAL 5** (the name list) | Uses the Super Admin-only matching step. |
| L8 | Enter this month's targets and the incentive slabs. The Sales Head gives each collaborator an owner. | GM / Sales Head | About 500 architects, IDs and builders come from Odoo. Owners can be set in bulk. |
| L9 | 30-minute training: the Sales day, logging a call, forecast, collaborators, quotes with pictures, WhatsApp, ask for help. | – | Uses the role videos and the guided tour. |
| L10 | Switch Sales on for the pilot team. From now on, new enquiries go into Minimal Stroke OS. | **APPROVAL 6** | Odoo stays open as a fallback. |

## During the pilot (2–3 weeks)

- **Daily:**
  - Claude checks System health and the "Report a problem" queue.
  - Fixes go to staging first, then live with approval.
- **Weekly (15 min):** the GM and Sales Head review what is working, what is missing, and whether data matches Odoo.
- **End of pilot:** decide whether to stop using Odoo for sales and which area goes next (for example Orders, then Accounts).

## What comes from Odoo and SalaryBox (so launch needs little typing)

- **Odoo:**
  - catalogue (about 615 reused products) with photos, and 879 finishes with swatches;
  - about 2,700 contacts, including about 500 architects, interior designers and builders as collaborators;
  - 1,825 enquiries with notes and follow-ups, and 1,311 quotes with their material choices;
  - who brought each enquiry (215) and quote (233);
  - how sure each open enquiry was (724), and the priority stars as hot / warm / cold (804).
- **SalaryBox:**
  - people, logins, branches and reporting lines;
  - attendance and leave (used for visit booking and help routing).
  - Nothing is re-entered.

## Safety

- The live SalaryBox app and its tables are untouched. The pilot uses a separate website.
- Each live step has its own approval, and a backup is taken before the database step.
- Customer phone numbers stay masked for anyone who is not the owner or their manager.
- Architects and designers never see the word "commission". Screens say "collaboration".
