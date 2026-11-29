-- Shared activity feed foundation.
-- Additive only: does not publish existing listening history or create demo activity.

CREATE TABLE user_follows (
  follower_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  followed_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status varchar(12) NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'accepted')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (follower_id, followed_id),
  CHECK (follower_id <> followed_id)
);
CREATE INDEX user_follows_followed_accepted_idx
  ON user_follows(followed_id, follower_id)
  WHERE status = 'accepted';
CREATE INDEX user_follows_follower_status_idx
  ON user_follows(follower_id, status, created_at DESC);

CREATE TABLE user_blocks (
  blocker_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);
CREATE INDEX user_blocks_blocked_idx ON user_blocks(blocked_id, blocker_id);

CREATE TABLE user_activity_preferences (
  user_id uuid PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  profile_visibility varchar(12) NOT NULL DEFAULT 'private'
    CHECK (profile_visibility IN ('private', 'followers', 'public')),
  share_listening_activity boolean NOT NULL DEFAULT false,
  share_track_shares boolean NOT NULL DEFAULT false,
  share_radio_activity boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE activity_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  event_type varchar(24) NOT NULL
    CHECK (event_type IN ('track_listened', 'track_shared', 'radio_started')),
  track_id uuid REFERENCES tracks(id) ON DELETE SET NULL,
  note varchar(280),
  visibility varchar(12) NOT NULL DEFAULT 'followers'
    CHECK (visibility IN ('followers', 'public')),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz,
  deleted_at timestamptz,
  CHECK (
    (event_type IN ('track_listened', 'track_shared') AND track_id IS NOT NULL)
    OR event_type = 'radio_started'
  ),
  CHECK (expires_at IS NULL OR expires_at > created_at)
);
CREATE INDEX activity_events_actor_time_idx
  ON activity_events(actor_user_id, created_at DESC, id DESC)
  WHERE deleted_at IS NULL;
CREATE INDEX activity_events_feed_time_idx
  ON activity_events(visibility, created_at DESC, id DESC)
  WHERE deleted_at IS NULL;
CREATE INDEX activity_events_track_idx ON activity_events(track_id)
  WHERE track_id IS NOT NULL;

-- Enforce explicit sharing consent at the database boundary as a second line
-- of defense. The API must still filter each reader's visibility and blocks.
CREATE OR REPLACE FUNCTION enforce_activity_event_consent()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  prefs user_activity_preferences%ROWTYPE;
  sharing_enabled boolean;
BEGIN
  SELECT * INTO prefs
  FROM user_activity_preferences
  WHERE user_id = NEW.actor_user_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'activity sharing preferences are not configured'
      USING ERRCODE = '23514';
  END IF;

  CASE NEW.event_type
    WHEN 'track_listened' THEN sharing_enabled := prefs.share_listening_activity;
    WHEN 'track_shared' THEN sharing_enabled := prefs.share_track_shares;
    WHEN 'radio_started' THEN sharing_enabled := prefs.share_radio_activity;
    ELSE sharing_enabled := false;
  END CASE;

  IF NOT sharing_enabled THEN
    RAISE EXCEPTION 'activity event requires explicit sharing consent'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.visibility = 'public' AND prefs.profile_visibility <> 'public' THEN
    RAISE EXCEPTION 'public activity requires a public profile'
      USING ERRCODE = '23514';
  END IF;

  IF NEW.visibility = 'followers' AND prefs.profile_visibility = 'private' THEN
    RAISE EXCEPTION 'followers-only activity requires a followers or public profile'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER activity_events_consent_check
BEFORE INSERT OR UPDATE OF actor_user_id, event_type, visibility ON activity_events
FOR EACH ROW
EXECUTE FUNCTION enforce_activity_event_consent();
