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

The live Vercel project's preview builds of the dev branch fail after the monorepo move. That is expected and harmless: live builds from `main`.
