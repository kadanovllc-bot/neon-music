-- Integration checks for migration 002. Runs in an isolated CI database.
DO $$
DECLARE
  source_a uuid;
  source_b uuid;
  artist_a uuid;
  album_a uuid;
  user_a uuid;
  user_b uuid;
  conversation_id_value uuid;
BEGIN
  INSERT INTO catalog_sources(source_key, display_name, source_type)
  VALUES ('ci-source-a-' || gen_random_uuid()::text, 'CI source A', 'owned')
  RETURNING id INTO source_a;

  INSERT INTO catalog_sources(source_key, display_name, source_type)
  VALUES ('ci-source-b-' || gen_random_uuid()::text, 'CI source B', 'partner')
  RETURNING id INTO source_b;

  INSERT INTO artists(source_id, name)
  VALUES (source_a, 'CI artist')
  RETURNING id INTO artist_a;

  INSERT INTO albums(source_id, artist_id, title)
  VALUES (source_a, artist_a, 'Valid CI album')
  RETURNING id INTO album_a;

  BEGIN
    INSERT INTO albums(source_id, artist_id, title)
    VALUES (source_b, artist_a, 'Invalid cross-source album');
    RAISE EXCEPTION 'cross-source artist reference was unexpectedly accepted';
  EXCEPTION WHEN foreign_key_violation THEN
    NULL;
  END;

  INSERT INTO users(display_name, email)
  VALUES ('CI sender', 'sender-' || gen_random_uuid()::text || '@example.test')
  RETURNING id INTO user_a;

  INSERT INTO users(display_name, email)
  VALUES ('CI non-member', 'nonmember-' || gen_random_uuid()::text || '@example.test')
  RETURNING id INTO user_b;

  INSERT INTO conversations(conversation_type, created_by)
  VALUES ('direct', user_a)
  RETURNING id INTO conversation_id_value;

  INSERT INTO conversation_members(conversation_id, user_id, role)
  VALUES (conversation_id_value, user_a, 'owner');

  INSERT INTO messages(conversation_id, sender_id, body)
  VALUES (conversation_id_value, user_a, 'valid member message');

  BEGIN
    INSERT INTO messages(conversation_id, sender_id, body)
    VALUES (conversation_id_value, user_b, 'invalid non-member message');
    RAISE EXCEPTION 'non-member message sender was unexpectedly accepted';
  EXCEPTION WHEN check_violation THEN
    NULL;
  END;

  IF album_a IS NULL THEN
    RAISE EXCEPTION 'valid album insert failed unexpectedly';
  END IF;
END;
$$;
