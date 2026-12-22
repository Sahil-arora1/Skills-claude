-- VITDR_SCORE (scales.id 309): remove orphan report_scales rows (parent_id NULL, no cutoffs).
-- Run separately on report_manager in US, EU and AU. Do NOT run on UAT/QA (no orphans there).
-- Expected orphan count: US 10, EU 10, AU 9. Keep id 571 (parent 570, holds all 19 cutoffs).

-- 1. Preview (check the count above, and cutoffs = 0 for every row)
SELECT rs.id, rs.parent_id, rs.code,
       (SELECT COUNT(*) FROM report_scales_cutoff c WHERE c.report_scale_id = rs.id) AS cutoffs
FROM report_scales rs
WHERE rs.scale_id = 309 AND rs.parent_id IS NULL;

-- 2. Backup
CREATE TABLE report_scales_bak_vitdr_orphans AS
SELECT * FROM report_scales WHERE scale_id = 309 AND parent_id IS NULL;

-- 3. Delete (only rows with no cutoffs)
DELETE FROM report_scales
WHERE scale_id = 309
  AND parent_id IS NULL
  AND id <> 571
  AND id NOT IN (SELECT DISTINCT report_scale_id FROM report_scales_cutoff WHERE report_scale_id IS NOT NULL);

-- 4. Verify: expect only id 571 (parent 570)
SELECT id, parent_id, code FROM report_scales WHERE scale_id = 309;

-- Rollback (if needed):
-- INSERT INTO report_scales SELECT * FROM report_scales_bak_vitdr_orphans;
