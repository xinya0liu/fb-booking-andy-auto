CREATE TABLE IF NOT EXISTS repair_jobs (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  customer_name TEXT NOT NULL DEFAULT '',
  customer_phone TEXT NOT NULL DEFAULT '',
  vehicle TEXT NOT NULL DEFAULT '',
  rego TEXT NOT NULL DEFAULT '',
  description TEXT NOT NULL DEFAULT '',
  quote_cents INTEGER NOT NULL DEFAULT 0,
  stage TEXT NOT NULL DEFAULT 'quoted',
  deposit_cents INTEGER NOT NULL DEFAULT 0,
  deposit_method TEXT NOT NULL DEFAULT '',
  deposit_at INTEGER NOT NULL DEFAULT 0,
  origin_booking_uid TEXT NOT NULL DEFAULT '',
  repair_booking_uid TEXT NOT NULL DEFAULT '',
  notes TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS repair_parts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  repair_job_id INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  description TEXT NOT NULL DEFAULT '',
  part_number TEXT NOT NULL DEFAULT '',
  supplier TEXT NOT NULL DEFAULT '',
  delivery_method TEXT NOT NULL DEFAULT 'delivery',
  eta TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'need_to_order',
  action_type TEXT NOT NULL DEFAULT '',
  action_date TEXT NOT NULL DEFAULT '',
  action_note TEXT NOT NULL DEFAULT '',
  ordered_at INTEGER NOT NULL DEFAULT 0,
  received_at INTEGER NOT NULL DEFAULT 0,
  notes TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL
);
