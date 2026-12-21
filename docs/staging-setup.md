# Staging setup (one time)

Staging is a separate Supabase project. Live SalaryBox (`gxekdcwwzebvtxdlddkb`) is never written to: the migration workflow refuses to run against it.

## 1. Create the staging database
1. In Supabase, create a new project named **minimal-stroke-os-staging**. Use the same region as live, and save the database password in your password manager.
2. Note the **project ref**, which is the 20-letter code in the project URL (`https://supabase.com/dashboard/project/<ref>`).
3. Click **Connect** and copy the **Session pooler** connection string. GitHub's servers need the pooler. Put the password into it.

## 2. Add the secrets to GitHub
Go to Repository → Settings → Secrets and variables → Actions.

| Type | Name | Value |
|---|---|---|
| Secret | `STAGING_DB_URL` | Staging Session pooler connection string, from step 1 |
| Variable | `STAGING_PROJECT_REF` | Staging project ref, from step 1 |

Secrets are never pasted in chat or committed.

## 3. Copy the live table layout (no password needed)
1. Open the **live** project → **SQL Editor** → **New query**.
2. Paste the whole of `supabase/tools/export_live_schema.sql` and click **Run**. It only reads system catalogs: no rows, no employee data, no changes.
3. Click **Export → Download CSV** in the results panel, and attach the file in chat.
4. Claude turns it into `supabase/migrations/<date>_salarybox_baseline.sql`, tests it on a local copy, and pushes it. **Staging · apply migrations** then builds staging from it.

## 4. Staging app (to try Minimal Stroke OS)
Create a **second** Vercel project from the same repo. The live Vercel project is not touched.

1. Vercel → **Add New… → Project** → import `TroubleshooterTB/salarybox-ms`.
2. **Project name:** `minimal-stroke-os-staging`. **Root Directory:** `apps/os` (leave "Include files outside the root directory" on).
3. **Environment Variables** (all from the *staging* Supabase project → Project Settings → API):
   - `NEXT_PUBLIC_SUPABASE_URL` = `https://yydqivpfxzkwyienapyy.supabase.co`
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY` = the staging **anon / publishable** key
   - `SUPABASE_SERVICE_ROLE_KEY` = the staging **service_role / secret** key
   Never use the live project's keys here.
4. Click **Deploy**. Then **Settings → Git → Production Branch** = `claude/quirky-ritchie-p9jjrc`, and redeploy.

## 5. A login on staging
Staging has the table layout but no people. Create your own Super Admin login there:
1. Staging Supabase → **Authentication → Users → Add user → Create new user**. Use your email and a new password; tick **Auto Confirm User**.
2. Staging Supabase → **SQL Editor**, replace the email and run:
   ```sql
   update public.profiles set role = 'Super Admin', full_name = 'Your name'
   where id = (select id from auth.users where email = 'you@example.com');
   ```
3. Open the staging app, log in, and go to `/studio`.

The live Vercel project does not build the dev branch (the root `vercel.json` switches it off for that branch only), because its root folder is the repo root and the app now lives in `apps/os`. Preview the dev branch in the staging project. Live still builds from `main`.

## 6. Alert sender (phone push and email) — optional until Phase 1

The route `apps/os/src/app/api/os/notify/dispatch` delivers queued push and email alerts. `apps/os/vercel.json` runs it once a day (09:00 India time), which the free Vercel plan allows. On Vercel Pro, change the schedule to `*/5 * * * *` for alerts every 5 minutes. In-app alerts (the bell) need none of this.

Add these as **Environment Variables** in the staging Vercel project (Settings → Environment Variables):

| Name | Value |
|---|---|
| `CRON_SECRET` | any long random text; Vercel sends it to the route automatically |
| `SUPABASE_SERVICE_ROLE_KEY` | a staging secret key (`sb_secret_…`) |
| `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` | for phone push. Generate the key pair with `npx web-push generate-vapid-keys`; the subject is `mailto:` plus an admin email address |
| `RESEND_API_KEY`, `EMAIL_FROM` | for email; the free tier is enough. `EMAIL_FROM` is the verified sender, for example `Minimal Stroke OS <alerts@mail.minimalstroke.com>` |

Until push or email is set up, those alerts stay queued and nothing is lost. Alerts are never sent to the generated `<employee id>@minimalstroke.com` login addresses.
