ALTER TABLE repair_jobs ADD COLUMN dropoff_date TEXT NOT NULL DEFAULT '';
ALTER TABLE repair_jobs ADD COLUMN dropoff_note TEXT NOT NULL DEFAULT '';
ALTER TABLE repair_jobs ADD COLUMN pickup_date  TEXT NOT NULL DEFAULT '';
ALTER TABLE repair_jobs ADD COLUMN pickup_note  TEXT NOT NULL DEFAULT '';
