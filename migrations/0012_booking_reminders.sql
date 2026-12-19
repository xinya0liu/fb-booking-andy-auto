-- Reminder tracking for day-before SMS reminders.
-- reminder_status: 'scheduled' | 'sent' | 'skipped' | 'failed'
-- reminder_sent_at: unix seconds of when server.py sent the message
-- reminder_message: pre-built text so /reminder-poll can return it verbatim
-- reminder_error: last error string if reminder_status = 'failed'
ALTER TABLE bookings_meta ADD COLUMN reminder_status  TEXT    DEFAULT NULL;
ALTER TABLE bookings_meta ADD COLUMN reminder_sent_at INTEGER DEFAULT NULL;
ALTER TABLE bookings_meta ADD COLUMN reminder_message TEXT    DEFAULT NULL;
ALTER TABLE bookings_meta ADD COLUMN reminder_error   TEXT    DEFAULT NULL;
