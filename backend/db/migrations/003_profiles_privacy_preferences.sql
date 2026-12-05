-- Эфир: публичные профили, приватность и пользовательские настройки.
-- Зависит от 001_initial_schema.sql и 002_chat_delivery_devices.sql.

CREATE TABLE IF NOT EXISTS user_profiles (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  username varchar(32) NOT NULL,
  display_name varchar(80) NOT NULL,
  bio varchar(500),
  website_url text,
  avatar_object_key text,
  cover_object_key text,
  profile_visibility varchar(16) NOT NULL DEFAULT 'public'
    CHECK (profile_visibility IN ('public', 'members', 'private')),
  searchable_by_username boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (username ~ '^[a-zA-Z0-9_]{3,32}$')
);
CREATE UNIQUE INDEX IF NOT EXISTS user_profiles_username_lower_uq
  ON user_profiles(lower(username));
CREATE INDEX IF NOT EXISTS user_profiles_display_name_idx
  ON user_profiles USING gin (to_tsvector('simple', display_name));

CREATE TABLE IF NOT EXISTS user_privacy_settings (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  allow_direct_messages varchar(16) NOT NULL DEFAULT 'everyone'
    CHECK (allow_direct_messages IN ('everyone', 'members', 'nobody')),
  show_online_status boolean NOT NULL DEFAULT true,
  show_last_seen boolean NOT NULL DEFAULT true,
  show_listening_activity boolean NOT NULL DEFAULT true,
  allow_group_invites varchar(16) NOT NULL DEFAULT 'everyone'
    CHECK (allow_group_invites IN ('everyone', 'members', 'nobody')),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS user_notification_preferences (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  messages_enabled boolean NOT NULL DEFAULT true,
  group_messages_enabled boolean NOT NULL DEFAULT true,
  mentions_enabled boolean NOT NULL DEFAULT true,
  reactions_enabled boolean NOT NULL DEFAULT true,
  podcast_updates_enabled boolean NOT NULL DEFAULT true,
  product_updates_enabled boolean NOT NULL DEFAULT false,
  quiet_hours_enabled boolean NOT NULL DEFAULT false,
  quiet_hours_start time,
  quiet_hours_end time,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (quiet_hours_enabled = false)
    OR (quiet_hours_start IS NOT NULL AND quiet_hours_end IS NOT NULL)
  )
);

CREATE TABLE IF NOT EXISTS user_preferences (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  music jsonb NOT NULL DEFAULT '{}'::jsonb,
  podcasts jsonb NOT NULL DEFAULT '{}'::jsonb,
  shorts jsonb NOT NULL DEFAULT '{}'::jsonb,
  chats jsonb NOT NULL DEFAULT '{}'::jsonb,
  appearance jsonb NOT NULL DEFAULT '{}'::jsonb,
  accessibility jsonb NOT NULL DEFAULT '{}'::jsonb,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Поля профиля отделены от auth credentials. Пароли, access/refresh tokens
-- и push tokens не должны попадать в эти JSON-настройки.
