package main

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"time"
)

var errNotificationLeaseLost = errors.New("notification lease lost")
var errNotificationDatabaseUnavailable = errors.New("notification database unavailable")

type notificationJob struct {
	ID              string `json:"id"`
	EventType       string `json:"event_type"`
	RecipientUserID string `json:"recipient_user_id"`
	MessageID       string `json:"message_id,omitempty"`
	Payload         []byte `json:"payload"`
	AttemptCount    int    `json:"attempt_count"`
}
type notificationStore interface {
	ClaimPending(context.Context, string, int, time.Time) ([]notificationJob, error)
	MarkDelivered(context.Context, string, string, time.Time) error
	Retry(context.Context, string, string, time.Time, string, int) error
	ReleaseExpiredLeases(context.Context, time.Time, time.Duration) (int64, error)
}
type postgresNotificationStore struct{ db *sql.DB }

func newPostgresNotificationStore(db *sql.DB) *postgresNotificationStore {
	return &postgresNotificationStore{db: db}
}
func (s *postgresNotificationStore) ClaimPending(ctx context.Context, workerID string, limit int, now time.Time) ([]notificationJob, error) {
	if s == nil || s.db == nil {
		return nil, errNotificationDatabaseUnavailable
	}
	workerID = strings.TrimSpace(workerID)
	if workerID == "" {
		return nil, errors.New("worker id is required")
	}
	if limit < 1 {
		limit = 1
	}
	if limit > 100 {
		limit = 100
	}
	rows, err := s.db.QueryContext(ctx, `
 WITH candidates AS (
  SELECT id FROM notification_outbox
  WHERE status='pending' AND available_at<=$1
  ORDER BY available_at,created_at
  LIMIT $2
  FOR UPDATE SKIP LOCKED
 )
 UPDATE notification_outbox n
 SET status='processing',locked_at=$1,locked_by=$3,
     attempt_count=n.attempt_count+1,updated_at=$1
 FROM candidates c
 WHERE n.id=c.id
 RETURNING n.id::text,n.event_type,n.recipient_user_id::text,
           COALESCE(n.message_id::text,''),n.payload,n.attempt_count
 `, now, limit, workerID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	jobs := make([]notificationJob, 0)
	for rows.Next() {
		var j notificationJob
		if err := rows.Scan(&j.ID, &j.EventType, &j.RecipientUserID, &j.MessageID, &j.Payload, &j.AttemptCount); err != nil {
			return nil, err
		}
		jobs = append(jobs, j)
	}
	return jobs, rows.Err()
}
func (s *postgresNotificationStore) MarkDelivered(ctx context.Context, id, workerID string, now time.Time) error {
	if s == nil || s.db == nil {
		return errNotificationDatabaseUnavailable
	}
	result, err := s.db.ExecContext(ctx, `UPDATE notification_outbox SET status='delivered',delivered_at=$3,locked_at=NULL,locked_by=NULL,updated_at=$3,last_error=NULL WHERE id=$1::uuid AND status='processing' AND locked_by=$2`, id, workerID, now)
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errNotificationLeaseLost
	}
	return nil
}
func (s *postgresNotificationStore) Retry(ctx context.Context, id, workerID string, now time.Time, lastError string, maxAttempts int) error {
	if s == nil || s.db == nil {
		return errNotificationDatabaseUnavailable
	}
	if maxAttempts < 1 {
		maxAttempts = 1
	}
	if len(lastError) > 1000 {
		lastError = lastError[:1000]
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()
	var attempts int
	if err = tx.QueryRowContext(ctx, `SELECT attempt_count FROM notification_outbox WHERE id=$1::uuid AND status='processing' AND locked_by=$2 FOR UPDATE`, id, workerID).Scan(&attempts); errors.Is(err, sql.ErrNoRows) {
		return errNotificationLeaseLost
	} else if err != nil {
		return err
	}
	if attempts >= maxAttempts {
		_, err = tx.ExecContext(ctx, `UPDATE notification_outbox SET status='dead',locked_at=NULL,locked_by=NULL,last_error=$3,updated_at=$4 WHERE id=$1::uuid AND locked_by=$2`, id, workerID, lastError, now)
	} else {
		delay := notificationRetryDelay(attempts)
		_, err = tx.ExecContext(ctx, `UPDATE notification_outbox SET status='pending',available_at=$3,locked_at=NULL,locked_by=NULL,last_error=$4,updated_at=$5 WHERE id=$1::uuid AND locked_by=$2`, id, workerID, now.Add(delay), lastError, now)
	}
	if err != nil {
		return err
	}
	return tx.Commit()
}
func (s *postgresNotificationStore) ReleaseExpiredLeases(ctx context.Context, now time.Time, lease time.Duration) (int64, error) {
	if s == nil || s.db == nil {
		return 0, errNotificationDatabaseUnavailable
	}
	if lease <= 0 {
		lease = 2 * time.Minute
	}
	result, err := s.db.ExecContext(ctx, `UPDATE notification_outbox SET status='pending',locked_at=NULL,locked_by=NULL,available_at=$1,updated_at=$1,last_error=COALESCE(last_error,'worker lease expired') WHERE status='processing' AND locked_at<$2`, now, now.Add(-lease))
	if err != nil {
		return 0, err
	}
	return result.RowsAffected()
}
func notificationRetryDelay(attempt int) time.Duration {
	if attempt < 1 {
		attempt = 1
	}
	delay := 5 * time.Second
	for i := 1; i < attempt && delay < 15*time.Minute; i++ {
		delay *= 2
	}
	if delay > 15*time.Minute {
		delay = 15 * time.Minute
	}
	return delay
}
