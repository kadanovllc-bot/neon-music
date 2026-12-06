-- Эфир: единая матрица платформ и push-провайдеров.
-- FCM/HMS для Android, APNs для iOS, Web Push для web.
ALTER TABLE user_devices
  DROP CONSTRAINT IF EXISTS user_devices_push_provider_platform_check;
ALTER TABLE user_devices
  ADD CONSTRAINT user_devices_push_provider_platform_check
  CHECK (
    push_token IS NULL OR
    (platform = 'android' AND push_provider IN ('fcm', 'hms')) OR
    (platform = 'ios' AND push_provider = 'apns') OR
    (platform = 'web' AND push_provider = 'webpush')
  );

CREATE INDEX IF NOT EXISTS user_devices_provider_active_idx
  ON user_devices(push_provider, user_id, last_seen_at DESC)
  WHERE push_token IS NOT NULL AND revoked_at IS NULL;
