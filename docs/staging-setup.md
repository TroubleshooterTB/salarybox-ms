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

## 4. Preview app (later)
Create a **second** Vercel project from the same repo:
- Root directory: `apps/os`
- Production branch: `claude/quirky-ritchie-p9jjrc`
- Env vars: the staging URL and anon key

The live Vercel project is not changed. Its preview builds of the dev branch will fail after the monorepo move, which is expected and harmless: production builds from `main`, which is unchanged.
