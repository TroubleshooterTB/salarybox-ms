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
| Secret | `LIVE_DB_URL_READONLY` | **Live** project's Session pooler connection string. Used only by the one-time schema export, which only reads. Delete it once the baseline is committed. |

Secrets are never pasted in chat or committed.

## 3. What happens next (done by Claude)
1. Claude changes `.github/triggers/staging-baseline` and pushes. The **Staging · export live schema** workflow saves the live table structure (no rows) as a 3-day download.
2. Claude reviews it and commits it as the first migration, `supabase/migrations/<date>_salarybox_baseline.sql`.
3. **Staging · apply migrations** then builds staging from it. Every later ERP migration is applied the same way on each push to the dev branch.

## 4. Preview app (later)
Create a **second** Vercel project from the same repo:
- Root directory: `apps/os`
- Production branch: `claude/quirky-ritchie-p9jjrc`
- Env vars: the staging URL and anon key

The live Vercel project is not changed. Its preview builds of the dev branch will fail after the monorepo move, which is expected and harmless: production builds from `main`, which is unchanged.
