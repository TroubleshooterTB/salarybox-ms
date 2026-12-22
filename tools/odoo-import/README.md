# Odoo → Minimal Stroke OS importer

The importer copies the Odoo 19 backup into Minimal Stroke OS:

- finish masters with their swatches;
- the catalogue, with product photos;
- contacts, leads, and quotes, including each quote line's material sets.

It works in two steps:

1. **`extract.py`** reads a restored Odoo database and the backup zip's filestore. It writes a **bundle** with the data as JSON, compressed WebP images, source counts, and `catalogue_cleanup.csv`.
2. **`load.py`** upserts the bundle into the **staging** project through the Supabase REST and Storage APIs. It then prints a reconciliation table (Odoo count against staging count) and records an `import_runs` row.

## Rules

- **Do not commit** the backup, the bundle or the cleanup sheet. They contain business data. Keep them in the session scratchpad and delete them when the work is done. `.gitignore` already blocks `*.dump`, `dump.sql` and `filestore/`.
- **Mask customer details on staging** with `--mask`:
  - **Replaced with fake values that stay the same on every run:** customer, architect and partner names, phones, emails, street addresses, pincodes and GSTINs.
  - **Left out:** lead titles, client references and all files. Note, email and WhatsApp texts are replaced with "(text kept for the launch import)", and personal fields in tracked changes are skipped. The history itself (who, when, which stage) still comes across.
  - **Kept:** city, state, stages, sources, amounts and staff names.
  - Real details go in only at launch.
- **`load.py` only loads into the staging project.** It exits if pointed at any other URL. Live SalaryBox can never be a target.
- **The staging secret key is never in code, files or chat.** It is saved once in the session's secure credential store for `yydqivpfxzkwyienapyy.supabase.co`, and the proxy adds it to each request in the `apikey` header. On your own machine you can export `OS_IMPORT_APIKEY` instead.

## Run

```bash
# 1. Restore the Odoo dump into a scratch Postgres (once): database "odoo"
# 2. Build the bundle (about 2 minutes with images)
python3 -I tools/odoo-import/extract.py --zip /path/backup.zip --out /scratch/odoo-bundle --mask
# 3. Load into staging and reconcile (safe to re-run: every row has a stable id)
python3 -I tools/odoo-import/load.py --bundle /scratch/odoo-bundle
```

## History (`history.py`, run by `extract.py`)

Staging with real note text (the GM's choice, 22 Dec 2026): `extract.py --mask --real-notes` copies note, email, WhatsApp, task and meeting texts with every phone number and email address inside them replaced; names of projects, tasks, meetings and candidates stay masked. Load just the notes with `load.py --only lead_activities,odoo_archive`.


- **Lead activity log:** Odoo log notes, emails, WhatsApp and SMS messages, stage and owner changes, and open follow-ups (open ones also set the lead's next follow-up date). Each entry keeps its Odoo author and shows "from Odoo".
- **Lead tags.**
- **Notes from Odoo on quotes and contacts**, and Odoo projects, tasks and calendar meetings, all in a read-only Odoo archive (Studio → Odoo archive). Meetings linked to a lead go on that lead's log instead.
- **Files** on leads, quotes, contacts and tasks, including files attached to messages (only without `--mask`).
- **The Studio recruitment list**, imported as candidates in HR → Hiring.
- **Not in Odoo, so not imported:** invoices, payments, stock and opening balances. These come from Tally at cutover.

## Mapping

| Odoo | Minimal Stroke OS |
|---|---|
| `x_fabric_selection`, `x_client_selections`, `x_powder_coating_selec`, `x_weaving_type_selecti`, `x_wood_*`, `x_stone_type_selection`, `x_glass_type_selection` with `x_studio_image` | `finish_options` (9 families) and the `os-catalogue/finishes/…` swatches |
| `product_category` | `product_categories` |
| `product_template`; used on 2 or more quote lines → catalogue (`is_catalogue`), otherwise archived but kept for history | `products` and `os-catalogue/products/…` |
| `res_partner` (not users or companies); client type → kind; Aparna and Wolf Indore → `scope = archive` | `contacts` |
| `crm_lead` with stage, source, lost reason; owner name kept | `leads` |
| `sale_order` (quotation stage → Selection / Primary / For approval / Final approved) | `quotes` |
| `sale_order_line`, with 25 fixed slot columns | `quote_lines`, plus one `quote_line_material_sets` row with `quote_material_choices` per filled slot |

`catalogue_cleanup.csv` lists the catalogue products by how often they were quoted. For each product, the user fills in brand, series, collection, category and the new code. A later run applies these edits.
