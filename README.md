# Minimal Stroke OS

Monorepo for Minimal Stroke OS: today's SalaryBox app growing into the company ERP.

| Path | What |
|---|---|
| `apps/os` | The OS app (Next.js). It holds SalaryBox now and will hold the ERP workspaces. |
| `apps/urbanjula` | *(coming)* The Urban Jula storefront |
| `packages/ui` | Design system: direction A, **Studio mono** |
| `supabase/migrations` | Database migrations, applied to **staging** by GitHub Actions |
| `supabase/legacy` | Historical SQL files, kept for reference only |
| `prototype` | Static clickable design demo |
| `docs` | Setup notes (start with `docs/staging-setup.md`) |

```bash
npm install
npm run dev     # runs apps/os
npm run build
```

**Safety:**
- Live SalaryBox deploys from `main`, which is untouched.
- ERP work happens on the dev branch against a separate staging database.
- Dumps, backups and `.env` files are git-ignored and never committed.
