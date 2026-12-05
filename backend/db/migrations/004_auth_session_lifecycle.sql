-- Efir: credential lifecycle and refresh-session rotation.
-- Depends on 001_initial_schema.sql.

ALTER TABLE auth_identities
  ADD COLUMN IF NOT EXISTS password_hash_algorithm varchar(20),
  ADD COLUMN IF NOT EXISTS password_changed_at timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'auth_identities_password_hash_algorithm_check'
      AND conrelid = 'auth_identities'::regclass
  ) THEN
    ALTER TABLE auth_identities
      ADD CONSTRAINT auth_identities_password_hash_algorithm_check
      CHECK (
        password_hash_algorithm IS NULL
        OR password_hash_algorithm IN ('argon2id', 'bcrypt')
      );
  END IF;
END $$;

ALTER TABLE user_sessions
  ADD COLUMN IF NOT EXISTS family_id uuid,
  ADD COLUMN IF NOT EXISTS last_used_at timestamptz,
  ADD COLUMN IF NOT EXISTS rotated_at timestamptz,
  ADD COLUMN IF NOT EXISTS replaced_by_session_id uuid,
  ADD COLUMN IF NOT EXISTS revocation_reason varchar(32);

UPDATE user_sessions
SET family_id = gen_random_uuid()
WHERE family_id IS NULL;

ALTER TABLE user_sessions
  ALTER COLUMN family_id SET DEFAULT gen_random_uuid(),
  ALTER COLUMN family_id SET NOT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'user_sessions_replaced_by_fk'
      AND conrelid = 'user_sessions'::regclass
  ) THEN
    ALTER TABLE user_sessions
      ADD CONSTRAINT user_sessions_replaced_by_fk
      FOREIGN KEY (replaced_by_session_id)
      REFERENCES user_sessions(id) ON DELETE SET NULL;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'user_sessions_revocation_reason_check'
      AND conrelid = 'user_sessions'::regclass
  ) THEN
    ALTER TABLE user_sessions
      ADD CONSTRAINT user_sessions_revocation_reason_check
      CHECK (
        revocation_reason IS NULL
        OR revocation_reason IN (
          'logout', 'rotated', 'reuse_detected', 'password_changed',
          'admin_action', 'expired', 'security_reset'
        )
      );
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS user_sessions_family_idx
  ON user_sessions(family_id, created_at);
CREATE INDEX IF NOT EXISTS user_sessions_expiry_active_idx
  ON user_sessions(expires_at)
  WHERE revoked_at IS NULL;
