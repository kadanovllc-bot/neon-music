-- Integration checks for migration 003. Runs in an isolated CI database.
DO $$
DECLARE
  user_a uuid;
  user_b uuid;
  source_id_value uuid;
  track_id_value uuid;
  event_id_value uuid;
  default_visibility text;
  default_share boolean;
BEGIN
  INSERT INTO users(display_name, email)
  VALUES ('CI feed owner', 'feed-owner-' || gen_random_uuid()::text || '@example.test')
  RETURNING id INTO user_a;

  INSERT INTO users(display_name, email)
  VALUES ('CI feed follower', 'feed-follower-' || gen_random_uuid()::text || '@example.test')
  RETURNING id INTO user_b;

  INSERT INTO user_activity_preferences(user_id)
  VALUES (user_a)
  RETURNING profile_visibility, share_listening_activity
  INTO default_visibility, default_share;

  IF default_visibility <> 'private' OR default_share IS NOT FALSE THEN
    RAISE EXCEPTION 'activity privacy defaults must be private and opt-in';
  END IF;

  INSERT INTO user_follows(follower_id, followed_id, status)
  VALUES (user_b, user_a, 'accepted');

  BEGIN
    INSERT INTO user_follows(follower_id, followed_id, status)
    VALUES (user_a, user_a, 'accepted');
    RAISE EXCEPTION 'self-follow was unexpectedly accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  INSERT INTO catalog_sources(source_key, display_name, source_type)
  VALUES ('ci-feed-source-' || gen_random_uuid()::text, 'CI feed source', 'owned')
  RETURNING id INTO source_id_value;

  INSERT INTO tracks(source_id, title, availability_status)
  VALUES (source_id_value, 'CI shared track', 'metadata_only')
  RETURNING id INTO track_id_value;

  BEGIN
    INSERT INTO activity_events(actor_user_id, event_type, track_id, visibility)
    VALUES (user_a, 'track_shared', track_id_value, 'followers');
    RAISE EXCEPTION 'activity without explicit consent was unexpectedly accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  UPDATE user_activity_preferences
  SET profile_visibility = 'followers', share_track_shares = true
  WHERE user_id = user_a;

  BEGIN
    INSERT INTO activity_events(actor_user_id, event_type, track_id, visibility)
    VALUES (user_a, 'track_shared', track_id_value, 'public');
    RAISE EXCEPTION 'public activity for followers-only profile was unexpectedly accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  INSERT INTO activity_events(actor_user_id, event_type, track_id, visibility)
  VALUES (user_a, 'track_shared', track_id_value, 'followers')
  RETURNING id INTO event_id_value;

  DELETE FROM tracks WHERE id = track_id_value;

  IF NOT EXISTS (
    SELECT 1 FROM activity_events
    WHERE id = event_id_value AND track_id IS NULL AND deleted_at IS NULL
  ) THEN
    RAISE EXCEPTION 'activity event must survive catalog track deletion without retaining a dangling FK';
  END IF;

  INSERT INTO user_blocks(blocker_id, blocked_id) VALUES (user_a, user_b);
  IF NOT EXISTS (
    SELECT 1 FROM user_blocks WHERE blocker_id = user_a AND blocked_id = user_b
  ) THEN
    RAISE EXCEPTION 'block relationship was not stored';
  END IF;
END;
$$;
