-- Enforce source ownership across catalog relations and chat sender membership.
-- Safe additive migration: does not rewrite or delete existing rows.

CREATE UNIQUE INDEX artists_source_id_id_uq ON artists(source_id, id);
CREATE UNIQUE INDEX albums_source_id_id_uq ON albums(source_id, id);

ALTER TABLE albums
  ADD CONSTRAINT albums_artist_same_source_fk
  FOREIGN KEY (source_id, artist_id)
  REFERENCES artists(source_id, id)
  ON DELETE SET NULL (artist_id);

ALTER TABLE tracks
  ADD CONSTRAINT tracks_album_same_source_fk
  FOREIGN KEY (source_id, album_id)
  REFERENCES albums(source_id, id)
  ON DELETE SET NULL (album_id);

ALTER TABLE tracks
  ADD CONSTRAINT tracks_artist_same_source_fk
  FOREIGN KEY (source_id, artist_id)
  REFERENCES artists(source_id, id)
  ON DELETE SET NULL (artist_id);

CREATE OR REPLACE FUNCTION enforce_message_sender_membership()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  -- Lock the membership row so a concurrent member removal cannot race
  -- between the membership check and message insertion.
  PERFORM 1
  FROM conversation_members cm
  WHERE cm.conversation_id = NEW.conversation_id
    AND cm.user_id = NEW.sender_id
  FOR KEY SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'message sender must be a member of the conversation'
      USING ERRCODE = '23514';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER messages_sender_membership_check
BEFORE INSERT OR UPDATE OF conversation_id, sender_id ON messages
FOR EACH ROW
EXECUTE FUNCTION enforce_message_sender_membership();
