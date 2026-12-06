package main

import (
	"context"
	"database/sql"
	"errors"
	"strings"
	"time"
)

var errDeviceInvalid = errors.New("device registration is invalid")
var errDeviceNotFound = errors.New("device not found")

type deviceRegistration struct {
	DeviceLabel  string
	Platform     string
	PushToken    string
	PushProvider string
	AppVersion   string
}
type userDevice struct {
	ID          string `json:"id"`
	DeviceLabel string `json:"device_label"`
	Platform    string `json:"platform"`
	AppVersion  string `json:"app_version,omitempty"`
	LastSeenAt  string `json:"last_seen_at"`
	CreatedAt   string `json:"created_at"`
}
type deviceStore interface {
	RegisterDevice(context.Context, string, deviceRegistration, time.Time) (userDevice, error)
	ListDevices(context.Context, string) ([]userDevice, error)
	RevokeDevice(context.Context, string, string, time.Time) error
}
type postgresDeviceStore struct{ db *sql.DB }

func newPostgresDeviceStore(db *sql.DB) *postgresDeviceStore { return &postgresDeviceStore{db: db} }
func (s *postgresDeviceStore) RegisterDevice(ctx context.Context, userID string, input deviceRegistration, now time.Time) (userDevice, error) {
	if s == nil || s.db == nil {
		return userDevice{}, errors.New("device database unavailable")
	}
	input.DeviceLabel = strings.TrimSpace(input.DeviceLabel)
	input.Platform = strings.ToLower(strings.TrimSpace(input.Platform))
	input.PushProvider = strings.ToLower(strings.TrimSpace(input.PushProvider))
	input.AppVersion = strings.TrimSpace(input.AppVersion)
	input.PushToken = strings.TrimSpace(input.PushToken)
	if input.Platform != "android" && input.Platform != "ios" && input.Platform != "web" && input.Platform != "desktop" {
		return userDevice{}, errDeviceInvalid
	}
	if len(input.DeviceLabel) > 120 || len(input.AppVersion) > 40 || len(input.PushToken) > 4096 || len(input.PushProvider) > 30 {
		return userDevice{}, errDeviceInvalid
	}
	if input.PushToken != "" {
		validProvider := (input.Platform == "android" && (input.PushProvider == "hms" || input.PushProvider == "fcm")) ||
			(input.Platform == "ios" && input.PushProvider == "apns")
		if !validProvider {
			return userDevice{}, errDeviceInvalid
		}
	}
	if input.PushToken == "" && input.PushProvider != "" {
		return userDevice{}, errDeviceInvalid
	}
	var d userDevice
	var last, created time.Time
	var err error
	if input.PushToken != "" {
		err = s.db.QueryRowContext(ctx, `INSERT INTO user_devices(user_id,device_label,platform,push_token,push_provider,app_version,last_seen_at) VALUES($1::uuid,NULLIF($2,''),$3,$4,$5,NULLIF($6,''),$7) ON CONFLICT(push_provider,push_token) WHERE push_token IS NOT NULL AND revoked_at IS NULL DO UPDATE SET user_id=EXCLUDED.user_id,device_label=EXCLUDED.device_label,platform=EXCLUDED.platform,app_version=EXCLUDED.app_version,last_seen_at=EXCLUDED.last_seen_at RETURNING id::text,COALESCE(device_label,''),platform,COALESCE(app_version,''),last_seen_at,created_at`, userID, input.DeviceLabel, input.Platform, input.PushToken, input.PushProvider, input.AppVersion, now).Scan(&d.ID, &d.DeviceLabel, &d.Platform, &d.AppVersion, &last, &created)
	} else {
		err = s.db.QueryRowContext(ctx, `INSERT INTO user_devices(user_id,device_label,platform,app_version,last_seen_at) VALUES($1::uuid,NULLIF($2,''),$3,NULLIF($4,''),$5) RETURNING id::text,COALESCE(device_label,''),platform,COALESCE(app_version,''),last_seen_at,created_at`, userID, input.DeviceLabel, input.Platform, input.AppVersion, now).Scan(&d.ID, &d.DeviceLabel, &d.Platform, &d.AppVersion, &last, &created)
	}
	if err != nil {
		return userDevice{}, err
	}
	d.LastSeenAt = last.UTC().Format(time.RFC3339Nano)
	d.CreatedAt = created.UTC().Format(time.RFC3339Nano)
	return d, nil
}
func (s *postgresDeviceStore) ListDevices(ctx context.Context, userID string) ([]userDevice, error) {
	if s == nil || s.db == nil {
		return nil, errors.New("device database unavailable")
	}
	rows, err := s.db.QueryContext(ctx, `SELECT id::text,COALESCE(device_label,''),platform,COALESCE(app_version,''),last_seen_at,created_at FROM user_devices WHERE user_id=$1::uuid AND revoked_at IS NULL ORDER BY last_seen_at DESC LIMIT 50`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	items := make([]userDevice, 0)
	for rows.Next() {
		var d userDevice
		var last, created time.Time
		if err := rows.Scan(&d.ID, &d.DeviceLabel, &d.Platform, &d.AppVersion, &last, &created); err != nil {
			return nil, err
		}
		d.LastSeenAt = last.UTC().Format(time.RFC3339Nano)
		d.CreatedAt = created.UTC().Format(time.RFC3339Nano)
		items = append(items, d)
	}
	return items, rows.Err()
}
func (s *postgresDeviceStore) RevokeDevice(ctx context.Context, userID, deviceID string, now time.Time) error {
	if s == nil || s.db == nil {
		return errors.New("device database unavailable")
	}
	result, err := s.db.ExecContext(ctx, `UPDATE user_devices SET revoked_at=$3,push_token=NULL WHERE id=$1::uuid AND user_id=$2::uuid AND revoked_at IS NULL`, deviceID, userID, now)
	if err != nil {
		return err
	}
	n, err := result.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errDeviceNotFound
	}
	return nil
}

func (s *postgresDeviceStore) RevokePushToken(ctx context.Context, provider, token string) error {
	if s == nil || s.db == nil {
		return errors.New("device database unavailable")
	}
	provider = strings.TrimSpace(strings.ToLower(provider))
	token = strings.TrimSpace(token)
	if provider == "" || token == "" {
		return errDeviceInvalid
	}
	_, err := s.db.ExecContext(ctx, `UPDATE user_devices
  SET revoked_at=NOW(), push_token=NULL
  WHERE push_provider=$1 AND push_token=$2 AND revoked_at IS NULL`, provider, token)
	return err
}
