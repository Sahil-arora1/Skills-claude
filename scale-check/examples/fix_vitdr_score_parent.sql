-- VITDR_SCORE parent fix (C07, and C06 optional). Run on report_manager in US, EU and AU, after fix_vitdr_score_orphans.sql.
-- Cause: the 2026-12-17 upload created a duplicate parent (US 10272, EU 10277, AU 10168; code 7410000,
-- label/description 60379/60380, no children) instead of updating parent 570 as it did in UAT.
-- Fix: make 570 match UAT (60379/60380) and drop the duplicate parent.

-- 1. Preview: expect parent 570 (13916/13915) and exactly one duplicate (60379/60380)
SELECT id, code, parent_id, label_statement_id, description_statement_id, scale_id,
       (SELECT COUNT(*) FROM report_scales k WHERE k.parent_id = rs.id) AS children
FROM report_scales rs
WHERE id = 570 OR (code = '7410000' AND label_statement_id = 60379);

-- 2. Backup
CREATE TABLE report_scales_bak_vitdr_parent AS
SELECT * FROM report_scales WHERE id = 570 OR (code = '7410000' AND label_statement_id = 60379);

-- 3. Point 570 at the PA 350004934 en_US narratives (same as UAT)
UPDATE report_scales
SET label_statement_id = 60379, description_statement_id = 60380
WHERE id = 570;

-- 4. Delete the duplicate parent (only if it has no children)
DELETE FROM report_scales
WHERE id <> 570 AND code = '7410000' AND label_statement_id = 60379 AND scale_id IS NULL
  AND id NOT IN (SELECT parent_id FROM report_scales WHERE parent_id IS NOT NULL);

-- 5. Verify: expect 570 (60379/60380) and 571 only
SELECT id, code, parent_id, label_statement_id, description_statement_id FROM report_scales WHERE id IN (570, 571) OR code = '7410000';

-- 6. OPTIONAL, C06 only. UAT works with is_active NULL (~90-105 rows are NULL in every env), so skip unless the report still fails.
-- UPDATE report_scales SET is_active = 1 WHERE id IN (570, 571);

-- Rollback (restores 570 and re-adds the duplicate):
-- UPDATE report_scales r JOIN report_scales_bak_vitdr_parent b ON b.id = r.id
--   SET r.label_statement_id = b.label_statement_id, r.description_statement_id = b.description_statement_id;
-- INSERT INTO report_scales SELECT * FROM report_scales_bak_vitdr_parent b WHERE b.id <> 570;
