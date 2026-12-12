-- 0008_repair_redesign.sql
-- Phase A + B of REPAIR_REDESIGN.md.
--
-- Phase A: create new tables + add new columns (append-only, non-destructive).
-- Phase B: backfill existing repair_jobs rows into repair_payments / repair_events.
--
-- This migration is idempotent: re-running against an already-migrated DB is a no-op.
-- Old columns on repair_jobs (deposit_*, final_payment_*, dropoff_*, repair_*, pickup_*)
-- are intentionally kept during Phase A/B so the current Worker code keeps working.
-- Phase C (dropping old columns) lives in a separate migration (0009), run only after
-- the new Worker code is deployed and verified.
--
-- Timezone note: D1's 'localtime' resolves to the Worker's local time, which is UTC.
-- Brisbane is UTC+10 year-round (no DST), so we use '+10 hours' explicitly everywhere
-- a date is derived from a unix timestamp.

-- =================================================================
-- Phase A — new tables + new columns
-- =================================================================

CREATE TABLE IF NOT EXISTS repair_payments (
  id               INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id           INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  kind             TEXT    NOT NULL,                -- deposit / final / partial / refund / transfer
  cents            INTEGER NOT NULL,                -- positive = money in, negative = refund
  method           TEXT    NOT NULL DEFAULT '',     -- cash / payid / transfer_from_booking
  received_at_date TEXT    NOT NULL,                -- YYYY-MM-DD Brisbane
  note             TEXT    NOT NULL DEFAULT '',
  created_at       INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_repair_payments_job  ON repair_payments(job_id);
CREATE INDEX IF NOT EXISTS idx_repair_payments_date ON repair_payments(received_at_date);

CREATE TABLE IF NOT EXISTS repair_events (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id       INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  kind         TEXT    NOT NULL,                   -- dropoff / repair / pickup / part_pickup / custom
  date         TEXT    NOT NULL,                   -- YYYY-MM-DD Brisbane
  start_time   TEXT    NOT NULL DEFAULT '',        -- HH:MM
  end_time     TEXT    NOT NULL DEFAULT '',        -- HH:MM (repair/custom only)
  location     TEXT    NOT NULL DEFAULT '',        -- empty = at the shop (Eagleby)
  status       TEXT    NOT NULL DEFAULT 'tentative', -- tentative / confirmed
  note         TEXT    NOT NULL DEFAULT '',
  on_calendar  INTEGER NOT NULL DEFAULT 0,
  cal_uid      TEXT    NOT NULL DEFAULT '',
  created_at   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_repair_events_job  ON repair_events(job_id);
CREATE INDEX IF NOT EXISTS idx_repair_events_date ON repair_events(date);

CREATE TABLE IF NOT EXISTS repair_quote_adjustments (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id          INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  cents           INTEGER NOT NULL,                -- signed
  reason          TEXT    NOT NULL DEFAULT '',
  applied_at_date TEXT    NOT NULL,                -- YYYY-MM-DD Brisbane
  created_at      INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_repair_quote_adjustments_job ON repair_quote_adjustments(job_id);

-- New columns on existing tables.
-- SQLite doesn't support IF NOT EXISTS on ADD COLUMN, so re-running this
-- migration against an already-migrated DB will fail these statements.
-- That's acceptable: D1 CLI stops on the first error, and any reruns should
-- target a fresh DB (or use Phase B's idempotency guards).
--
-- To make the whole file re-runnable as a no-op you could comment these out
-- after the first apply. For a controlled first run, leave as-is.
ALTER TABLE repair_jobs  ADD COLUMN address          TEXT    NOT NULL DEFAULT '';
ALTER TABLE repair_jobs  ADD COLUMN no_parts_needed  INTEGER NOT NULL DEFAULT 0;
ALTER TABLE repair_parts ADD COLUMN cost_cents       INTEGER NOT NULL DEFAULT 0;
ALTER TABLE repair_parts ADD COLUMN disposition      TEXT    NOT NULL DEFAULT '';

-- =================================================================
-- Phase B — backfill (idempotent via COUNT(*) guards)
-- =================================================================

-- Deposits
INSERT INTO repair_payments (job_id, kind, cents, method, received_at_date, note, created_at)
SELECT
  id,
  'deposit',
  deposit_cents,
  COALESCE(deposit_method, ''),
  COALESCE(NULLIF(deposit_at_date, ''),
           date(deposit_at,  'unixepoch', '+10 hours'),
           date(created_at,  'unixepoch', '+10 hours')),
  '',
  COALESCE(NULLIF(deposit_at, 0), created_at)
FROM repair_jobs
WHERE deposit_cents > 0
  AND (SELECT COUNT(*) FROM repair_payments WHERE kind = 'deposit') = 0;

-- Final payments
INSERT INTO repair_payments (job_id, kind, cents, method, received_at_date, note, created_at)
SELECT
  id,
  'final',
  final_payment_cents,
  COALESCE(final_payment_method, ''),
  COALESCE(NULLIF(final_paid_at_date, ''),
           date(final_paid_at, 'unixepoch', '+10 hours'),
           date(updated_at,    'unixepoch', '+10 hours')),
  '',
  COALESCE(NULLIF(final_paid_at, 0), updated_at)
FROM repair_jobs
WHERE final_payment_cents > 0
  AND (SELECT COUNT(*) FROM repair_payments WHERE kind = 'final') = 0;

-- Dropoff events
INSERT INTO repair_events (job_id, kind, date, start_time, end_time, location, status, note, on_calendar, cal_uid, created_at, updated_at)
SELECT
  id, 'dropoff', dropoff_date, dropoff_time, '', '',
  CASE WHEN deposit_cents > 0 THEN 'confirmed' ELSE 'tentative' END,
  dropoff_note,
  CASE WHEN dropoff_cal_uid != '' THEN 1 ELSE 0 END,
  dropoff_cal_uid, created_at, updated_at
FROM repair_jobs
WHERE dropoff_date != ''
  AND (SELECT COUNT(*) FROM repair_events WHERE kind = 'dropoff') = 0;

-- Repair events (the "actual work" day)
INSERT INTO repair_events (job_id, kind, date, start_time, end_time, location, status, note, on_calendar, cal_uid, created_at, updated_at)
SELECT
  id, 'repair', repair_date, repair_start_time, repair_end_time, '',
  CASE WHEN deposit_cents > 0 THEN 'confirmed' ELSE 'tentative' END,
  repair_note,
  CASE WHEN repair_cal_uid != '' THEN 1 ELSE 0 END,
  repair_cal_uid, created_at, updated_at
FROM repair_jobs
WHERE repair_date != ''
  AND (SELECT COUNT(*) FROM repair_events WHERE kind = 'repair') = 0;

-- Pickup events
INSERT INTO repair_events (job_id, kind, date, start_time, end_time, location, status, note, on_calendar, cal_uid, created_at, updated_at)
SELECT
  id, 'pickup', pickup_date, pickup_time, '', '',
  CASE WHEN deposit_cents > 0 THEN 'confirmed' ELSE 'tentative' END,
  pickup_note,
  CASE WHEN pickup_cal_uid != '' THEN 1 ELSE 0 END,
  pickup_cal_uid, created_at, updated_at
FROM repair_jobs
WHERE pickup_date != ''
  AND (SELECT COUNT(*) FROM repair_events WHERE kind = 'pickup') = 0;

-- Collapse stage values: anything that isn't a terminal state becomes 'active'.
-- Guard so we don't collapse a rerun (unlikely but safe).
UPDATE repair_jobs
SET stage = 'active'
WHERE stage NOT IN ('active', 'done', 'declined', 'cancelled');
