# Cost sheet importer

Loads the cost sheet workbook (MASTER COST SHEET and Sheet1) into the Phase 2b costing tables on staging, or on live with `--live` and the GM approval line in `OS_IMPORT_LIVE_APPROVAL`. Columns are found by their header names; each row keeps the multiplier its price formula uses (rows not at x3.8 / x2.8 get a price group `excel_x2_5` etc.).
The workbook, the bundle and the review workbook hold costs: keep them in the session scratch area, never in git.

1. `python3 -I tools/costing-import/extract.py --xlsx <Cost_sheet_MS.xlsx> --out <scratch>/costing-bundle`
   - reads the input columns only (weights, rates, metres, fixed amounts); skips the empty template rows;
   - one material per (material column, rate) pair, e.g. "Aluminium @ 375/kg"; a weight with no rate becomes
     "… (rate to set)" so the sheet shows the missing rate;
   - product names merged over variant rows are filled in; type names are cleaned to a standard list;
   - keeps the Excel TOTAL, GRAND TOTAL, price, Zoho cost and suggested price for comparison;
   - photos embedded in the rows are saved as WebP.
2. `python3 -I tools/costing-import/load.py --bundle <scratch>/costing-bundle --review <scratch>/costing_review.xlsx`
   - staging only (live is refused); the staging key comes from the session's network proxy or `OS_IMPORT_APIKEY`;
   - materials and rates load as approved; sheets load as approved standard sheets (source excel), MASTER at the
     brand multiplier and Sheet1 at the Alu framing multiplier (`price_group alu_framing`);
   - sheets are linked to catalogue products by name and type, one sheet per product; product MRPs are not changed;
   - `os_costing_import_finish()` then recomputes every sheet on the server and takes the approved snapshot;
   - re-runnable: upserts on the Excel row reference (`MASTER!R3`) and replaces each sheet's lines.
   - The review workbook lists Excel totals that differ from the recomputed ones, rows without a product link,
     every row with a note, and the materials.

Local test: `--local http://localhost:3001` against a local PostgREST, with `OS_IMPORT_LOCAL_JWT` set to a
service_role token for that server (photos are skipped).
