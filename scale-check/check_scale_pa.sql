-- ============================================================================
-- Scale + product_association_id health check  (Report Manager DB, MySQL 8)
--
-- Har check sirf GALAT rows return karta hai. Khaali result = check PASS.
-- Sab queries read-only (SELECT) hain.
--
-- DBeaver mein chalane ke liye: neeche 3 SET lines edit karo, phir har check
-- ko alag se (ctrl+enter) chalao. Ya python runner use karo (check_scale_pa.py),
-- jo ye file khud padhkar sab checks chala deta hai.
--
-- Scope: sirf us PA (aur company) ki cutoff rows jo @pa se match karti hain.
-- Agar @pa > 0 par kuch nahi mila to RM default (PA = 0) rows use karta hai.
-- ============================================================================
SET @scale_tag = 'S_Willingnesstolearn_Score';
SET @pa        = 0;        -- product_association_id (0 = default/standard)
SET @company   = NULL;     -- company_code, NULL = koi company nahi
SET @locale    = 2;        -- language.id (2 = en_US)

-- @check C01 | ERROR | scale_tag scales table mein nahi mila | scales | Spelling check karo. Agar spelling sahi hai to scale kabhi create hi nahi hui (RB upload se banegi).
SELECT 'scale_tag not found in scales' AS problem, @scale_tag AS scale_tag
FROM DUAL
WHERE NOT EXISTS (SELECT 1 FROM scales WHERE scale_tag = @scale_tag);

-- @check C02 | ERROR | scales mein same scale_tag ki ek se zyada rows | scales | scale_ids = scales.id. Ek hi rakhni hai; report_scales ka scale_id kis par point karta hai dekh kar extra hatao.
SELECT scale_tag, COUNT(*) AS n, GROUP_CONCAT(id ORDER BY id) AS scale_ids
FROM scales
WHERE scale_tag = @scale_tag
GROUP BY scale_tag
HAVING COUNT(*) > 1;

-- @check C03 | ERROR | scale ka report_scales mein koi child row nahi | report_scales | Scale scales mein hai par report_scales mein judi nahi. Parent + child report_scales rows banani hongi (RB upload).
SELECT 'no report_scales child row for this scale' AS problem
FROM DUAL
WHERE EXISTS (SELECT 1 FROM scales WHERE scale_tag = @scale_tag)
  AND NOT EXISTS (SELECT 1 FROM report_scales rs JOIN scales s ON s.id = rs.scale_id
                  WHERE s.scale_tag = @scale_tag);

-- @check C04 | ERROR | DUPLICATE child: ek parent ke neeche same scale ke 2+ child rows | report_scales | child_ids = report_scales.id. 'cutoffs_per_child' dekho: jis child ke 0 cutoffs hain wo faltu hai (delete candidate), cutoffs wali row rakho. Isse Interview/Development 'not available' aata hai.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
)
SELECT ch.parent_id,
       COUNT(*) AS n_children,
       GROUP_CONCAT(ch.id ORDER BY ch.id) AS child_ids,
       GROUP_CONCAT(CONCAT(ch.id, ' => ', (SELECT COUNT(*) FROM report_scales_cutoff c WHERE c.report_scale_id = ch.id), ' cutoffs')
                    ORDER BY ch.id SEPARATOR ' | ') AS cutoffs_per_child
FROM ch
GROUP BY ch.parent_id
HAVING COUNT(*) > 1;

-- @check C05 | WARN | scale 2+ alag parents ke neeche aa rahi hai | report_scales | parent_ids / child_ids = report_scales.id. Ek stray parent+child ban gaya ho sakta hai. Jiske cutoffs nahi hain wo extra hai.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
)
SELECT COUNT(DISTINCT parent_id) AS n_parents,
       GROUP_CONCAT(DISTINCT parent_id ORDER BY parent_id) AS parent_ids,
       GROUP_CONCAT(id ORDER BY id) AS child_ids
FROM ch
HAVING COUNT(DISTINCT parent_id) > 1;

-- @check C06 | ERROR | parent group mein dikkat (parent missing / label-description NULL / inactive) | report_scales | child_id = report_scales.id. 'problem' column dekho. parent_id, label_statement_id, description_statement_id ya is_active theek karo.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
)
SELECT * FROM (
  SELECT ch.id AS child_id, ch.parent_id,
         CASE
           WHEN ch.parent_id IS NULL THEN 'child has no parent_id'
           WHEN p.id IS NULL THEN 'parent row missing'
           WHEN p.label_statement_id IS NULL THEN 'parent has no label_statement_id'
           WHEN p.description_statement_id IS NULL THEN 'parent has no description_statement_id'
           WHEN p.is_active = 0 OR p.is_active IS NULL THEN 'parent is not active'
           WHEN ch.is_active = 0 OR ch.is_active IS NULL THEN 'child is not active'
         END AS problem
  FROM ch LEFT JOIN report_scales p ON p.id = ch.parent_id
) x
WHERE problem IS NOT NULL;

-- @check C07 | ERROR | parent ke label/description statement ka narrative nahi | narratives (statement: report_scales.label/description_statement_id) | statement_id = report_statement.id. narratives mein is statement ke liye locale/PA ki row add karo ya statement id sahi karo.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
st AS (
  SELECT DISTINCT p.id AS parent_id, 'label' AS kind, p.label_statement_id AS stmt
  FROM ch JOIN report_scales p ON p.id = ch.parent_id WHERE p.label_statement_id IS NOT NULL
  UNION
  SELECT DISTINCT p.id, 'description', p.description_statement_id
  FROM ch JOIN report_scales p ON p.id = ch.parent_id WHERE p.description_statement_id IS NOT NULL
)
SELECT st.parent_id, st.kind, st.stmt AS statement_id, 'no narrative for locale (PA or default)' AS problem
FROM st
WHERE NOT EXISTS (
  SELECT 1 FROM narratives n
  WHERE n.statement_id = st.stmt AND n.locale_id = @locale
    AND n.product_association_id IN (@pa, 0)
    AND JSON_UNQUOTE(JSON_EXTRACT(n.neutral, '$.text')) NOT IN ('', 'null')
);

-- @check C08 | WARN | is PA/company ke liye scale ke koi cutoffs nahi | report_scales_cutoff | PA>0 par ye normal ho sakta hai (RM PA 0 defaults use karta hai). Agar custom cutoffs chahiye the to upload nahi hue. PA 0 par aaye to defaults hi missing hain (ERROR jaisa).
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
)
SELECT CASE WHEN @pa = 0 THEN 'no default (PA 0) cutoffs at all'
            ELSE 'no cutoffs for this PA; RM will use PA 0 defaults' END AS problem,
       @pa AS pa, @company AS company
FROM DUAL
WHERE EXISTS (SELECT 1 FROM ch)
  AND NOT EXISTS (SELECT 1 FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
                  WHERE c.product_association_id = @pa AND c.company_code <=> @company);

-- @check C09 | ERROR | cutoff jo RM ke inner join mein gir jayegi (linked row missing) | report_scales_cutoff (+ report_statement / statement_type / score_type / narrative_level / narrative_type) | cutoff_id = report_scales_cutoff.id. 'problem' batata hai kaunsi linked row missing/NULL hai. Wo row banao ya cutoff ka FK sahi karo.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
cut AS (
  SELECT c.* FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company
)
SELECT * FROM (
  SELECT c.id AS cutoff_id, c.report_scale_id, c.from_range, c.to_range, c.narrative_statement_id,
         CASE
           WHEN c.score_type_id IS NULL OR st.id IS NULL THEN 'score_type missing'
           WHEN c.narrative_statement_id IS NULL THEN 'narrative_statement_id is NULL'
           WHEN r.id IS NULL THEN 'report_statement not found'
           WHEN r.statement_type_id IS NULL OR t.id IS NULL THEN 'statement has no valid statement_type'
           WHEN nl.id IS NULL THEN 'narrative_level id not in narrative_level'
           WHEN nt.id IS NULL THEN 'narrative_type id not in narrative_type'
         END AS problem
  FROM cut c
  LEFT JOIN score_type st ON st.id = c.score_type_id
  LEFT JOIN report_statement r ON r.id = c.narrative_statement_id
  LEFT JOIN statement_type t ON t.id = r.statement_type_id
  LEFT JOIN narrative_level nl ON nl.id = c.narrative_level_id
  LEFT JOIN narrative_type nt ON nt.id = c.narrative_type_id
  WHERE c.is_active = 1
) x
WHERE problem IS NOT NULL;

-- @check C10 | WARN | inactive ya is_active NULL cutoffs (RM ignore karta hai) | report_scales_cutoff | cutoff_id = report_scales_cutoff.id. Jaan boojh kar band hain to theek, warna is_active = 1 karo.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
)
SELECT c.id AS cutoff_id, c.report_scale_id, c.from_range, c.to_range, c.is_active
FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
WHERE c.product_association_id = @pa AND c.company_code <=> @company
  AND (c.is_active = 0 OR c.is_active IS NULL);

-- @check C11 | ERROR | from_range > to_range | report_scales_cutoff | cutoff_id = report_scales_cutoff.id. from_range/to_range ulta hai, theek karo.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
)
SELECT c.id AS cutoff_id, c.report_scale_id, c.from_range, c.to_range
FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
WHERE c.product_association_id = @pa AND c.company_code <=> @company
  AND c.is_active = 1 AND c.from_range > c.to_range;

-- @check C12 | ERROR | cutoff ranges overlap karti hain | report_scales_cutoff | cutoff_a / cutoff_b = report_scales_cutoff.id. Ek hi score do bands mein aata hai. Range theek karo ya ek band hatao.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
g AS (
  SELECT c.*, r.statement_type_id FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  LEFT JOIN report_statement r ON r.id = c.narrative_statement_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
)
SELECT a.report_scale_id, t.code AS statement_type, a.id AS cutoff_a, b.id AS cutoff_b,
       CONCAT(a.from_range, '-', a.to_range) AS range_a, CONCAT(b.from_range, '-', b.to_range) AS range_b
FROM g a
JOIN g b ON a.id < b.id AND a.report_scale_id = b.report_scale_id
        AND a.statement_type_id <=> b.statement_type_id
        AND a.narrative_level_id = b.narrative_level_id AND a.narrative_type_id = b.narrative_type_id
        AND a.from_range <= b.to_range AND b.from_range <= a.to_range
LEFT JOIN statement_type t ON t.id = a.statement_type_id;

-- @check C13 | WARN | cutoff ranges ke beech gap (> 1) | report_scales_cutoff | cutoff_id = report_scales_cutoff.id. prev_to aur from_range ke beech koi band nahi, kuch scores ko narrative nahi milega.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
g AS (
  SELECT c.*, r.statement_type_id FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  LEFT JOIN report_statement r ON r.id = c.narrative_statement_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
)
SELECT x.id AS cutoff_id, x.report_scale_id, t.code AS statement_type, x.prev_to, x.from_range
FROM (
  SELECT g.*, LAG(g.to_range) OVER (PARTITION BY g.report_scale_id, g.statement_type_id,
                                    g.narrative_level_id, g.narrative_type_id
                                    ORDER BY g.from_range, g.to_range) AS prev_to
  FROM g
) x
LEFT JOIN statement_type t ON t.id = x.statement_type_id
WHERE x.prev_to IS NOT NULL AND x.from_range - x.prev_to > 1;

-- @check C14 | ERROR | permutation_id / max_permutation galat | report_scales_cutoff | report_scale_id + statement_type group. permutations 1..n hone chahiye aur max_permutation = n (bands ki ginti). Kam bands ya galat numbering.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
g AS (
  SELECT c.*, r.statement_type_id FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  LEFT JOIN report_statement r ON r.id = c.narrative_statement_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
)
SELECT g.report_scale_id, t.code AS statement_type, g.narrative_level_id AS nl, g.narrative_type_id AS nt,
       COUNT(*) AS n_cutoffs, GROUP_CONCAT(g.permutation_id ORDER BY g.from_range) AS permutations,
       MIN(g.max_permutation) AS min_max_perm, MAX(g.max_permutation) AS max_max_perm
FROM g LEFT JOIN statement_type t ON t.id = g.statement_type_id
GROUP BY g.report_scale_id, g.statement_type_id, t.code, g.narrative_level_id, g.narrative_type_id
HAVING MIN(g.permutation_id) IS NULL
    OR MIN(g.permutation_id) <> 1
    OR MAX(g.permutation_id) <> COUNT(*)
    OR COUNT(DISTINCT g.permutation_id) <> COUNT(*)
    OR MIN(g.max_permutation) <> MAX(g.max_permutation)
    OR MAX(g.max_permutation) <> COUNT(*);

-- @check C15 | ERROR | duplicate cutoffs (same range, same statement type) | report_scales_cutoff | cutoff_ids = report_scales_cutoff.id. Ek rakho, baaki hatao.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
g AS (
  SELECT c.*, r.statement_type_id FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  LEFT JOIN report_statement r ON r.id = c.narrative_statement_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
)
SELECT g.report_scale_id, t.code AS statement_type, g.from_range, g.to_range,
       COUNT(*) AS n, GROUP_CONCAT(g.id ORDER BY g.id) AS cutoff_ids
FROM g LEFT JOIN statement_type t ON t.id = g.statement_type_id
GROUP BY g.report_scale_id, g.statement_type_id, t.code, g.narrative_level_id, g.narrative_type_id,
         g.from_range, g.to_range
HAVING COUNT(*) > 1;

-- @check C16 | ERROR | cutoff ke statement ka narrative locale mein nahi (PA/default dono mein) | narratives (statement: report_scales_cutoff.narrative_statement_id) | statement_id = report_statement.id. Is statement ke liye narratives mein locale ki row add karo.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
cut AS (
  SELECT c.* FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
        AND c.narrative_statement_id IS NOT NULL
)
SELECT c.id AS cutoff_id, c.narrative_statement_id AS statement_id, t.code AS statement_type,
       CONCAT(c.from_range, '-', c.to_range) AS cutoff_range, 'no narrative for locale (PA or default)' AS problem
FROM cut c
LEFT JOIN report_statement r ON r.id = c.narrative_statement_id
LEFT JOIN statement_type t ON t.id = r.statement_type_id
WHERE NOT EXISTS (
  SELECT 1 FROM narratives n
  WHERE n.statement_id = c.narrative_statement_id AND n.locale_id = @locale
    AND n.product_association_id IN (c.product_association_id, 0)
);

-- @check C17 | WARN | sirf default narrative mila, exact PA wala nahi | narratives | statement_id = report_statement.id. PA-specific narrative upload nahi hua; PA 0 wala hi dikhega (theek ho sakta hai).
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
cut AS (
  SELECT c.* FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
        AND c.narrative_statement_id IS NOT NULL
)
SELECT c.id AS cutoff_id, c.narrative_statement_id AS statement_id, t.code AS statement_type,
       CONCAT(c.from_range, '-', c.to_range) AS cutoff_range, 'no exact-PA narrative for locale' AS problem
FROM cut c
LEFT JOIN report_statement r ON r.id = c.narrative_statement_id
LEFT JOIN statement_type t ON t.id = r.statement_type_id
WHERE @pa > 0
  AND NOT EXISTS (
    SELECT 1 FROM narratives n
    WHERE n.statement_id = c.narrative_statement_id AND n.locale_id = @locale
      AND n.product_association_id = c.product_association_id
      AND n.narrative_level_id = c.narrative_level_id AND n.narrative_type_id = c.narrative_type_id
      AND n.company_code <=> c.company_code
  )
  AND EXISTS (
    SELECT 1 FROM narratives n
    WHERE n.statement_id = c.narrative_statement_id AND n.locale_id = @locale
  );

-- @check C18 | ERROR | narrative ka neutral text khaali/NULL | narratives | narrative_id = narratives.id. neutral JSON mein text bharo.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
cut AS (
  SELECT c.* FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
        AND c.narrative_statement_id IS NOT NULL
)
SELECT n.id AS narrative_id, n.statement_id, n.locale_id, n.product_association_id AS pa
FROM narratives n
WHERE n.statement_id IN (SELECT narrative_statement_id FROM cut)
  AND n.locale_id = @locale AND n.product_association_id IN (@pa, 0)
  AND (n.neutral IS NULL
       OR JSON_UNQUOTE(JSON_EXTRACT(n.neutral, '$.text')) IS NULL
       OR TRIM(JSON_UNQUOTE(JSON_EXTRACT(n.neutral, '$.text'))) IN ('', 'null'));

-- @check C19 | ERROR | same key par narratives ke text alag-alag (ambiguous) | narratives | narrative_ids = narratives.id. 'distinct_texts' > 1: RM jo bhi last row uthaye wahi dikhega. Sahi wali rakho, baaki hatao.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
cut AS (
  SELECT c.* FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
        AND c.narrative_statement_id IS NOT NULL
)
SELECT n.statement_id, n.locale_id, n.product_association_id AS pa, n.narrative_level_id AS nl,
       n.narrative_type_id AS nt, n.company_code, COUNT(*) AS n,
       COUNT(DISTINCT CAST(n.neutral AS CHAR)) AS distinct_texts, GROUP_CONCAT(n.id ORDER BY n.id) AS narrative_ids
FROM narratives n
WHERE n.statement_id IN (SELECT narrative_statement_id FROM cut)
  AND n.product_association_id IN (@pa, 0)
GROUP BY n.statement_id, n.locale_id, n.product_association_id, n.narrative_level_id, n.narrative_type_id, n.company_code
HAVING COUNT(*) > 1 AND COUNT(DISTINCT CAST(n.neutral AS CHAR)) > 1;

-- @check C20 | WARN | PA 0 ke statement types mein se kuch is PA mein missing | report_scales_cutoff (statement types) | missing_statement_type: PA 0 mein hai par is PA mein nahi. Us type ke cutoffs/narratives upload karo ya jaan boojh kar nahi to ignore.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
base AS (
  SELECT DISTINCT r.statement_type_id
  FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  JOIN report_statement r ON r.id = c.narrative_statement_id
  WHERE c.product_association_id = 0 AND c.company_code IS NULL AND c.is_active = 1
),
have AS (
  SELECT DISTINCT r.statement_type_id
  FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  JOIN report_statement r ON r.id = c.narrative_statement_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
)
SELECT t.code AS missing_statement_type, 'present at PA 0, missing for this PA' AS problem
FROM base JOIN statement_type t ON t.id = base.statement_type_id
WHERE @pa > 0
  AND EXISTS (SELECT 1 FROM have)
  AND base.statement_type_id NOT IN (SELECT statement_type_id FROM have WHERE statement_type_id IS NOT NULL);

-- @check C21 | WARN | PA>0 par narrative level/type custom (1/1) nahi | report_scales_cutoff | cutoff_id = report_scales_cutoff.id. PA-specific rows aam taur par level=1,type=1 hoti hain.
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
)
SELECT c.id AS cutoff_id, c.report_scale_id, c.narrative_level_id AS nl, c.narrative_type_id AS nt
FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
WHERE @pa > 0 AND c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
  AND (c.narrative_level_id <> 1 OR c.narrative_type_id <> 1);

-- @check C22 | WARN | identical duplicate narratives (extra copies) | narratives | narrative_ids = narratives.id. Text same hai to RM ke liye harmless, bas extra copies hain (safai ke liye).
WITH ch AS (
  SELECT rs.* FROM report_scales rs JOIN scales s ON s.id = rs.scale_id WHERE s.scale_tag = @scale_tag
),
cut AS (
  SELECT c.* FROM report_scales_cutoff c JOIN ch ON ch.id = c.report_scale_id
  WHERE c.product_association_id = @pa AND c.company_code <=> @company AND c.is_active = 1
        AND c.narrative_statement_id IS NOT NULL
)
SELECT n.statement_id, n.locale_id, n.product_association_id AS pa, n.narrative_level_id AS nl,
       n.narrative_type_id AS nt, n.company_code, COUNT(*) AS n, GROUP_CONCAT(n.id ORDER BY n.id) AS narrative_ids
FROM narratives n
WHERE n.statement_id IN (SELECT narrative_statement_id FROM cut)
  AND n.product_association_id IN (@pa, 0)
GROUP BY n.statement_id, n.locale_id, n.product_association_id, n.narrative_level_id, n.narrative_type_id, n.company_code
HAVING COUNT(*) > 1 AND COUNT(DISTINCT CAST(n.neutral AS CHAR)) = 1;
