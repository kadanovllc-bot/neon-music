-- Эфир: доставка сообщений, вложения, реакции, блокировки и устройства.
-- Зависит от 001_initial_schema.sql. Применять сначала в dev/staging и проверить
-- на копии данных перед production.

ALTER TABLE messages
  ADD COLUMN IF NOT EXISTS client_message_id varchar(100),
  ADD COLUMN IF NOT EXISTS message_kind varchar(20) NOT NULL DEFAULT 'text',
  ADD COLUMN IF NOT EXISTS reply_to_message_id uuid REFERENCES messages(id) ON DELETE SET NULL;

ALTER TABLE messages
  DROP CONSTRAINT IF EXISTS messages_body_check;
ALTER TABLE messages
  ADD CONSTRAINT messages_body_content_check
  CHECK (
    (message_kind = 'text' AND char_length(body) BETWEEN 1 AND 10000)
    OR (message_kind <> 'text' AND char_length(body) <= 10000)
  );

ALTER TABLE messages
  DROP CONSTRAINT IF EXISTS messages_message_kind_check;
ALTER TABLE messages
  ADD CONSTRAINT messages_message_kind_check
  CHECK (message_kind IN ('text', 'image', 'video', 'audio', 'file', 'voice', 'system'));

CREATE UNIQUE INDEX IF NOT EXISTS messages_sender_client_id_uq
  ON messages(sender_id, client_message_id)
  WHERE client_message_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS messages_reply_idx
  ON messages(reply_to_message_id)
  WHERE reply_to_message_id IS NOT NULL;

ALTER TABLE conversation_members
  ADD COLUMN IF NOT EXISTS is_muted boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS is_archived boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS is_pinned boolean NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS conversation_members_inbox_idx
  ON conversation_members(user_id, is_archived, is_pinned DESC, joined_at DESC);

CREATE TABLE IF NOT EXISTS message_receipts (
  message_id uuid NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  delivered_at timestamptz,
  read_at timestamptz,
  PRIMARY KEY (message_id, user_id),
  CHECK (read_at IS NULL OR delivered_at IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS message_receipts_user_unread_idx
  ON message_receipts(user_id, read_at)
  WHERE read_at IS NULL;

CREATE TABLE IF NOT EXISTS message_attachments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id uuid NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  uploaded_by uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  object_key text NOT NULL UNIQUE,
  original_name varchar(255) NOT NULL,
  content_type varchar(120) NOT NULL,
  size_bytes bigint NOT NULL CHECK (size_bytes > 0),
  checksum_sha256 char(64),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS message_attachments_message_idx
  ON message_attachments(message_id, created_at);

CREATE TABLE IF NOT EXISTS message_reactions (
  message_id uuid NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  reaction varchar(32) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id, reaction)
);
CREATE INDEX IF NOT EXISTS message_reactions_message_idx
  ON message_reactions(message_id, created_at);

CREATE TABLE IF NOT EXISTS user_blocks (
  blocker_user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_user_id, blocked_user_id),
  CHECK (blocker_user_id <> blocked_user_id)
);
CREATE INDEX IF NOT EXISTS user_blocks_blocked_idx
  ON user_blocks(blocked_user_id);

CREATE TABLE IF NOT EXISTS user_devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  device_label varchar(120),
  platform varchar(20) NOT NULL CHECK (platform IN ('android', 'ios', 'web', 'desktop')),
  push_token text,
  push_provider varchar(30),
  app_version varchar(40),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS user_devices_push_token_uq
  ON user_devices(push_provider, push_token)
  WHERE push_token IS NOT NULL AND revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS user_devices_user_active_idx
  ON user_devices(user_id, last_seen_at DESC)
  WHERE revoked_at IS NULL;

-- Курсорная пагинация и доставка: не полагаться на offset для длинных диалогов.
CREATE INDEX IF NOT EXISTS messages_conversation_cursor_idx
  ON messages(conversation_id, created_at DESC, id DESC);

-- Push-токены являются персональными данными: не включать их в обычные логи.
-- Отправка push должна выполняться worker-ом после проверки членства и настроек пользователя.
