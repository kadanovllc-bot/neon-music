-- Durable outbox for background notifications.
-- Delivery workers claim rows with FOR UPDATE SKIP LOCKED and retry safely.

CREATE TABLE IF NOT EXISTS notification_outbox (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_type varchar(80) NOT NULL,
  recipient_user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  message_id uuid REFERENCES messages(id) ON DELETE CASCADE,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  status varchar(16) NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'processing', 'delivered', 'dead')),
  attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
  available_at timestamptz NOT NULL DEFAULT now(),
  locked_at timestamptz,
  locked_by varchar(120),
  delivered_at timestamptz,
  last_error varchar(1000),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (jsonb_typeof(payload) = 'object'),
  CHECK ((status = 'processing') = (locked_at IS NOT NULL)),
  CHECK ((status = 'delivered') = (delivered_at IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS notification_outbox_message_recipient_uq
  ON notification_outbox(message_id, recipient_user_id)
  WHERE message_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS notification_outbox_pending_idx
  ON notification_outbox(available_at, created_at)
  WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS notification_outbox_recipient_idx
  ON notification_outbox(recipient_user_id, created_at DESC);
