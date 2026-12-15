-- Add card_time to repair_payments for EFTPOS Air settlement bucketing.
-- card_time stores the Brisbane datetime of the tap ("YYYY-MM-DDTHH:MM").
-- Empty string means not a card payment or time not recorded.
ALTER TABLE repair_payments ADD COLUMN card_time TEXT NOT NULL DEFAULT '';
