package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"strings"
	"time"
)

const refreshTokenLifetime = 30 * 24 * time.Hour

var (
	errSessionDatabaseUnavailable = errors.New("session database unavailable")
	errRefreshSessionInvalid      = errors.New("refresh session is invalid or expired")
	errRefreshTokenReuse          = errors.New("refresh token reuse detected; session family revoked")
)

type issuedSession struct {
	UserID       string
	SessionID    string
	FamilyID     string
	RefreshToken string
	ExpiresAt    time.Time
}

type rotatedSession struct {
	UserID       string
	SessionID    string
	FamilyID     string
	RefreshToken string
	ExpiresAt    time.Time
}

type postgresSessionStore struct {
	db *sql.DB
}

func newPostgresSessionStore(db *sql.DB) *postgresSessionStore {
	return &postgresSessionStore{db: db}
}

// CreateSession persists only a digest of the opaque refresh token.
func (s *postgresSessionStore) CreateSession(
	ctx context.Context, userID, deviceLabel string, now time.Time,
) (issuedSession, error) {
	if s == nil || s.db == nil {
		return issuedSession{}, errSessionDatabaseUnavailable
	}
	userID = strings.TrimSpace(userID)
	if userID == "" {
		return issuedSession{}, errRefreshSessionInvalid
	}
	token, err := generateRefreshToken()
	if err != nil {
		return issuedSession{}, fmt.Errorf("create refresh credential: %w", err)
	}
	digest, err := hashRefreshToken(token)
	if err != nil {
		return issuedSession{}, err
	}
	expires := now.Add(refreshTokenLifetime)
	var result issuedSession
	result.RefreshToken = token
	result.ExpiresAt = expires
	err = s.db.QueryRowContext(ctx, `
		INSERT INTO user_sessions
			(user_id, refresh_token_hash, device_label, expires_at, last_used_at)
		VALUES ($1::uuid, $2, NULLIF($3, ''), $4, $5)
		RETURNING id::text, family_id::text
	`, userID, digest, strings.TrimSpace(deviceLabel), expires, now).Scan(&result.SessionID, &result.FamilyID)
	if err != nil {
		return issuedSession{}, fmt.Errorf("persist refresh session: %w", err)
	}
	result.UserID = userID
	return result, nil
}

// RotateRefreshToken is transactional. Reuse of a previously rotated token
// revokes every still-active session in that token family.
func (s *postgresSessionStore) RotateRefreshToken(
	ctx context.Context, token, deviceLabel string, now time.Time,
) (rotatedSession, error) {
	if s == nil || s.db == nil {
		return rotatedSession{}, errSessionDatabaseUnavailable
	}
	digest, err := hashRefreshToken(token)
	if err != nil {
		return rotatedSession{}, errRefreshSessionInvalid
	}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{Isolation: sql.LevelReadCommitted})
	if err != nil {
		return rotatedSession{}, fmt.Errorf("begin refresh rotation: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	var oldID, userID, familyID string
	var expiresAt time.Time
	var revokedAt sql.NullTime
	var revocationReason sql.NullString
	err = tx.QueryRowContext(ctx, `
		SELECT id::text, user_id::text, family_id::text, expires_at,
		       revoked_at, revocation_reason
		FROM user_sessions
		WHERE refresh_token_hash = $1
		FOR UPDATE
	`, digest).Scan(&oldID, &userID, &familyID, &expiresAt, &revokedAt, &revocationReason)
	if errors.Is(err, sql.ErrNoRows) {
		return rotatedSession{}, errRefreshSessionInvalid
	}
	if err != nil {
		return rotatedSession{}, fmt.Errorf("lock refresh session: %w", err)
	}

	if revokedAt.Valid {
		if revocationReason.Valid && revocationReason.String == "rotated" {
			if _, err := tx.ExecContext(ctx, `
				UPDATE user_sessions
				SET revoked_at = COALESCE(revoked_at, $2),
				    revocation_reason = CASE WHEN revoked_at IS NULL THEN 'reuse_detected' ELSE revocation_reason END
				WHERE family_id = $1::uuid AND revoked_at IS NULL
			`, familyID, now); err != nil {
				return rotatedSession{}, fmt.Errorf("revoke reused token family: %w", err)
			}
			if err := tx.Commit(); err != nil {
				return rotatedSession{}, fmt.Errorf("commit reuse response: %w", err)
			}
			return rotatedSession{}, errRefreshTokenReuse
		}
		return rotatedSession{}, errRefreshSessionInvalid
	}
	if !now.Before(expiresAt) {
		if _, err := tx.ExecContext(ctx, `
			UPDATE user_sessions
			SET revoked_at = $2, revocation_reason = 'expired'
			WHERE id = $1::uuid AND revoked_at IS NULL
		`, oldID, now); err != nil {
			return rotatedSession{}, fmt.Errorf("expire refresh session: %w", err)
		}
		if err := tx.Commit(); err != nil {
			return rotatedSession{}, fmt.Errorf("commit expired session: %w", err)
		}
		return rotatedSession{}, errRefreshSessionInvalid
	}

	newToken, err := generateRefreshToken()
	if err != nil {
		return rotatedSession{}, fmt.Errorf("generate rotated credential: %w", err)
	}
	newDigest, err := hashRefreshToken(newToken)
	if err != nil {
		return rotatedSession{}, err
	}
	newExpiry := now.Add(refreshTokenLifetime)
	var newID string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO user_sessions
			(user_id, refresh_token_hash, device_label, expires_at, family_id, last_used_at)
		VALUES ($1::uuid, $2, NULLIF($3, ''), $4, $5::uuid, $6)
		RETURNING id::text
	`, userID, newDigest, strings.TrimSpace(deviceLabel), newExpiry, familyID, now).Scan(&newID)
	if err != nil {
		return rotatedSession{}, fmt.Errorf("persist rotated session: %w", err)
	}
	if _, err := tx.ExecContext(ctx, `
		UPDATE user_sessions
		SET revoked_at = $2, rotated_at = $2, last_used_at = $2,
		    revocation_reason = 'rotated', replaced_by_session_id = $3::uuid
		WHERE id = $1::uuid AND revoked_at IS NULL
	`, oldID, now, newID); err != nil {
		return rotatedSession{}, fmt.Errorf("retire previous refresh session: %w", err)
	}
	if err := tx.Commit(); err != nil {
		return rotatedSession{}, fmt.Errorf("commit refresh rotation: %w", err)
	}
	return rotatedSession{
		UserID: userID, SessionID: newID, FamilyID: familyID,
		RefreshToken: newToken, ExpiresAt: newExpiry,
	}, nil
}

type activeSessionInfo struct {
	ID        string    `json:"id"`
	Device    string    `json:"device_label"`
	CreatedAt time.Time `json:"created_at"`
	LastUsed  time.Time `json:"last_used_at"`
	ExpiresAt time.Time `json:"expires_at"`
	Current   bool      `json:"current"`
}

// ListActiveSessions returns only unrevoked, unexpired sessions owned by the user.
func (s *postgresSessionStore) ListActiveSessions(ctx context.Context, userID, currentSessionID string, now time.Time) ([]activeSessionInfo, error) {
	if s == nil || s.db == nil {
		return nil, errSessionDatabaseUnavailable
	}
	rows, err := s.db.QueryContext(ctx, `
		SELECT id::text, COALESCE(device_label, ''), created_at,
		       COALESCE(last_used_at, created_at), expires_at
		FROM user_sessions
		WHERE user_id = $1::uuid AND revoked_at IS NULL AND expires_at > $2
		ORDER BY last_used_at DESC NULLS LAST, created_at DESC
		LIMIT 100
	`, userID, now)
	if err != nil {
		return nil, fmt.Errorf("list active sessions: %w", err)
	}
	defer rows.Close()
	result := make([]activeSessionInfo, 0)
	for rows.Next() {
		var item activeSessionInfo
		if err := rows.Scan(&item.ID, &item.Device, &item.CreatedAt, &item.LastUsed, &item.ExpiresAt); err != nil {
			return nil, fmt.Errorf("scan active session: %w", err)
		}
		item.Current = item.ID == currentSessionID
		result = append(result, item)
	}
	if err := rows.Err(); err != nil {
		return nil, fmt.Errorf("iterate active sessions: %w", err)
	}
	return result, nil
}

// RevokeAllSessions invalidates every active device session for an account.
func (s *postgresSessionStore) RevokeAllSessions(ctx context.Context, userID, reason string, now time.Time) (int64, error) {
	if s == nil || s.db == nil {
		return 0, errSessionDatabaseUnavailable
	}
	switch reason {
	case "security_reset", "password_changed", "admin_action":
	default:
		return 0, errRefreshSessionInvalid
	}
	result, err := s.db.ExecContext(ctx, `
		UPDATE user_sessions SET revoked_at = $2, revocation_reason = $3
		WHERE user_id = $1::uuid AND revoked_at IS NULL
	`, userID, now, reason)
	if err != nil {
		return 0, fmt.Errorf("revoke all sessions: %w", err)
	}
	count, err := result.RowsAffected()
	if err != nil {
		return 0, fmt.Errorf("count revoked sessions: %w", err)
	}
	return count, nil
}

// IsSessionActive confirms that a signed access token still belongs to a
// non-revoked, non-expired server-side session.
func (s *postgresSessionStore) IsSessionActive(ctx context.Context, userID, sessionID string, now time.Time) (bool, error) {
	if s == nil || s.db == nil {
		return false, errSessionDatabaseUnavailable
	}
	var active bool
	err := s.db.QueryRowContext(ctx, `
		SELECT EXISTS (
			SELECT 1 FROM user_sessions
			WHERE id = $1::uuid AND user_id = $2::uuid
			  AND revoked_at IS NULL AND expires_at > $3
		)
	`, sessionID, userID, now).Scan(&active)
	if err != nil {
		return false, fmt.Errorf("check active session: %w", err)
	}
	return active, nil
}

// RevokeSession revokes a single active session belonging to the user.
func (s *postgresSessionStore) RevokeSession(
	ctx context.Context, userID, sessionID, reason string, now time.Time,
) error {
	if s == nil || s.db == nil {
		return errSessionDatabaseUnavailable
	}
	switch reason {
	case "logout", "password_changed", "admin_action", "security_reset":
	default:
		return errRefreshSessionInvalid
	}
	result, err := s.db.ExecContext(ctx, `
		UPDATE user_sessions
		SET revoked_at = $3, revocation_reason = $4
		WHERE id = $1::uuid AND user_id = $2::uuid AND revoked_at IS NULL
	`, sessionID, userID, now, reason)
	if err != nil {
		return fmt.Errorf("revoke session: %w", err)
	}
	count, err := result.RowsAffected()
	if err != nil {
		return fmt.Errorf("check revoked session: %w", err)
	}
	if count == 0 {
		return errRefreshSessionInvalid
	}
	return nil
}
