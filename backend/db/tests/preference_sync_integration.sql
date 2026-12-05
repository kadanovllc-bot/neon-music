-- PostgreSQL integration checks for preference revisions and device ownership.
-- Run after all migrations against a disposable test database.
DO $test$
DECLARE
  v_user_id uuid;
  v_other_user_id uuid;
  v_device_id uuid;
  v_revision bigint;
BEGIN
  INSERT INTO users (display_name, email)
  VALUES ('Preference integration test', 'preference-test-' || gen_random_uuid()::text || '@example.invalid')
  RETURNING id INTO v_user_id;

  INSERT INTO users (display_name, email)
  VALUES ('Other preference test', 'preference-other-' || gen_random_uuid()::text || '@example.invalid')
  RETURNING id INTO v_other_user_id;

  INSERT INTO user_devices (user_id, platform, device_label)
  VALUES (v_user_id, 'android', 'integration-test')
  RETURNING id INTO v_device_id;

  INSERT INTO user_preferences (user_id) VALUES (v_user_id);

  -- First write: expected revision 0 creates revision 1.
  INSERT INTO user_preference_group_revisions (user_id, group_key, revision, updated_at)
  SELECT v_user_id, 'music', 1, now()
  WHERE 0 = 0
  UNION ALL
  SELECT v_user_id, 'music', 0, now()
  WHERE 0 > 0 AND EXISTS (
    SELECT 1 FROM user_preference_group_revisions current
    WHERE current.user_id = v_user_id AND current.group_key = 'music' AND current.revision = 0
  )
  ON CONFLICT (user_id, group_key) DO UPDATE
    SET revision = user_preference_group_revisions.revision + 1,
        updated_at = now()
    WHERE user_preference_group_revisions.revision = 0
  RETURNING revision INTO v_revision;
  IF NOT FOUND OR v_revision <> 1 THEN
    RAISE EXCEPTION 'initial preference revision was not created as revision 1';
  END IF;

  -- Stale expected revision 0 must not update existing revision 1.
  INSERT INTO user_preference_group_revisions (user_id, group_key, revision, updated_at)
  SELECT v_user_id, 'music', 1, now()
  WHERE 0 = 0
  UNION ALL
  SELECT v_user_id, 'music', 0, now()
  WHERE 0 > 0 AND EXISTS (
    SELECT 1 FROM user_preference_group_revisions current
    WHERE current.user_id = v_user_id AND current.group_key = 'music' AND current.revision = 0
  )
  ON CONFLICT (user_id, group_key) DO UPDATE
    SET revision = user_preference_group_revisions.revision + 1,
        updated_at = now()
    WHERE user_preference_group_revisions.revision = 0
  RETURNING revision INTO v_revision;
  IF FOUND THEN
    RAISE EXCEPTION 'stale preference revision unexpectedly succeeded';
  END IF;

  -- Matching expected revision 1 increments the existing row to revision 2.
  INSERT INTO user_preference_group_revisions (user_id, group_key, revision, updated_at)
  SELECT v_user_id, 'music', 1, now()
  WHERE 1 = 0
  UNION ALL
  SELECT v_user_id, 'music', 1, now()
  WHERE 1 > 0 AND EXISTS (
    SELECT 1 FROM user_preference_group_revisions current
    WHERE current.user_id = v_user_id AND current.group_key = 'music' AND current.revision = 1
  )
  ON CONFLICT (user_id, group_key) DO UPDATE
    SET revision = user_preference_group_revisions.revision + 1,
        updated_at = now()
    WHERE user_preference_group_revisions.revision = 1
  RETURNING revision INTO v_revision;
  IF NOT FOUND OR v_revision <> 2 THEN
    RAISE EXCEPTION 'matching preference revision did not increment to 2';
  END IF;

  INSERT INTO user_preference_device_cursors
    (user_id, device_id, group_key, last_synced_revision)
  VALUES (v_user_id, v_device_id, 'music', 2);

  -- Cross-account device acknowledgements must be rejected by the trigger.
  BEGIN
    INSERT INTO user_preference_device_cursors
      (user_id, device_id, group_key, last_synced_revision)
    VALUES (v_other_user_id, v_device_id, 'music', 2);
    RAISE EXCEPTION 'cross-account preference cursor unexpectedly succeeded';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  DELETE FROM users WHERE id IN (v_user_id, v_other_user_id);
END
$test$;
