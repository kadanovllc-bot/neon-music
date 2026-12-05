-- Эфир: tighten JSON preference documents and profile normalization.
-- JSON preference groups are objects (not arrays, scalars, or JSON null).
-- Application code remains responsible for validating each group's versioned schema.

ALTER TABLE user_preferences
  ADD CONSTRAINT user_preferences_music_object_chk
    CHECK (jsonb_typeof(music) = 'object'),
  ADD CONSTRAINT user_preferences_podcasts_object_chk
    CHECK (jsonb_typeof(podcasts) = 'object'),
  ADD CONSTRAINT user_preferences_shorts_object_chk
    CHECK (jsonb_typeof(shorts) = 'object'),
  ADD CONSTRAINT user_preferences_chats_object_chk
    CHECK (jsonb_typeof(chats) = 'object'),
  ADD CONSTRAINT user_preferences_appearance_object_chk
    CHECK (jsonb_typeof(appearance) = 'object'),
  ADD CONSTRAINT user_preferences_accessibility_object_chk
    CHECK (jsonb_typeof(accessibility) = 'object');

-- Keep the stored username canonical. Existing usernames are normalized before
-- the constraint is installed; the lower-case unique index remains authoritative.
UPDATE user_profiles SET username = lower(username)
WHERE username <> lower(username);

ALTER TABLE user_profiles
  ADD CONSTRAINT user_profiles_username_canonical_chk
    CHECK (username = lower(username));
