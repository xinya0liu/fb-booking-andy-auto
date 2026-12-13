-- 0010_repair_parts_quantity.sql
-- Adds quantity and customer_supplied to repair_parts.
-- Migrates bracketed costs embedded in part descriptions into cost_cents.

ALTER TABLE repair_parts ADD COLUMN quantity          INTEGER NOT NULL DEFAULT 1;
ALTER TABLE repair_parts ADD COLUMN customer_supplied INTEGER NOT NULL DEFAULT 0;

-- Migrate existing bracketed costs: "Part Name ($123.45)" → cost_cents=12345,
-- description="Part Name". Only runs where cost_cents is still 0 (un-entered).
UPDATE repair_parts
SET
  cost_cents = CAST(ROUND(CAST(
    SUBSTR(
      description,
      INSTR(description, ' ($') + 3,
      LENGTH(description) - INSTR(description, ' ($') - 3
    ) AS REAL) * 100) AS INTEGER),
  description = TRIM(SUBSTR(description, 1, INSTR(description, ' ($') - 1))
WHERE description LIKE '% ($%)'
  AND cost_cents = 0;
