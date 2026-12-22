# Testing Minimal Stroke OS on staging

Everything here happens on the **staging** copy. Nothing touches the live SalaryBox app or real customers.
Staging holds the Odoo catalogue, leads, quotes and orders with customer names and phones masked, plus test people.

## Part A — set up once (about 20 minutes)

### A1. The staging app on Vercel
Follow `docs/staging-setup.md` section 4 (a second Vercel project, root folder `apps/os`, branch
`claude/quirky-ritchie-p9jjrc`). In that project's **Settings → Environment Variables** add:

| Name | Value |
|---|---|
| `NEXT_PUBLIC_SUPABASE_URL` | `https://yydqivpfxzkwyienapyy.supabase.co` |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | staging **anon / publishable** key (staging Supabase → Project Settings → API) |
| `SUPABASE_SERVICE_ROLE_KEY` | staging **service_role / secret** key (same page) |
| `OS_TRY_AS` | `1` (turns on "Try as a person"; it refuses to work on any database but staging) |

Redeploy after saving. Never put the live project's keys here, and never add `OS_TRY_AS` to the live project.

Notes from setting it up:
- The Root Directory picker on the import screen only lists folders on `main`, where `apps/os` does not exist yet. Leave it as
  `./`, create the project, then type `apps/os` in **Settings → Build and Deployment → Root Directory**.
- The Production Branch can be set only after the branch has one deployment in the project: after a new commit on
  `claude/quirky-ritchie-p9jjrc` Vercel builds it as a preview; then set the branch and redeploy.
- Keys: staging Supabase → Project Settings → API Keys. Either the legacy pair (anon public + service_role) or the new pair
  (publishable + secret); use both from the same tab.

### A2. Your own Super Admin sign-in on staging
1. Staging Supabase → **Authentication → Users → Add user → Create new user**. Your email and a new password; tick **Auto Confirm User**.
2. Staging Supabase → **SQL Editor → New query**. Paste the **one** query below, change the email and name on the first line, **Run**.
   This is the only SQL for testing, and it goes on **staging only** (project `yydqivpfxzkwyienapyy`). There is no SQL to run on live.

```sql
with me as (select id from auth.users where email = 'you@example.com')
, p as (
  update public.profiles set role = 'Super Admin', full_name = 'Your name', status = 'Active', is_active = true
  where id = (select id from me) returning id
)
insert into public.user_access (user_id, user_type, role_template_id, department_code, is_active, notes)
select (select id from p), 'staff', (select id from public.role_templates where code = 'gm'), 'management', true, 'Super Admin (GM)'
on conflict (user_id) do update set role_template_id = excluded.role_template_id, department_code = excluded.department_code,
  is_active = true, notes = excluded.notes;
```

It should say "1 row affected". If it says 0, the email did not match the user you created in step 1.

### A3. Check
Open the staging app → sign in → go to `/studio`. You should see Admin Studio with every menu, including **Try as a person**.

Already done on staging for you: every module switched on, "approved devices only" off, 36 test people (one for every
job role, two field salespeople so team views have a team), a sample dealer **Casa Decor, Nashik** (owner Nikhil Agarwal,
staff Prerna Sethi) and an architect **Ar. Kavita Rao Studio**. The open imported leads, quotes and orders are shared
among the test salespeople (Rahul Patil, Rohan Pawar, Kunal Mehta, Pooja Patil, Sneha More).

## Part B — seeing the app as each person
- **As yourself** (Super Admin) you see every workspace and every record. Use the workspace menu (top left) to move between them.
- **As someone else:** Admin Studio → **Try as a person** → pick a name → **Try as**. The app opens on that person's
  first screen with their menus, lists and buttons only. A red bar at the bottom says who you are seeing it as;
  **Back to my account** returns you to Admin Studio. Every switch is recorded in the audit trail.
- Good pairs to compare: Sales Head Amit Shinde vs field salesperson Rahul Patil (team vs own leads), Accountant Meena Iyer vs
  Cost Accountant Nitin Bhat (money vs cost), Rahul Patil vs Nitin Bhat on the same quote (salespeople never see cost),
  dealer owner Nikhil Agarwal vs his staff Prerna Sethi (staff never see dealer prices), Ramesh Gaikwad (factory worker:
  only his page), Balu Shinde (security: only the gate log).
- Something wrong or unclear? Press **Report a problem** on that screen (bottom corner). It reaches Admin Studio → System health
  with a screenshot, so you don't need to note it elsewhere.

## Part C — one order from enquiry to after-sales (who does each step)
Do it in this order; each step names the person to "try as". Tick as you go.

| # | Step | Try as | Where |
|---|---|---|---|
| 1 | New enquiry (try a duplicate phone to see the warning) | Rahul Patil (field sales) | Sales → New enquiry |
| 2 | Log a call, set a follow-up, move the stage | Rahul Patil | Lead page |
| 3 | Ask for costing of a custom size, with a photo | Rahul Patil | Lead page → Request costing |
| 4 | Pick up the request, price it from a similar sheet | Nitin Bhat (cost accountant) | Costing → Queue |
| 5 | Make a Selection quote, then the Primary quote with material sets; give 25% discount | Rahul Patil | Quote builder |
| 6 | Approve the discount (above Rahul's 15%) | Amit Shinde (sales head) | Sales → Approvals |
| 7 | Mark sent, book the order | Rahul Patil | Quote page |
| 8 | Record the advance (UPI with reference) | Rahul Patil | Order page |
| 9 | Verify the payment | Meena Iyer (accountant) | Orders → Payments to verify |
| 10 | Upload and verify the signed quote; record material approval; site details | Kavita Desai (admin) / Rahul | Order page → four checks |
| 11 | Release the order (kickoff) | Sanjay Kale (OM) | Orders → Kickoff board |
| 12 | Design job: drawing, approval, final sign-off | Aditi Gokhale / Mihir Shah | Design |
| 13 | Check and lock the materials list and making steps | Akash Deshpande (production engineer) | Production → BOMs to check |
| 14 | Manufacturing order appears (MO/26-27/0271 onwards); print the factory sheet | Rajesh Patwardhan (factory manager) | Production |
| 15 | Work out what to buy; approve the POs (automatic ones need the OM) | Deepak Rane / Sanjay Kale | Purchase → My day |
| 16 | Receive the goods, quality check | Mahesh Shirke (stores) | Stores |
| 17 | Job work order to a vendor (wood work, powder coating); vendor link | Mahesh Shirke / Deepak Rane | Stores → Send for job work |
| 18 | Floor tablet: start/finish a job card with a badge | Santosh Pawar (line supervisor) | Production → Tablets and badges |
| 19 | Quality check, a failed check and rework approval | Manoj Salunkhe / Rajesh Patwardhan | Production → Checks due |
| 20 | Pack, print box labels, GST invoice, balance payment, dispatch gate | Ganesh Mane / Meena Iyer | Dispatch, Accounts |
| 21 | Plan the installation, sign-off with photo | Prakash Jadhav / Ravi Chavan | Dispatch → Installations |
| 22 | Customer link: tracking, warranty card, rating, "Need help?" | (open the link from the order page) | Customer page |
| 23 | Service ticket from the low rating, warranty decision | Manoj Salunkhe / Rahul Patil | After-sales |
| 24 | Vendor bill, payment, Tally export, CA pack | Meena Iyer | Accounts |
| 25 | Reports: overview, sales by person, money to collect | Vikram Deshmukh (MD) / yourself | Reports |

## Part D — the other workspaces (any order)
- **Partners:** as yourself, Partners → Casa Decor (discounts, credit, pincodes, logins). As Nikhil Agarwal: portal catalogue
  at dealer price, cart → order (the brand sample set is added to a first order), requests, my stock. As Prerna Sethi: MRP only.
  As Ar. Kavita Rao: refer a client, fees.
- **Marketing** (Isha Kapoor): campaign, post for approval (you approve as yourself), photo library, referrals, Google reviews.
- **HR** (Shweta Naik): job opening → candidate → interview → offer link; joining checklist; probation (6 months); review;
  letters; company items; announcement (then read it as anyone); staff purchase (60% off MRP).
- **Office** (Kavita Desai / Swati Kadam): filing deadlines, document vault, insurance, year-end checklist.
  Gate log as Balu Shinde.
- **Admin Studio** (yourself): users and access, role templates, sales settings (enter your real GSTIN and company details),
  numbering, notifications, feature switches, devices, audit trail, Odoo archive, system health, Ask the ERP.
- **My page** (anyone): attendance summary, job description to sign, letters, Google Calendar connect.

## Part E — your settings to enter while testing
Sales incentive slabs and increment bands (Sales settings / HR settings), referral rewards, Tally ledger names, TDS per vendor,
cash points and keepers, warranty months for Urban Jula, Google review links per brand, export details (IEC, LUT).

## Part F — round 2: walk the sample orders (about 1 hour)

Staging now has 13 sample orders (MS/SO/26-27/0001 to 0013), each stopped at a different step. Use **Admin Studio → Try as a person**; everyone now opens on **My day**. Tap a line on My day to open the work, do the step, then **Back to my account** and try the next person.

| # | Try as | What you should find on My day | Do this |
|---|---|---|---|
| 1 | Meena Iyer (Accountant) | Payment waiting: ₹1,00,000 cash on 0001 (Ananya Sharma) | Verify it |
| 2 | Sanjay Kale (OM) | 0002 (Kulkarni) ready to release | Release it |
| 3 | Amit Shinde (Sales Head) | A 22% discount waiting (Sneha Malhotra) | Approve or decline; then **Quotations → New quotation** and make one yourself |
| 4 | Mihir Shah / Aditi Gokhale (Design) | Courtyard Café custom bench, drawing sent | Record the customer's approval, then freeze |
| 5 | Akash Deshpande (Production Engineer) | 0004 (Mehta) materials list to check | Check and lock it |
| 6 | Deepak Rane (Purchase Manager) | 0005 Hotel Sunbird purchase order to approve | Approve and mark sent |
| 7 | Manoj Salunkhe (QC) | Wicker delivery waiting for its quality check | Pass it |
| 8 | Rajesh Patwardhan (Factory Manager) | 0008 (Iyer) failed frame | Decide: rework, scrap or use as is |
| 9 | Meena Iyer (Accountant) | 0009 (Patil) invoice draft | Issue it |
| 10 | Prakash Jadhav (Logistics) | 0010 (Rao) ready to ship; 0011 installation planned | Book the shipment; look at the installation calendar |
| 11 | Ravi Chavan (Install lead), on your phone | 0012 (Banerjee) on site, problem reported | Open the job |
| 12 | Rohan Pawar (Field sales) | 0013 (Kapoor) service ticket | Open it and take the next step |
| 13 | Nikhil Agarwal (Casa Decor) | Partner portal | See the dealer order; then as Amit Shinde review it |

Also try the **search box** (e.g. "Sharma", "0005", "Kiyoshi") and the **+ New** button as different people. Anything odd: **Report a problem** (bottom right) with a screenshot.

## Part G — round 3: the new look (about 30 minutes, alongside Part F)

Every screen was redesigned after round 1. While you walk the sample orders in Part F, check these on each screen you open:

1. **One line under the title** says what the screen is for.
2. **A progress bar and a "Next step" box** on every record page: order, quote, lead, design job, costing request,
   manufacturing order, job card, purchase order, bill, dispatch, installation, service ticket. Does the next step match
   what you would do? It turns red when something is late.
3. **Less on the screen:** rarely used actions (cancel, priority, add a line, settings) sit in folded boxes marked "···".
   Can you still find them?
4. **Shorter menus:** pages used less often sit under "More (n)" in the left menu. Is anything you use daily hidden there?
5. **Totals with icons** at the top of lists; red means needs attention, green means fine.
6. **On your phone:** open My day, an order and the installer job (Part F step 11). Nothing should run off the screen.

Good screens to compare before and after: Accounts → Accounts day (new), Purchase → a purchase order, Costing → a request,
Partners → Casa Decor (orders and statement first, settings folded), After-sales → a ticket.

Anything that feels wrong, too hidden or still too busy: **Report a problem** on that screen, or tell me in chat.

## Part H — round 4: what the sales team asked for (about 40 minutes)

Salespeople and franchise partners earn **incentives**; the word "commission" is not used on screens. Use "Try as" to switch people. Steps 1–7 are done as a **Field Sales** person, step 8 as the **Sales Head**, step 9 as the **GM**.

1. **New enquiry:** tap "Who is this?" (Mr./Mrs. or Architect, ID, PMC, Builder). Search "Brought by" and pick an architect,
   or add a new one from the search box. Set how sure you are (for example 50%) and the closing month. Save.
2. **Enquiry page:** the right side shows **Your forecast** and **Brought by**. Change the forecast once.
3. **Team discussion:** write `@` and pick the Sales Head. Ask something. As the Sales Head, check that it shows on
   My day ("Discussions you were tagged in") and that you can open the enquiry.
4. **Ask for help** on the same enquiry: choose the Sales Head and "Price or discount". As the Sales Head, answer it
   from **Sales → Help and team**. As the salesperson, see the answer on the enquiry and the Sales day.
5. **WhatsApp:** on the enquiry, tap WhatsApp. Pick "Follow-up", change a word, then tap Open WhatsApp. Your own WhatsApp
   opens with the message ready, and the enquiry's activity shows "Sent on WhatsApp".
6. **Pipeline:** each card shows "% sure", the closing month and the collaborator. The boxes at the top show the forecast
   and what is closing this month. Try the filter "Closing this month".
7. **Quote with pictures:** open a quote and tap "+ Picture" on a line to add a photo, render or drawing. Save, then Print.
   The line shows the picture, and every material-selection page shows it large above the swatches.
8. **Collaborators (Sales → Collaborators):** open one, log a meeting, and see the next meeting date move. Check the
   "Clients they brought" list. Architect and partner screens say "Collaboration", never fee or commission.
9. **My incentive (Sales day):** set a target for a salesperson in Reports → Sales targets. As that person, the card shows
   what has been earned, what was collected, and how much more to collect for the next slab.

The plan for the live sales pilot is in `docs/sales-pilot-launch.md`.
