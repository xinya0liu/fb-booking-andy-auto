ALTER TABLE repair_jobs ADD COLUMN final_payment_cents  INTEGER NOT NULL DEFAULT 0;
ALTER TABLE repair_jobs ADD COLUMN final_payment_method TEXT;
ALTER TABLE repair_jobs ADD COLUMN final_paid_at        INTEGER;   -- unix seconds
ALTER TABLE repair_jobs ADD COLUMN final_paid_at_date   TEXT;      -- YYYY-MM-DD Brisbane
