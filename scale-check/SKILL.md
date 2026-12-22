---
name: scale-check
description: Diagnose a report scale (scale_tag) and product_association_id (PA) that works in one environment (e.g. UAT) but not in another (US/EU/AU/QA) in the report_manager database. Use when someone says a scale is missing from a report, label/description is blank or "not available", or asks to health-check a scale or PA across envs.
---

# Scale + PA health check (read-only)

## Inputs
Scale tag (e.g. `VITDR_SCORE`), PA (0 = default), optional company code, and the envs involved. If missing, ask once.

## Steps
1. Compare all envs in one go (checks matrix, plus a diff of the scale's `report_scales` rows and parent narratives against the working env):
   `python3 compare_envs.py --scale <TAG> --pa <PA> [--ref UAT] [--envs UAT,US,EU,AU,QA] [--company X]`
   Read the diff first: rows `+ only in <env>` / `- missing in <env>` show exactly what differs from the working env.
   For one env in detail (full rows and fix hints):
   `python3 check_scale_pa.py --env <US|EU|AU|UAT|QA> --scale <TAG> --pa <PA> [--company X] [--rows N] [--env-file path/to/DB.env]`
   The DB.env path can also come from the `DB_ENV_FILE` variable. It needs `<ENV>_HOST_RM`, `USERNAME_RM`, `PASSWORD_RM`. Never copy credentials into this repo.
2. Compare results across envs. Checks that fail only in the broken envs are the lead.
3. Confirm with direct SELECTs (never writes): compare `report_scales` rows for the scale (`scale_id`) and its parent, and the `narratives` rows for the parent's label/description statement ids (locale 2 = en_US, PA).
4. Generate the fix SQL for each broken env (prints only, with preview, backup, `LIMIT` and the real ids):
   `python3 suggest_fix.py --env <ENV> --scale <TAG> --pa <PA> [--ref UAT]`
   It covers orphan children (C04), a parent whose label/description has no narrative (C07, repoints to the reference env's statements when they have a narrative here) and stray duplicate parents. Anything it cannot fix is listed under "NOT auto-fixable". Review it, then give it to the user to run. Never run writes yourself.
5. Re-run `compare_envs.py` after the user applies the fix and report what is left. A leftover C06 (`is_active` NULL) alone is expected.

## Checks (C01-C22, tables: scales, report_scales, report_scales_cutoff, narratives)
Details are in `check_scale_pa.sql`; each check has severity, table and a fix hint.

## What we learned (VITDR_SCORE, Dec 2026)
- **C04 duplicate/orphan children** (scale rows with `parent_id` NULL, 0 cutoffs): the report code treats a `parent_id` NULL row as a parent and reads `subScaleMap.get(id).get(0)`, which throws a NullPointerException that is caught and logged. The scale silently disappears. Look for "Exception Occured in getSubScalesV3" in app logs. Fix: delete the childless orphan rows (see `examples/fix_vitdr_score_orphans.sql`).
- **C07 parent label has no en_US narrative**: the parent still pointed to old statements. The user reported the scale appeared after repointing the parent to statements that have a locale 2 narrative for the PA. Fix: UPDATE the parent's `label_statement_id` / `description_statement_id` to the PA's statements (see `examples/fix_vitdr_score_parent.sql`). Check the statements' narrative is for the right PA before using them.
- **Cause pattern**: an upload created a duplicate parent and orphan children in prod instead of updating the parent in place, as it did in UAT.
- **C06 `is_active` NULL** on the parent is usually a false alarm (about 90-105 rows are NULL in every env, UAT works with it). Ignore unless the report still fails.
- Code path: report-manager `NarrativesServiceImpl` (SP `sp_get_reportScales`) and `TINarrativesServiceImpl` (Direct query), repo `DR-report-manager`.

## When the user asks "why does this anomaly break the report / which code part reads it"
Trace the anomaly into the report-manager code (repo `DR-report-manager`, usually `~/Repos/REPORT_narratives/DR-report-manager`; locate it if the path differs).
1. Name the anomaly (check id, table, column, bad value).
2. `grep -rn` the column or field in `src/main/java` (e.g. `labelStatementId`, `parentId`, `getParentId`) and in `scripts/**/StoredProcedures/Rollout/` for the SP versions (use the latest folder).
3. Follow the data: SP/query -> service -> DTO -> where it is consumed. Entry points seen so far:
   - `sp_get_reportScales` (`scripts/16_R.6.0/.../sp_get_reportScales.sql`): joins `report_scales` to `scales` by scale_tag and group_type, walks up parents, `order by code`.
   - `ReportScalesRepository.getReportScalesByScaleTagsAndGroupTypesDirect` + `ReportScalesServiceImpl.fetchParentScalesForDTO` (Direct path, used by `TINarrativesServiceImpl`).
   - `NarrativesServiceImpl`: `getUniversalScaleNarratives` (SP path), `getSubScalesV3` (about L893-967; childless `parent_id` NULL row hits `firstReportScaleChild.get(0)` about L913-915), `getNarrativesMapByStatementIdsLocaleAndRole`, `getCustomNarrative` (returns null when no narrative).
   - `TINarrativesServiceImpl.getScales` / `getSubScales`: builds `parentReportScales` in a HashMap keyed by scale tag from rows with `parent_id` NULL (a later row overwrites an earlier one), then `subScaleMap.get(...)`; skips a scale when it has no cutoffs.
   Line numbers drift; find methods by name.
4. Look for what breaks: unguarded null/`.get(0)`, a `catch (Exception)` that only logs and returns a partial list, HashMap overwrite by scale tag, ordering that changes which row wins, `continue` branches that skip the scale silently.
5. Answer with file and line, the exact condition, and the effect on the report (scale missing, blank label, wrong text). Say plainly what was read from code and what was verified. Example of a miss: code reading said a null label should not drop the scale, but the user saw it return after fixing the label, so the code path for that was not fully understood.
6. Tell the user which app log line to search to confirm, e.g. "Exception Occured in getSubScalesV3 class: NarrativesServiceImpl". Also note the TI narratives cache (`TI_NARRATIVES_CACHE_KEY`) can serve stale narrative data after a DB fix.

## Notes
- The checker sets the session READ ONLY and only allows SELECT/WITH.
- `examples/` SQL is specific to scale 309 / parent 570; reuse the pattern, change the ids.
- Needs `pip install mysql-connector-python`.
