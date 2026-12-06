ALTER TABLE repair_jobs ADD COLUMN dropoff_time      TEXT NOT NULL DEFAULT '09:00';
ALTER TABLE repair_jobs ADD COLUMN dropoff_cal_uid   TEXT NOT NULL DEFAULT '';
ALTER TABLE repair_jobs ADD COLUMN repair_start_time TEXT NOT NULL DEFAULT '07:00';
ALTER TABLE repair_jobs ADD COLUMN repair_end_time   TEXT NOT NULL DEFAULT '18:00';
ALTER TABLE repair_jobs ADD COLUMN repair_cal_uid    TEXT NOT NULL DEFAULT '';
ALTER TABLE repair_jobs ADD COLUMN pickup_time       TEXT NOT NULL DEFAULT '18:00';
ALTER TABLE repair_jobs ADD COLUMN pickup_cal_uid    TEXT NOT NULL DEFAULT '';
