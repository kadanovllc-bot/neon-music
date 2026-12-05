-- Эфир: версии групп настроек и курсоры синхронизации устройств.
-- API должен менять документ и увеличивать revision в одной транзакции.
-- Клиент передаёт known_revision; сервер возвращает группы с большей revision.

CREATE TABLE IF NOT EXISTS user_preference_group_revisions (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  group_key varchar(24) NOT NULL
    CHECK (group_key IN ('music', 'podcasts', 'shorts', 'chats', 'appearance', 'accessibility')),
  revision bigint NOT NULL DEFAULT 1 CHECK (revision > 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by_device_id uuid REFERENCES user_devices(id) ON DELETE SET NULL,
  PRIMARY KEY (user_id, group_key)
);

CREATE INDEX IF NOT EXISTS user_preference_group_revisions_updated_idx
  ON user_preference_group_revisions(user_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS user_preference_device_cursors (
  user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  device_id uuid NOT NULL REFERENCES user_devices(id) ON DELETE CASCADE,
  group_key varchar(24) NOT NULL
    CHECK (group_key IN ('music', 'podcasts', 'shorts', 'chats', 'appearance', 'accessibility')),
  last_synced_revision bigint NOT NULL DEFAULT 0 CHECK (last_synced_revision >= 0),
  synced_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, device_id, group_key)
);

CREATE INDEX IF NOT EXISTS user_preference_device_cursors_pending_idx
  ON user_preference_device_cursors(user_id, device_id, group_key, last_synced_revision);

-- A device may only acknowledge sync for its own account.
CREATE OR REPLACE FUNCTION efir_check_preference_cursor_device_owner()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM user_devices d
    WHERE d.id = NEW.device_id AND d.user_id = NEW.user_id
  ) THEN
    RAISE EXCEPTION 'preference cursor device does not belong to user'
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS user_preference_cursor_device_owner
  ON user_preference_device_cursors;
CREATE TRIGGER user_preference_cursor_device_owner
  BEFORE INSERT OR UPDATE OF user_id, device_id
  ON user_preference_device_cursors
  FOR EACH ROW EXECUTE FUNCTION efir_check_preference_cursor_device_owner();
