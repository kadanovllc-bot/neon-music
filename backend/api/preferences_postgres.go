package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// postgresPreferenceStore persists each settings group in user_preferences and
// serializes concurrent writers through the per-user/group revision row.
var errPreferenceDatabaseUnavailable = errors.New("preference database is unavailable")

type postgresPreferenceStore struct {
	db *sql.DB
}

func newPostgresPreferenceStore(db *sql.DB) *postgresPreferenceStore {
	return &postgresPreferenceStore{db: db}
}

var preferenceColumns = map[string]string{
	"music":         "music",
	"podcasts":      "podcasts",
	"shorts":        "shorts",
	"chats":         "chats",
	"appearance":    "appearance",
	"accessibility": "accessibility",
}

func preferenceColumn(group string) (string, error) {
	column, ok := preferenceColumns[group]
	if !ok {
		return "", fmt.Errorf("unsupported preference group %q", group)
	}
	return column, nil
}

func (s *postgresPreferenceStore) GetPreference(ctx context.Context, userID, group string) (preferenceDocument, error) {
	if s == nil || s.db == nil {
		return preferenceDocument{}, errPreferenceDatabaseUnavailable
	}
	column, err := preferenceColumn(group)
	if err != nil {
		return preferenceDocument{}, err
	}
	query := fmt.Sprintf(`
		SELECT COALESCE(p.%s, '{}'::jsonb),
		       COALESCE(r.revision, 0),
		       r.updated_at
		FROM users u
		LEFT JOIN user_preferences p ON p.user_id = u.id
		LEFT JOIN user_preference_group_revisions r
		  ON r.user_id = u.id AND r.group_key = $2
		WHERE u.id = $1
	`, column)

	var raw []byte
	var revision int64
	var updatedAt sql.NullTime
	if err := s.db.QueryRowContext(ctx, query, userID, group).Scan(&raw, &revision, &updatedAt); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return preferenceDocument{}, errPreferenceNotFound
		}
		return preferenceDocument{}, err
	}
	if len(raw) == 0 {
		raw = []byte("{}")
	}
	doc := preferenceDocument{Revision: revision, Values: json.RawMessage(raw)}
	if updatedAt.Valid {
		doc.UpdatedAt = updatedAt.Time.UTC().Format(time.RFC3339Nano)
	}
	return doc, nil
}

func (s *postgresPreferenceStore) PutPreference(ctx context.Context, userID, group string, expectedRevision int64, values json.RawMessage) (preferenceDocument, error) {
	if s == nil || s.db == nil {
		return preferenceDocument{}, errPreferenceDatabaseUnavailable
	}
	column, err := preferenceColumn(group)
	if err != nil {
		return preferenceDocument{}, err
	}
	if expectedRevision < 0 || !isJSONObject(values) {
		return preferenceDocument{}, errors.New("invalid preference update")
	}

	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{Isolation: sql.LevelReadCommitted})
	if err != nil {
		return preferenceDocument{}, err
	}
	defer func() { _ = tx.Rollback() }()

	// Create the settings row only for an existing account. The FK prevents
	// attaching settings to an arbitrary/nonexistent user ID.
	if _, err = tx.ExecContext(ctx, `
		INSERT INTO user_preferences (user_id) VALUES ($1)
		ON CONFLICT (user_id) DO NOTHING
	`, userID); err != nil {
		return preferenceDocument{}, err
	}

	// A missing revision is revision 0, so the first insert is allowed only
	// when the client explicitly expects 0. Existing rows are locked by the
	// conflict update and incremented only when their revision still matches.
	var revision int64
	err = tx.QueryRowContext(ctx, `
		INSERT INTO user_preference_group_revisions (user_id, group_key, revision, updated_at)
		SELECT $1, $2, 1, now()
		WHERE $3 = 0
		UNION ALL
		SELECT $1, $2, $3, now()
		WHERE $3 > 0 AND EXISTS (
			SELECT 1
			FROM user_preference_group_revisions current
			WHERE current.user_id = $1
			  AND current.group_key = $2
			  AND current.revision = $3
		)
		ON CONFLICT (user_id, group_key) DO UPDATE
		SET revision = user_preference_group_revisions.revision + 1,
		    updated_at = now()
		WHERE user_preference_group_revisions.revision = $3
		RETURNING revision
	`, userID, group, expectedRevision).Scan(&revision)
	if errors.Is(err, sql.ErrNoRows) {
		return preferenceDocument{}, errPreferenceConflict
	}
	if err != nil {
		return preferenceDocument{}, err
	}

	update := fmt.Sprintf(`
		UPDATE user_preferences
		SET %s = $2::jsonb, updated_at = now()
		WHERE user_id = $1
		RETURNING updated_at
	`, column)
	var updatedAt time.Time
	if err := tx.QueryRowContext(ctx, update, userID, string(values)).Scan(&updatedAt); err != nil {
		return preferenceDocument{}, err
	}
	if err := tx.Commit(); err != nil {
		return preferenceDocument{}, err
	}

	return preferenceDocument{
		Revision:  revision,
		Values:    append(json.RawMessage(nil), values...),
		UpdatedAt: updatedAt.UTC().Format(time.RFC3339Nano),
	}, nil
}
