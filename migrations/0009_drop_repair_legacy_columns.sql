-- 0009_drop_repair_legacy_columns.sql
-- Phase C of REPAIR_REDESIGN.md: drop the legacy payment/schedule/cal_uid
-- columns from repair_jobs now that admin writes all go through /payments
-- and /events, and the Worker no longer maintains a double-write mirror.
--
-- This migration is IRREVERSIBLE. Backups taken just before:
--   backups/andy-auto-db_20261213_002200_before_3e.sql
--   ~/Downloads/andy-auto-db_20261213_003208_fresh.sql
--
-- SQLite table-swap pattern is used because older SQLite versions don't
-- support ALTER TABLE ... DROP COLUMN. The data we care about has already
-- been backfilled into repair_payments / repair_events by migration 0008,
-- so dropping these columns is safe.
--
-- ⚠️ IMPORTANT (lesson from the first prod run):
--   When run against prod, DROP TABLE repair_jobs fired the
--   ON DELETE CASCADE on repair_payments / repair_events /
--   repair_parts / repair_quote_adjustments and emptied them, because
--   D1 does not support `PRAGMA foreign_keys = OFF` to defer the
--   cascade for a table swap.
--
--   Recovery: the child-table INSERTs from a fresh backup were applied
--   on top to restore the rows (ids and FK values stayed consistent
--   because repair_jobs got the same primary keys in the new table).
--
--   If you re-run this migration against a DB that has child-table
--   data, ALSO extract and re-apply the child-table INSERTs from a
--   backup taken *immediately* before the migration.

CREATE TABLE repair_jobs_new (
  id                 INTEGER PRIMARY KEY AUTOINCREMENT,
  customer_name      TEXT    NOT NULL DEFAULT '',
  customer_phone     TEXT    NOT NULL DEFAULT '',
  vehicle            TEXT    NOT NULL DEFAULT '',
  rego               TEXT    NOT NULL DEFAULT '',
  description        TEXT    NOT NULL DEFAULT '',
  address            TEXT    NOT NULL DEFAULT '',
  quote_cents        INTEGER NOT NULL DEFAULT 0,
  stage              TEXT    NOT NULL DEFAULT 'active',
  no_parts_needed    INTEGER NOT NULL DEFAULT 0,
  origin_booking_uid TEXT    NOT NULL DEFAULT '',
  notes              TEXT    NOT NULL DEFAULT '',
  created_at         INTEGER NOT NULL,
  updated_at         INTEGER NOT NULL
);

INSERT INTO repair_jobs_new (
  id, customer_name, customer_phone, vehicle, rego,
  description, address, quote_cents, stage, no_parts_needed,
  origin_booking_uid, notes, created_at, updated_at
)
SELECT
  id, customer_name, customer_phone, vehicle, rego,
  description, address, quote_cents, stage, no_parts_needed,
  origin_booking_uid, notes, created_at, updated_at
FROM repair_jobs;

DROP TABLE repair_jobs;
ALTER TABLE repair_jobs_new RENAME TO repair_jobs;
