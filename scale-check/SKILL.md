---
name: scale-check
description: Diagnose a report scale (scale_tag) and product_association_id (PA) that works in one environment (e.g. UAT) but not in another (US/EU/AU/QA) in the report_manager database. Use when someone says a scale is missing from a report, label/description is blank or "not available", or asks to health-check a scale or PA across envs.
---

# Scale + PA health check (read-only)

## Inputs
Scale tag (e.g. `VITDR_SCORE`), PA (0 = default), optional company code, and the envs involved. If missing, ask once.

## Steps
1. Run the checker on every env, working one (UAT) and failing ones first:
   `python3 check_scale_pa.py --env <US|EU|AU|UAT|QA> --scale <TAG> --pa <PA> [--company X] [--rows N] [--env-file path/to/DB.env]`
   The DB.env path can also come from the `DB_ENV_FILE` variable. It needs `<ENV>_HOST_RM`, `USERNAME_RM`, `PASSWORD_RM`. Never copy credentials into this repo.
2. Compare results across envs. Checks that fail only in the broken envs are the lead.
3. Confirm with direct SELECTs (never writes): compare `report_scales` rows for the scale (`scale_id`) and its parent, and the `narratives` rows for the parent's label/description statement ids (locale 2 = en_US, PA).
4. Give the user SQL to run themselves. Use `LIMIT` on UPDATEs, preview and backup first. Do not run writes.
5. Re-run the checker after the user applies the fix and report what is left.

## Checks (C01-C22, tables: scales, report_scales, report_scales_cutoff, narratives)
Details are in `check_scale_pa.sql`; each check has severity, table and a fix hint.

## What we learned (VITDR_SCORE, Dec 2026)
- **C04 duplicate/orphan children** (scale rows with `parent_id` NULL, 0 cutoffs): the report code treats a `parent_id` NULL row as a parent and reads `subScaleMap.get(id).get(0)`, which throws a NullPointerException that is caught and logged. The scale silently disappears. Look for "Exception Occured in getSubScalesV3" in app logs. Fix: delete the childless orphan rows (see `examples/fix_vitdr_score_orphans.sql`).
- **C07 parent label has no en_US narrative**: the parent still pointed to old statements. The user reported the scale appeared after repointing the parent to statements that have a locale 2 narrative for the PA. Fix: UPDATE the parent's `label_statement_id` / `description_statement_id` to the PA's statements (see `examples/fix_vitdr_score_parent.sql`). Check the statements' narrative is for the right PA before using them.
- **Cause pattern**: an upload created a duplicate parent and orphan children in prod instead of updating the parent in place, as it did in UAT.
- **C06 `is_active` NULL** on the parent is usually a false alarm (about 90-105 rows are NULL in every env, UAT works with it). Ignore unless the report still fails.
- Code path: report-manager `NarrativesServiceImpl` (SP `sp_get_reportScales`) and `TINarrativesServiceImpl` (Direct query), repo `DR-report-manager`.

## Notes
- The checker sets the session READ ONLY and only allows SELECT/WITH.
- `examples/` SQL is specific to scale 309 / parent 570; reuse the pattern, change the ids.
- Needs `pip install mysql-connector-python`.
