# Repair System Redesign

> **Status**: Design proposal, pre-implementation. Review before coding starts.
> **Author**: Claude Code session, 2026-12-12
> **Revisions**:
> - 2026-12-12 rev1 — amendments applied (location/address, no-parts jobs, timezone fix, stuck-list fixes, cancelled-parts disposition, part cost).
> - 2026-12-12 rev2 — workflow clarified (tentative dates discussed before deposit); added tentative/confirmed event status; inverted §7 warnings; new "repair date approaching, parts not in" bucket; Bark push retargeted; new `repair_quote_adjustments` table; §5/§6 consistency fixes.
> **Scope**: D1 schema + Worker API + Admin UI. iCloud Calendar sync behavior.
> **Non-goals**: Does not touch regas booking flow (iCal source of truth). Does not merge regas + repair into a single "Job" type.

## The real workflow

```
Diagnosis + quote
  → Tentative repair date discussed with customer BEFORE any deposit
     ("around this day we can do it — think it over and let me know about the deposit")
  → Customer pays deposit on the spot or days later
  → Parts ordered ONLY after deposit received
  → If deposit arrives late → tentative date may move
  → If parts late → repair date postponed, customer notified
```

Core principle (unchanged): **a Job owns money and parts; the calendar only owns "where Andy physically needs to be".** Tentative dates go on the calendar too (to hold the slot), prefixed with `?` until confirmed.

---

## 1. Why the current system is messy

The root cause is that **money, parts, and time are three independent concerns that got conflated into one `stage` field + three fixed date columns**.

| Current anti-pattern | Why it hurts |
|---|---|
| 9-value `stage` field (`quoted` / `deposit_taken` / `parts_pending` / `parts_in_progress` / `parts_received` / `repair_scheduled` / `done` / `declined` / `cancelled`) | 5 of the 9 states (`deposit_taken`, `parts_pending`, `parts_in_progress`, `parts_received`, `repair_scheduled`) are **redundant projections** of data already stored in other columns. Andy has to manually keep two sources in sync. |
| `deposit_cents` + `final_payment_cents` as single columns | Can't model a deposit paid 3 days late, two partial payments, or a refund. Overwriting a field destroys history. |
| `dropoff_date` / `repair_date` / `pickup_date` as 3 fixed columns | Caps a Job at 3 time points. Can't model "Andy drives to supplier to pick up part". Can't model a 2-day repair. |
| Every repair touchpoint pushes a separate iCal event (3 appt + N parts) | Mobile calendar gets spammed by "Arriving: TX valve oring" reminders. Calendar is being used as a to-do database. |

**Core principle for the redesign**:

> **A Job owns money and parts. The calendar only owns "where Andy physically needs to be".**

---

## 2. New data model

Four tables. `repair_jobs` is **trimmed** (not replaced). `repair_payments` and `repair_events` are **new**. `repair_parts` keeps its schema with one field renamed for clarity.

### 2.1 `repair_jobs` (trimmed)

Fields that stay:

| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | — |
| `customer_name` | TEXT | — |
| `customer_phone` | TEXT | — |
| `vehicle` | TEXT | — |
| `rego` | TEXT | — |
| `description` | TEXT | Free-form job description |
| `address` | TEXT | Customer address. Default location for on-site events. Empty if work always happens at the shop. **New in this redesign.** |
| `quote_cents` | INTEGER | **Only** the agreed total price. Payments and balance derived from `repair_payments`. |
| `stage` | TEXT | **New enum**: `active` / `done` / `declined` / `cancelled`. Only 4 values. |
| `no_parts_needed` | INTEGER | Boolean 0/1. Set when a job is labour-only or uses stock parts. Changes stuck-list behavior (see §6). **New in this redesign.** |
| `origin_booking_uid` | TEXT | iCal UID of the regas booking that spawned this repair, if any. |
| `notes` | TEXT | Free-form internal notes |
| `created_at` | INTEGER | unix seconds |
| `updated_at` | INTEGER | unix seconds |

**Fields removed** (migrated into `repair_payments` / `repair_events`):

- `deposit_cents`, `deposit_method`, `deposit_at`, `deposit_at_date` → `repair_payments`
- `final_payment_cents`, `final_payment_method`, `final_paid_at`, `final_paid_at_date` → `repair_payments`
- `dropoff_date`, `dropoff_time`, `dropoff_note`, `dropoff_cal_uid` → `repair_events`
- `repair_date`, `repair_start_time`, `repair_end_time`, `repair_note`, `repair_cal_uid` → `repair_events`
- `pickup_date`, `pickup_time`, `pickup_note`, `pickup_cal_uid` → `repair_events`
- `repair_booking_uid` → unused, drop

### 2.2 `repair_payments` (new)

One row per money event. Append-only; corrections are new rows, not updates.

| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | — |
| `job_id` | INTEGER FK → `repair_jobs(id)` ON DELETE CASCADE | — |
| `kind` | TEXT | `deposit` / `final` / `partial` / `refund` / `transfer`. See §2.2.1 below. |
| `cents` | INTEGER | Positive for money in, negative for refund. |
| `method` | TEXT | `cash` / `payid` / `transfer_from_booking` |
| `received_at_date` | TEXT | `YYYY-MM-DD` Brisbane. When the money actually moved, not when Andy logged it. |
| `note` | TEXT | Free-form. E.g. `"from regas booking abc123"` for transfer. |
| `created_at` | INTEGER | unix seconds |

**Derived quantities** (no column; always compute):

- `balance = quote_cents - SUM(cents)`
- `deposit_total = SUM(cents) WHERE kind IN ('deposit', 'transfer')`
- `final_total = SUM(cents) WHERE kind = 'final'`

#### 2.2.1 Payment kinds

| `kind` | When to use |
|---|---|
| `deposit` | Up-front money toward the repair, before work starts. |
| `final` | Payment at pickup / after work. |
| `partial` | Any payment that doesn't fit deposit/final cleanly (e.g. paid mid-way). |
| `refund` | Money going back to customer. `cents` negative. |
| `transfer` | Money paid for a regas booking being applied toward a repair. `method='transfer_from_booking'`, `note` holds the origin booking UID. The regas `bookings_meta` row is untouched. |

### 2.3 `repair_events` (new)

One row per time event. A Job can have 0..N of these, any mix of kinds.

| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | — |
| `job_id` | INTEGER FK → `repair_jobs(id)` ON DELETE CASCADE | — |
| `kind` | TEXT | `dropoff` / `repair` / `pickup` / `part_pickup` / `custom` |
| `date` | TEXT | `YYYY-MM-DD` Brisbane. Required. |
| `start_time` | TEXT | `HH:MM`. Nullable for all-day events. |
| `end_time` | TEXT | `HH:MM`. Only set when `kind='repair'` or `kind='custom'` with a range. |
| `location` | TEXT | Where this event happens. Defaults from `repair_jobs.address` at creation; editable per event. Empty = at the shop (Eagleby). **New in this redesign.** |
| `status` | TEXT | `tentative` / `confirmed`. Default rule in §2.3.2. Tentative events go on the calendar with a `?` prefix so Andy sees the slot is held. **New in this redesign.** |
| `note` | TEXT | Free-form |
| `on_calendar` | INTEGER | Boolean 0/1. Default rule in §2.3.1. |
| `cal_uid` | TEXT | iCloud event UID. Only populated when `on_calendar=1`. Empty string when off. |
| `created_at` | INTEGER | unix seconds |
| `updated_at` | INTEGER | unix seconds |

#### 2.3.1 Default value of `on_calendar`

| `kind` | `location` empty (at shop) | `location` set (Andy travels) |
|---|---|---|
| `repair` | **1** | **1** |
| `dropoff` | 0 | **1** |
| `pickup` | 0 | **1** |
| `part_pickup` | 0 | **1** |
| `custom` | 0 | **1** |

Rationale: the calendar's job is to remind Andy where to physically be. If he's traveling to the customer's place (location set), it must be on the calendar regardless of event kind. If the customer comes to Eagleby (no location), only the actual work day matters — dropoff/pickup are implicit.

**Rules**:

- `on_calendar` is per-event and user-overridable. The UI exposes the toggle directly (not hidden in an "Advanced" section) because on-site jobs are common and the user will toggle often.
- Updating `date` / `start_time` / `end_time` / `location` / `status` on a row with `on_calendar=1` triggers a CalDAV update (PROPFIND → PUT with `If-Match`; the pattern we fixed earlier).
- Flipping `on_calendar` from 1 → 0 deletes the iCloud event and clears `cal_uid`.
- Flipping `on_calendar` from 0 → 1 creates a new iCloud event and populates `cal_uid`.
- `location` is included as the iCal `LOCATION` property on the synced event and is shown on the Run page regardless of whether it syncs.

#### 2.3.2 Default value of `status` and `?` prefix behavior

| Event created… | Default `status` |
|---|---|
| Any `kind` on a job that has no deposit/transfer payment yet | `tentative` |
| Any `kind` on a job that already has a deposit/transfer payment | `confirmed` |

**Transition**: when a `deposit` or `transfer` payment is recorded on a job, any `tentative` events on that job are automatically promoted to `confirmed` (unless the user explicitly set one back to tentative).

**Calendar summary prefix**: tentative events are synced with a `?` prefix on the SUMMARY (e.g. `? 🔧 ABC123 · Toyota Camry · $340`). Apple Calendar doesn't render a tentative status visibly, so the prefix is literal title text written by the sync code. On promotion to confirmed, the sync code does a PROPFIND+PUT to rewrite the summary without the prefix. This holds the slot visually so Andy doesn't double-book.

### 2.4 `repair_parts` (unchanged schema, one FK rename for clarity)

| Column | Type | Change from current |
|---|---|---|
| `id` | INTEGER PK | — |
| `job_id` | INTEGER FK → `repair_jobs(id)` ON DELETE CASCADE | **Renamed** from `repair_job_id` for consistency with other new tables. |
| `description` | TEXT | — |
| `part_number` | TEXT | — |
| `supplier` | TEXT | — |
| `delivery_method` | TEXT | `delivery` / `pickup` |
| `eta` | TEXT | — |
| `status` | TEXT | `need_to_order` / `ordered` / `following_up` / `received` |
| `action_type` | TEXT | — |
| `action_date` | TEXT | — |
| `action_note` | TEXT | — |
| `ordered_at` | INTEGER | — |
| `received_at` | INTEGER | — |
| `cost_cents` | INTEGER | Supplier cost, for per-job profit computation. `0` = unknown. **New in this redesign.** |
| `disposition` | TEXT | Only meaningful on parts whose job was cancelled. One of `''` (default) / `return_pending` / `returned` / `keep_stock`. Drives the "cancelled jobs with parts on hand" list. **New in this redesign.** |
| `notes` | TEXT | — |
| `cal_uid` | TEXT | **Deprecated**: set empty. Parts no longer sync to calendar. See §7. |
| `created_at` | INTEGER | — |

### 2.5 `repair_quote_adjustments` (new)

Mid-job quote changes are append-only, not direct edits to `repair_jobs.quote_cents`. Example: diagnosis quoted $340 for compressor; after opening up the car, condenser also leaking → +$300. Store the original quote intact and add adjustment rows so the history settles "why is it more than you quoted?" disputes.

| Column | Type | Notes |
|---|---|---|
| `id` | INTEGER PK | — |
| `job_id` | INTEGER FK → `repair_jobs(id)` ON DELETE CASCADE | — |
| `cents` | INTEGER | Signed: positive = quote increased, negative = reduced. |
| `reason` | TEXT | Free-form explanation ("opened up — condenser also leaking") |
| `applied_at_date` | TEXT | `YYYY-MM-DD` Brisbane |
| `created_at` | INTEGER | unix seconds |

**Derived**:
- `effective_quote_cents = repair_jobs.quote_cents + SUM(repair_quote_adjustments.cents)`
- `balance = effective_quote_cents - SUM(repair_payments.cents)`

The `repair_jobs.quote_cents` column still exists and still holds the **original** quote. Never overwrite it.

---

## 3. Migration SQL

New migration file: `migrations/0008_repair_redesign.sql`.

Executed in **three phases** to stay reversible mid-way:

### Phase A — Create new tables (no data movement)

```sql
CREATE TABLE IF NOT EXISTS repair_payments (
  id               INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id           INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  kind             TEXT    NOT NULL,
  cents            INTEGER NOT NULL,
  method           TEXT    NOT NULL DEFAULT '',
  received_at_date TEXT    NOT NULL,
  note             TEXT    NOT NULL DEFAULT '',
  created_at       INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_repair_payments_job
  ON repair_payments(job_id);
CREATE INDEX IF NOT EXISTS idx_repair_payments_date
  ON repair_payments(received_at_date);

CREATE TABLE IF NOT EXISTS repair_events (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id       INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  kind         TEXT    NOT NULL,
  date         TEXT    NOT NULL,
  start_time   TEXT    NOT NULL DEFAULT '',
  end_time     TEXT    NOT NULL DEFAULT '',
  location     TEXT    NOT NULL DEFAULT '',
  status       TEXT    NOT NULL DEFAULT 'tentative',
  note         TEXT    NOT NULL DEFAULT '',
  on_calendar  INTEGER NOT NULL DEFAULT 0,
  cal_uid      TEXT    NOT NULL DEFAULT '',
  created_at   INTEGER NOT NULL,
  updated_at   INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_repair_events_job
  ON repair_events(job_id);
CREATE INDEX IF NOT EXISTS idx_repair_events_date
  ON repair_events(date);

CREATE TABLE IF NOT EXISTS repair_quote_adjustments (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id          INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  cents           INTEGER NOT NULL,
  reason          TEXT    NOT NULL DEFAULT '',
  applied_at_date TEXT    NOT NULL,
  created_at      INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_repair_quote_adjustments_job
  ON repair_quote_adjustments(job_id);

-- Add new columns to existing tables.
ALTER TABLE repair_jobs ADD COLUMN address         TEXT    NOT NULL DEFAULT '';
ALTER TABLE repair_jobs ADD COLUMN no_parts_needed INTEGER NOT NULL DEFAULT 0;
```

### Phase B — Backfill existing data

> **Idempotency**: the whole block is guarded by `WHERE (SELECT COUNT(*) FROM repair_payments) = 0` and `… FROM repair_events = 0`. Re-running the migration against an already-backfilled DB is a no-op. Only run against a fresh target.
>
> **Timezone**: D1's `'localtime'` resolves to the Worker's local time, which is UTC. Brisbane is UTC+10 year-round (no DST), so we use `'+10 hours'` explicitly everywhere a date is derived from a unix timestamp. Otherwise evening payments backfill to the wrong date.

```sql
-- Deposits: one row per job with a non-zero deposit.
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
  AND (SELECT COUNT(*) FROM repair_payments) = 0;

-- Final payments: one row per job with a non-zero final payment.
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

-- Helper: a job is considered "has deposit" if deposit_cents > 0 in the old schema.
-- This drives the initial event status (tentative vs confirmed).

-- Dropoff events.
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

-- Repair events (the "actual work" day).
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

-- Pickup events.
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

-- Collapse stage values: everything except done/declined/cancelled becomes 'active'.
UPDATE repair_jobs
SET stage = 'active'
WHERE stage NOT IN ('done', 'declined', 'cancelled');

-- Rename repair_parts.repair_job_id → job_id.
-- D1 (SQLite) doesn't support column rename directly in older versions;
-- use the table-swap pattern:
CREATE TABLE repair_parts_new (
  id              INTEGER PRIMARY KEY AUTOINCREMENT,
  job_id          INTEGER NOT NULL REFERENCES repair_jobs(id) ON DELETE CASCADE,
  description     TEXT    NOT NULL DEFAULT '',
  part_number     TEXT    NOT NULL DEFAULT '',
  supplier        TEXT    NOT NULL DEFAULT '',
  delivery_method TEXT    NOT NULL DEFAULT 'delivery',
  eta             TEXT    NOT NULL DEFAULT '',
  status          TEXT    NOT NULL DEFAULT 'need_to_order',
  action_type     TEXT    NOT NULL DEFAULT '',
  action_date     TEXT    NOT NULL DEFAULT '',
  action_note     TEXT    NOT NULL DEFAULT '',
  ordered_at      INTEGER NOT NULL DEFAULT 0,
  received_at     INTEGER NOT NULL DEFAULT 0,
  cost_cents      INTEGER NOT NULL DEFAULT 0,
  disposition     TEXT    NOT NULL DEFAULT '',
  notes           TEXT    NOT NULL DEFAULT '',
  cal_uid         TEXT    NOT NULL DEFAULT '',
  created_at      INTEGER NOT NULL
);
INSERT INTO repair_parts_new (id, job_id, description, part_number, supplier,
                              delivery_method, eta, status, action_type, action_date, action_note,
                              ordered_at, received_at, cost_cents, disposition,
                              notes, cal_uid, created_at)
  SELECT id, repair_job_id, description, part_number, supplier,
         delivery_method, eta, status, action_type, action_date, action_note,
         ordered_at, received_at, 0, '',
         notes, cal_uid, created_at
  FROM repair_parts;
DROP TABLE repair_parts;
ALTER TABLE repair_parts_new RENAME TO repair_parts;
CREATE INDEX idx_repair_parts_job ON repair_parts(job_id);
```

### Phase C — Drop obsolete columns from `repair_jobs`

Do this **after** the new Worker code is deployed and verified reading from the new tables. If anything goes wrong, Phase A+B are reversible (new tables can be dropped, data still intact).

```sql
-- SQLite in D1 may or may not support ALTER TABLE ... DROP COLUMN depending on version.
-- Safer: table-swap pattern again.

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
INSERT INTO repair_jobs_new (id, customer_name, customer_phone, vehicle, rego, description,
                             address, quote_cents, stage, no_parts_needed,
                             origin_booking_uid, notes, created_at, updated_at)
  SELECT id, customer_name, customer_phone, vehicle, rego, description,
         address, quote_cents, stage, no_parts_needed,
         origin_booking_uid, notes, created_at, updated_at
  FROM repair_jobs;
DROP TABLE repair_jobs;
ALTER TABLE repair_jobs_new RENAME TO repair_jobs;
```

---

## 4. New Worker API

Replaces current `/api/repairs/*` endpoints.

| Method + path | Request body | Response | Replaces |
|---|---|---|---|
| `GET /api/repairs` | — | `{ repairs: Job[] }` with embedded summaries (payment totals, event list, parts count) | current `/api/repairs` |
| `GET /api/repairs/:id` | — | `{ repair: Job, payments: Payment[], events: Event[], parts: Part[], quote_adjustments: QuoteAdjustment[] }` | current `/api/repairs/:id` |
| `POST /api/repairs` | `{ customer_name, customer_phone, vehicle, rego, description, quote_cents, origin_booking_uid?, notes?, initial_deposit?: { cents, method, received_at_date } }` | `{ repair: Job }` | current `/api/repairs` POST (today it accepts deposit fields on the job; move them into `initial_deposit`) |
| `PUT /api/repairs/:id` | Partial `{ customer_name?, ... quote_cents?, stage?, notes? }` — **no payment/event/date fields anymore** | `{ repair: Job }` | current `/api/repairs/:id` PUT (we strip payment and schedule from it) |
| `DELETE /api/repairs/:id` | — | `{ ok: true }` | same |
| `POST /api/repairs/:id/payments` | `{ kind, cents, method, received_at_date, note? }` | `{ payment: Payment }` | **new** |
| `PUT /api/repairs/:id/payments/:pid` | Partial payment fields | `{ payment: Payment }` | **new** |
| `DELETE /api/repairs/:id/payments/:pid` | — | `{ ok: true }` | **new** |
| `POST /api/repairs/:id/events` | `{ kind, date, start_time?, end_time?, location?, status?, note?, on_calendar? }` | `{ event: Event, cal_sync_error?: string }` | **new** |
| `PUT /api/repairs/:id/events/:eid` | Partial event fields | `{ event: Event, cal_sync_error?: string }` | **new** |
| `DELETE /api/repairs/:id/events/:eid` | — | `{ ok: true, cal_sync_error?: string }` | **new** |
| `POST /api/repairs/:id/quote-adjustments` | `{ cents, reason, applied_at_date }` | `{ adjustment: QuoteAdjustment }` | **new** |
| `PUT /api/repairs/:id/quote-adjustments/:aid` | Partial fields | `{ adjustment: QuoteAdjustment }` | **new** |
| `DELETE /api/repairs/:id/quote-adjustments/:aid` | — | `{ ok: true }` | **new** |
| `GET /api/repairs/:id/parts` + `POST / PUT / DELETE` | unchanged behavior | unchanged | existing endpoints; `cal_uid` field becomes dead (always empty) |
| `GET /api/repairs/stuck` | — | `{ buckets: { quoted_no_deposit: Job[], tentative_date_approaching: Job[], deposit_no_parts_ordered: Job[], repair_approaching_parts_not_in: Job[], ready_to_schedule: Job[], balance_outstanding: Job[], unpriced: Job[], cancelled_parts_on_hand: Job[] } }` | **new** — see §6 |

### 4.1 JSON shapes

```typescript
type Job = {
  id: number;
  customer_name: string;
  customer_phone: string;
  vehicle: string;
  rego: string;
  description: string;
  address: string;
  quote_cents: number;
  stage: "active" | "done" | "declined" | "cancelled";
  no_parts_needed: boolean;
  origin_booking_uid: string;
  notes: string;
  created_at: number;
  updated_at: number;
  // Derived server-side for list views:
  effective_quote_cents: number; // quote_cents + SUM(quote_adjustments.cents)
  payment_total_cents: number;
  balance_cents: number;         // effective_quote_cents - payment_total_cents
  parts_total: number;
  parts_received: number;
  next_event?: { kind: string; date: string; start_time: string; location: string; status: "tentative" | "confirmed" };
};

type Payment = {
  id: number;
  job_id: number;
  kind: "deposit" | "final" | "partial" | "refund" | "transfer";
  cents: number;
  method: string;
  received_at_date: string; // YYYY-MM-DD
  note: string;
  created_at: number;
};

type Event = {
  id: number;
  job_id: number;
  kind: "dropoff" | "repair" | "pickup" | "part_pickup" | "custom";
  date: string;         // YYYY-MM-DD
  start_time: string;   // HH:MM or ""
  end_time: string;     // HH:MM or ""
  location: string;     // free-form; empty = at the shop
  status: "tentative" | "confirmed";
  note: string;
  on_calendar: boolean;
  cal_uid: string;
  created_at: number;
  updated_at: number;
};

type QuoteAdjustment = {
  id: number;
  job_id: number;
  cents: number;              // signed
  reason: string;
  applied_at_date: string;    // YYYY-MM-DD
  created_at: number;
};
```

---

## 5. Calendar sync behavior (critical change)

**Before**: Every `repair_jobs` row syncs 3 events (dropoff/repair/pickup) + every `repair_parts` row syncs 1 event. A 3-part repair = **6 iCloud events**.

**After**: Only `repair_events` rows with `on_calendar=1` sync. Parts never sync. The `on_calendar` default follows the §2.3.1 rule:

- `kind='repair'` → always `on_calendar=1`
- `kind IN ('dropoff','pickup','part_pickup','custom')` → `on_calendar=1` iff `location` is set (Andy travels); else `on_calendar=0`

Every event is user-overridable. Typical in-shop repair = 1 iCal event. Typical on-site job (TX-valve at customer home) = 2–3 iCal events (dropoff/repair/pickup, all with `location` set, all on calendar). Parts never sync regardless of location.

**Tentative vs confirmed** (§2.3.2): both go on the calendar, but tentative events get a `?` prefix on the SUMMARY. Changing a tentative event's `status` to `confirmed` triggers a PROPFIND+PUT that rewrites the summary (strips the prefix).

### 5.1 Single sync function

Replaces both `syncPartCalEvent` and `syncRepairAppt`:

```js
// Pseudocode
async function syncJobEvent(env, event, job) {
  if (!event.on_calendar) {
    // Flipped off or was never on — ensure no iCloud event exists.
    if (event.cal_uid) {
      await deleteIcloudEvent(env, event.cal_uid);
      await setEventCalUid(env, event.id, '');
    }
    return;
  }

  // on_calendar is true.
  const summary = buildSummary(event, job);
  const ics     = buildEvent({ ... });

  if (event.cal_uid) {
    // Update existing: PROPFIND → PUT with If-Match
    const etag = await propfindEtag(env, event.cal_uid);
    if (etag === null) {
      // External deletion; create fresh with If-None-Match: *
      const newUid = await createIcloudEvent(env, ics);
      await setEventCalUid(env, event.id, newUid);
    } else {
      await putIcloudEvent(env, event.cal_uid, ics, { 'if-match': etag });
    }
  } else {
    const newUid = await createIcloudEvent(env, ics);
    await setEventCalUid(env, event.id, newUid);
  }
}
```

The `PROPFIND → If-Match` pattern is the one we settled on in the 412 debugging session; see `memory/feedback_caldav_etag.md`.

### 5.2 Event summary formats

Every synced iCal event uses:
- `SUMMARY` — formatted per kind, see below. Prefixed with `? ` when `status='tentative'`.
- `LOCATION` — the event's `location` field (empty = omitted)
- `DESCRIPTION` — job description + customer phone + balance

| `kind` | Summary (iCal), confirmed | Summary, tentative |
|---|---|---|
| `repair` | `🔧 {rego} · {vehicle} · ${balance}` | `? 🔧 {rego} · {vehicle} · ${balance}` |
| `pickup` | `🚗 Pickup · {rego} · {vehicle}` | `? 🚗 Pickup · {rego} · {vehicle}` |
| `dropoff` | `📥 Dropoff · {rego} · {vehicle}` | `? 📥 Dropoff · {rego} · {vehicle}` |
| `part_pickup` | `📦 Collect {part.description} · {supplier}` | `? 📦 Collect …` |
| `custom` | `{note}` | `? {note}` |

### 5.3 One-time cleanup

After the new code deploys, there will be stale iCloud events from the old 3-per-job + N-per-part regime. Run a cleanup pass that applies the §2.3.1 rule (not a blanket delete — on-site dropoff/pickup legitimately belong on the calendar):

```
For each repair_event WHERE on_calendar=1 AND kind != 'repair':
  If event.location = '' (shop-based):
    Delete iCloud event
    Set on_calendar=0, cal_uid=''
  Else (location set, Andy travels):
    Keep on_calendar=1; re-sync to apply new summary format

For each repair_part WHERE cal_uid != '':
  Delete iCloud event
  Set cal_uid=''
```

**Note**: backfilled dropoff/pickup events have empty `location` (the old schema never had one), so the cleanup will strip them all. For genuinely on-site jobs, Andy has to re-toggle `on_calendar=1` and set `location` manually after cleanup. Surface a one-time list of candidate on-site jobs (those whose `address` field is non-empty) in the admin UI so he can walk through them quickly.

This is a one-off worker endpoint `POST /api/repairs/sync/cleanup?secret=...` run manually once.

---

## 6. Stuck list (the daily workflow driver)

A single endpoint computes 8 buckets. Each bucket is a plain SQL query — no stored state.

### 6.1 Queries

Shared helper: Brisbane "today" is `date('now', '+10 hours')`. `effective_quote_cents` is `quote_cents + COALESCE(SUM(adjustments), 0)`.

**Bucket 1 — Quoted, no deposit, >3 days old**

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage = 'active'
  AND (strftime('%s', 'now') - j.created_at) > 3 * 86400
  AND NOT EXISTS (
    SELECT 1 FROM repair_payments p
    WHERE p.job_id = j.id AND p.kind IN ('deposit', 'transfer')
  );
```

**Bucket 2 — Tentative repair date approaching, no deposit** ← urgent subset of Bucket 1

Chase the customer before the pencilled date passes.

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage = 'active'
  AND NOT EXISTS (
    SELECT 1 FROM repair_payments p
    WHERE p.job_id = j.id AND p.kind IN ('deposit', 'transfer')
  )
  AND EXISTS (
    SELECT 1 FROM repair_events e
    WHERE e.job_id = j.id
      AND e.kind = 'repair'
      AND e.status = 'tentative'
      AND e.date >= date('now', '+10 hours')
      AND e.date <= date('now', '+10 hours', '+3 days')
  );
```

**Bucket 3 — Deposit received, parts not ordered** ← the main daily action list

Deposit in → order parts today. Excludes labour-only jobs; treats "parts exist but all still `need_to_order`" as not-ordered.

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage = 'active'
  AND j.no_parts_needed = 0
  AND EXISTS (
    SELECT 1 FROM repair_payments p
    WHERE p.job_id = j.id AND p.kind IN ('deposit', 'transfer')
  )
  AND NOT EXISTS (
    SELECT 1 FROM repair_parts pt
    WHERE pt.job_id = j.id AND pt.status != 'need_to_order'
  );
```

**Bucket 4 — Repair date approaching, parts not all in** ← the "something will go wrong" early warning

Repair event within next 2 days, **or** any part's ETA after the scheduled repair date, AND any part still not `received`. This is the bucket that Bark pushes daily.

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage = 'active'
  AND j.no_parts_needed = 0
  AND EXISTS (SELECT 1 FROM repair_events e2 WHERE e2.job_id = j.id AND e2.kind = 'repair')
  AND EXISTS (SELECT 1 FROM repair_parts pt WHERE pt.job_id = j.id AND pt.status != 'received')
  AND (
    EXISTS (
      SELECT 1 FROM repair_events e
      WHERE e.job_id = j.id
        AND e.kind = 'repair'
        AND e.date >= date('now', '+10 hours')
        AND e.date <= date('now', '+10 hours', '+2 days')
    )
    OR EXISTS (
      SELECT 1 FROM repair_parts pt
      JOIN   repair_events e ON e.job_id = pt.job_id
      WHERE pt.job_id = j.id
        AND e.kind = 'repair'
        AND pt.eta != ''
        AND pt.eta > e.date
    )
  );
```

**Bucket 5 — Ready to schedule the repair** ← exception case (no date agreed at diagnosis)

Deposit paid AND parts condition satisfied AND NO repair event exists yet. For the normal workflow a tentative repair event already exists, so this bucket is small.

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage = 'active'
  AND EXISTS (
    SELECT 1 FROM repair_payments p
    WHERE p.job_id = j.id AND p.kind IN ('deposit', 'transfer')
  )
  AND (
    j.no_parts_needed = 1
    OR (
      EXISTS (SELECT 1 FROM repair_parts pt WHERE pt.job_id = j.id)
      AND NOT EXISTS (
        SELECT 1 FROM repair_parts pt
        WHERE pt.job_id = j.id AND pt.status != 'received'
      )
    )
  )
  AND NOT EXISTS (
    SELECT 1 FROM repair_events e
    WHERE e.job_id = j.id AND e.kind = 'repair'
  );
```

**Bucket 6 — Balance outstanding**

Catches:
- active jobs whose repair event is past but balance > 0
- jobs marked `done` with balance > 0, regardless of whether a `repair` event exists (e.g. same-day on-site fix logged as `custom`).

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage IN ('active', 'done')
  AND (j.quote_cents + COALESCE((SELECT SUM(cents) FROM repair_quote_adjustments a WHERE a.job_id = j.id), 0)) > 0
  AND (j.quote_cents + COALESCE((SELECT SUM(cents) FROM repair_quote_adjustments a WHERE a.job_id = j.id), 0)) >
      COALESCE((SELECT SUM(cents) FROM repair_payments p WHERE p.job_id = j.id), 0)
  AND (
    j.stage = 'done'
    OR EXISTS (
      SELECT 1 FROM repair_events e
      WHERE e.job_id = j.id AND e.kind = 'repair' AND e.date < date('now', '+10 hours')
    )
  );
```

**Bucket 7 — Unpriced active jobs**

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage = 'active'
  AND j.quote_cents = 0;
```

**Bucket 8 — Cancelled jobs with parts on hand, no disposition**

Keeps return-vs-keep decisions visible instead of disappearing with the cancelled job.

```sql
SELECT j.*
FROM repair_jobs j
WHERE j.stage = 'cancelled'
  AND EXISTS (
    SELECT 1 FROM repair_parts pt
    WHERE pt.job_id = j.id
      AND pt.status = 'received'
      AND pt.disposition = ''
  );
```

### 6.2 UI treatment

New page `/repairs/stuck` (or default `/repairs` becomes "Stuck + Active"). Eight sections, each with the count and the job list. Clicking a job → `/repairs/:id`.

### 6.3 Bark push

Daily cron at 8am Brisbane: run the queries. If **Bucket 4 (repair date approaching, parts not all in)** has rows, Bark Andy with `"⚠️ Parts not in for {N} upcoming repair(s)"`. This is the bucket that prevents disasters — chasing suppliers or rescheduling customers is the action.

- Do **not** push Bucket 6 (money). Daily money reminders get ignored.
- Do **not** push Bucket 5 (ready to schedule). It's the exception path; browsing the admin UI is fine.

---

## 7. Workflow warnings (not a scheduling gate)

Scheduling a tentative repair date before parts arrive is the **normal** path (dates get discussed at diagnosis). There is no gate on creating repair events. Instead, two inline warnings catch the real failure modes:

### 7.1 Ordering parts without a deposit

When the user marks a part as `ordered` (or creates it with `status='ordered'`) on a job that has no `deposit`/`transfer` payment, show:

> ⚠️ No deposit recorded on this job. Parts are usually ordered after deposit received. [Order anyway] [Add deposit now]

### 7.2 Part ETA after the repair date

When saving a part with an `eta` that falls after the job's scheduled `repair` event date (either direction — new ETA, or editing repair date), show at entry time:

> ⚠️ ETA 15/12 is after the scheduled repair date 14/12. Chase supplier or move the repair date. [Save anyway]

Both warnings are **soft** (override always allowed). They exist because:
- Ordering parts before a deposit arrives is the most expensive mistake (Andy's cash out, customer might flake).
- ETA-after-repair-date would otherwise be invisible until the day arrives.

---

## 8. Admin UI changes

**Out of scope for the Worker+D1 phase. Documented here so the API contract above matches the UI's needs.**

- `/repairs/[id]` detail page: refactor into "sections" (Basics / Payments / Parts / Schedule), each with its own API calls. Replaces the current 907-line single-blob form.
- `/repairs` list: show by default the Stuck buckets + Active. Closed collapsed by default.
- `/run`: merge bookings + repair events into one chronological list for the day. Events with `on_calendar=0` still show here (they're today's to-dos).
- `/repairs/stuck`: optional new page, or just integrate into `/repairs`.
- Print page (worker-rendered): update to query new event table.

---

## 9. Edge cases settled in this doc

| Question | Resolution |
|---|---|
| Does regas get unified with repair into one "Job" type? | **No.** Regas stays in iCal source of truth. `repair_jobs` keeps its own table. |
| How does "deduct checking fee" work? | New `repair_payments` row with `kind='transfer'`, `method='transfer_from_booking'`, `note=<origin_booking_uid>`. Regas `bookings_meta` is **not** modified. |
| Can one payment cover multiple jobs? | **No.** Record separately on each job. |
| Does "zero parts received" auto-advance stage? | **No.** `stage` is only touched by explicit human action (Mark Done / Declined / Cancelled). Everything else is derived. |
| What happens to the `cal_uid` field on `repair_parts`? | Stops being written. Existing values are cleaned up by §5.3 and the column becomes dead weight (don't drop it yet; one-off cleanup is enough). |
| Can an event be scheduled before parts arrive? | **Yes, with a soft warning.** See §7. |
| What if a `repair` event date changes after sync? | PROPFIND → PUT with `If-Match` updates the single existing iCloud event. No stale duplicates, because only one iCal event per `repair_events` row (unlike the old 3+N model). |
| What if Andy wants a 2-day repair? | Create **two** `repair_events` rows, both `kind='repair'`, both `on_calendar=1`. Each is its own iCal event. Balance only computed once (payments are on the Job). |
| What about already-scheduled stale iCloud events from the old model? | §5.3 cleanup pass. Run once after deploy. |
| On-site jobs (TX-valve at customer home, 9pm pickup in Cornubia) — how do they appear on the calendar? | Set the event's `location` field; `on_calendar` defaults to `1` for any non-shop event (§2.3.1). The `LOCATION` property is pushed to iCal so Andy taps and navigates. |
| Labour-only or stock-part jobs — do they get stuck in Bucket 2? | **No.** Set `no_parts_needed=1` on the Job. Bucket 2 excludes them and Bucket 3 treats them as "parts condition satisfied" automatically (§6.1). |
| Cancelled job but parts are in Andy's garage — how is return-vs-keep tracked? | `repair_parts.disposition` field (`''` / `return_pending` / `returned` / `keep_stock`). Bucket 6 lists cancelled jobs with received parts where disposition is still empty. |
| Done job but money still owed — is it visible? | Bucket 4 includes `stage IN ('active', 'done')`. Marking a job done does not hide outstanding balance. |
| Walk-in with no quote yet — is it tracked? | Bucket 7 (`quote_cents=0` + `stage='active'`). |
| Quote changes mid-job (opened car up, more work needed)? | New row in `repair_quote_adjustments`. `quote_cents` on `repair_jobs` is never overwritten. Balance uses `effective_quote = quote + SUM(adjustments)`. |
| Cancellation after deposit — is deposit refunded? | Default assumption: **not refunded**. If Andy does refund, record a `kind='refund'` row with negative `cents` in `repair_payments`. No forfeiture logic. |
| Any deposit amount OK to order parts, or does it need to be fully paid? | **Any deposit counts.** $300 sometimes, $500 sometimes — no fixed rule. The "deposit received" check in queries and §7.1 is boolean: `EXISTS a payment with kind IN ('deposit','transfer')`. |
| Multiple admin users? | Andy and Xinya both. No permission split; both see and do everything. |
| Repair event created before any deposit — what status? | `tentative` by default (§2.3.2). Shows on calendar with `?` prefix. Auto-promoted to `confirmed` when deposit is recorded. |

---

## 10. Rollout plan

**Three phases. Each phase is deployable on its own; stop between phases to verify.**

### Phase 1 — Schema + backfill (this doc's §2–§3) · ~1 session

1. Write `migrations/0008_repair_redesign.sql` (Phase A + B only, keep old columns).
2. Run against local D1, verify counts match.
3. Run against prod D1 at a quiet time.
4. **Deliverable**: new tables populated, old columns still intact. Nothing in Worker/Admin reads from new tables yet.

### Phase 2 — Worker API + sync behavior (this doc's §4–§7) · ~2 sessions

1. Add new endpoints under `/api/repairs/*` (payments, events, stuck list).
2. Change existing endpoints to write to new tables; keep writing the old columns too during a grace period (double-write).
3. Admin continues using old endpoints — nothing visible to Andy yet.
4. Deploy new `syncJobEvent` function; call it from new event endpoints. Old `syncPartCalEvent` / `syncRepairAppt` remain but become unreachable.
5. Run §5.3 cleanup script once.
6. Verify stuck-list queries with real data.
7. **Deliverable**: new API live, double-write in place, calendar reflects the §2.3.1 rule (repair always; dropoff/pickup only when `location` is set; parts never).

### Phase 3 — Admin UI rewrite · ~2 sessions

1. Rewrite `/repairs/[id]` to use new endpoints (sections instead of blob).
2. Update `/repairs` list to show stuck buckets.
3. Update `/run` to pull from `repair_events` instead of the old 3 date columns.
4. Update print page.
5. Remove double-write from Worker; drop obsolete columns (Phase C of migration).
6. **Deliverable**: entire system on new model; old columns gone.

---

## 11. Risks and rollback

| Risk | Mitigation |
|---|---|
| D1 migration fails midway | Phase A+B is append-only — nothing is destroyed. If backfill is wrong, drop the new tables and retry. |
| Worker API deployed with bug, double-write diverges | Grace-period double-write is read-reconciled: Worker reads from new tables but writes to both. If something's off, Admin still shows the old values (which are still correct). |
| iCloud 412 errors on new sync | We've settled this pattern in `feedback_caldav_etag.md`. Any new 412 is a bug, not a design flaw. |
| Admin UI broken for Andy | Phase 3 only deploys after Phase 2 has been running for ≥1 week and stuck list query results have been eyeballed. UI rollout is behind the already-stable API. |
| Stale iCloud events after deploy | §5.3 one-off cleanup script. Verify by checking iCloud count before/after. |

---

## 12. Decisions (resolved 2026-12-12, rev2)

1. **Payment date source**: `received_at_date` is explicit in the UI. Defaults to today; freely backdatable via a date picker next to the amount.
2. **Bucket 1 threshold**: **3 days.**
3. **Bark push target**: Daily cron at 8am Brisbane, **Bucket 4 (repair date approaching, parts not all in)** only. Bucket 5 (ready to schedule) and Bucket 6 (money) are not pushed — supersedes rev1's choice of Bucket 3.
4. **`on_calendar` toggle in UI**: **Exposed directly** on every event row, not hidden under "Advanced". On-site jobs are frequent enough that this will be used daily.
5. **Print page scope**: **Today's schedule only.** Stuck jobs live in the admin UI (`/repairs/stuck` or the default `/repairs` view). Printing a stuck list would mean the paper goes stale within minutes.
6. **Deposit amount**: **No fixed rule.** $300 sometimes, $500 sometimes. Any deposit received = parts may be ordered. No "deposit fully paid" check anywhere.
7. **Cancellation after deposit**: Policy undecided; default assumption is **deposit not refunded**. If refunded, record a `refund` payment row with negative `cents`. No forfeiture logic now.
8. **Admin users**: Both Andy and Xinya. **No permission split** — both see and do everything.
9. **Quote changes mid-job**: Append-only `repair_quote_adjustments` rows (see §2.5). Never overwrite `repair_jobs.quote_cents`.
