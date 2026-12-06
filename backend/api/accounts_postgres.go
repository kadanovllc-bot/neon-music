package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/mail"
	"regexp"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5/pgconn"
)

var (
	errAccountDatabaseUnavailable = errors.New("account database unavailable")
	errAccountRegistrationInvalid = errors.New("account registration is invalid")
	errAccountConflict             = errors.New("account email or username is already registered")
	errInvalidCredentials          = errors.New("invalid email or password")
	usernamePattern                = regexp.MustCompile(`^[a-z0-9_]{3,32}$`)
)

type accountRegistration struct {
	Email       string
	Username    string
	DisplayName string
	Password    string
	DeviceLabel string
}

type registeredAccount struct {
	UserID  string
	Session issuedSession
}

type postgresAccountStore struct {
	db *sql.DB
}

func newPostgresAccountStore(db *sql.DB) *postgresAccountStore {
	return &postgresAccountStore{db: db}
}

// Register creates credentials, profile defaults, preferences and the first
// refresh session atomically. The raw refresh token is returned once and never
// written to PostgreSQL.
func (s *postgresAccountStore) Register(
	ctx context.Context, input accountRegistration, now time.Time,
) (registeredAccount, error) {
	if s == nil || s.db == nil {
		return registeredAccount{}, errAccountDatabaseUnavailable
	}
	normalized, err := normalizeAccountRegistration(input)
	if err != nil {
		return registeredAccount{}, err
	}

	passwordHash, err := hashPassword(normalized.Password)
	if err != nil {
		return registeredAccount{}, fmt.Errorf("hash account password: %w", err)
	}
	refreshToken, err := generateRefreshToken()
	if err != nil {
		return registeredAccount{}, fmt.Errorf("generate initial refresh token: %w", err)
	}
	refreshDigest, err := hashRefreshToken(refreshToken)
	if err != nil {
		return registeredAccount{}, fmt.Errorf("digest initial refresh token: %w", err)
	}

	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{Isolation: sql.LevelReadCommitted})
	if err != nil {
		return registeredAccount{}, fmt.Errorf("begin account registration: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	var userID string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO users (display_name, email)
		VALUES ($1, $2)
		RETURNING id::text
	`, normalized.DisplayName, normalized.Email).Scan(&userID)
	if err != nil {
		return registeredAccount{}, accountWriteError("create account", err)
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO auth_identities
			(user_id, provider, provider_subject, password_hash,
			 password_hash_algorithm, password_changed_at)
		VALUES ($1::uuid, 'password', $2, $3, 'argon2id', $4)
	`, userID, normalized.Email, passwordHash, now); err != nil {
		return registeredAccount{}, accountWriteError("create password identity", err)
	}

	if _, err := tx.ExecContext(ctx, `
		INSERT INTO user_profiles (user_id, username, display_name)
		VALUES ($1::uuid, $2, $3)
	`, userID, normalized.Username, normalized.DisplayName); err != nil {
		return registeredAccount{}, accountWriteError("create user profile", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO user_privacy_settings (user_id) VALUES ($1::uuid)
	`, userID); err != nil {
		return registeredAccount{}, accountWriteError("create privacy defaults", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO user_notification_preferences (user_id) VALUES ($1::uuid)
	`, userID); err != nil {
		return registeredAccount{}, accountWriteError("create notification defaults", err)
	}
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO user_preferences (user_id) VALUES ($1::uuid)
	`, userID); err != nil {
		return registeredAccount{}, accountWriteError("create preference defaults", err)
	}

	expiresAt := now.Add(refreshTokenLifetime)
	var sessionID, familyID string
	err = tx.QueryRowContext(ctx, `
		INSERT INTO user_sessions
			(user_id, refresh_token_hash, device_label, expires_at, last_used_at)
		VALUES ($1::uuid, $2, NULLIF($3, ''), $4, $5)
		RETURNING id::text, family_id::text
	`, userID, refreshDigest, normalized.DeviceLabel, expiresAt, now).Scan(&sessionID, &familyID)
	if err != nil {
		return registeredAccount{}, accountWriteError("create initial session", err)
	}

	if err := tx.Commit(); err != nil {
		return registeredAccount{}, fmt.Errorf("commit account registration: %w", err)
	}

	return registeredAccount{
		UserID: userID,
		Session: issuedSession{
			UserID: userID, SessionID: sessionID, FamilyID: familyID,
			RefreshToken: refreshToken, ExpiresAt: expiresAt,
		},
	}, nil
}

// Authenticate verifies an active password identity and creates a fresh
// device session. Public callers receive one generic error for unknown,
// blocked, or incorrectly authenticated accounts.
func (s *postgresAccountStore) Authenticate(
	ctx context.Context, email, password, deviceLabel string, now time.Time,
) (registeredAccount, error) {
	if s == nil || s.db == nil {
		return registeredAccount{}, errAccountDatabaseUnavailable
	}
	email = strings.ToLower(strings.TrimSpace(email))
	deviceLabel = strings.TrimSpace(deviceLabel)
	parsedEmail, parseErr := mail.ParseAddress(email)
	if parseErr != nil || parsedEmail.Address != email ||
		len(email) > 320 || len(password) < 12 || len(password) > 1024 ||
		len(deviceLabel) > 120 {
		return registeredAccount{}, errInvalidCredentials
	}

	var userID, status, passwordHash, algorithm string
	err := s.db.QueryRowContext(ctx, `
		SELECT u.id::text, u.status, a.password_hash, a.password_hash_algorithm
		FROM users u
		JOIN auth_identities a ON a.user_id = u.id
		WHERE lower(u.email) = $1 AND a.provider = 'password'
		LIMIT 1
	`, email).Scan(&userID, &status, &passwordHash, &algorithm)
	if errors.Is(err, sql.ErrNoRows) {
		return registeredAccount{}, errInvalidCredentials
	}
	if err != nil {
		return registeredAccount{}, fmt.Errorf("load password identity: %w", err)
	}
	if status != "active" || algorithm != "argon2id" {
		return registeredAccount{}, errInvalidCredentials
	}
	valid, err := verifyPasswordHash(password, passwordHash)
	if err != nil || !valid {
		return registeredAccount{}, errInvalidCredentials
	}

	session, err := newPostgresSessionStore(s.db).CreateSession(ctx, userID, deviceLabel, now)
	if err != nil {
		return registeredAccount{}, fmt.Errorf("create login session: %w", err)
	}
	return registeredAccount{UserID: userID, Session: session}, nil
}

func normalizeAccountRegistration(input accountRegistration) (accountRegistration, error) {
	input.Email = strings.ToLower(strings.TrimSpace(input.Email))
	input.Username = strings.ToLower(strings.TrimSpace(input.Username))
	input.DisplayName = strings.TrimSpace(input.DisplayName)
	input.DeviceLabel = strings.TrimSpace(input.DeviceLabel)

	if input.Email == "" || len(input.Email) > 320 {
		return accountRegistration{}, errAccountRegistrationInvalid
	}
	parsedEmail, err := mail.ParseAddress(input.Email)
	if err != nil || parsedEmail.Address != input.Email {
		return accountRegistration{}, errAccountRegistrationInvalid
	}
	if !usernamePattern.MatchString(input.Username) {
		return accountRegistration{}, errAccountRegistrationInvalid
	}
	if input.DisplayName == "" {
		input.DisplayName = input.Username
	}
	if !utf8.ValidString(input.DisplayName) ||
		utf8.RuneCountInString(input.DisplayName) > 80 {
		return accountRegistration{}, errAccountRegistrationInvalid
	}
	if len(input.Password) < 12 || len(input.Password) > 1024 {
		return accountRegistration{}, errAccountRegistrationInvalid
	}
	if len(input.DeviceLabel) > 120 {
		return accountRegistration{}, errAccountRegistrationInvalid
	}
	return input, nil
}

func accountWriteError(operation string, err error) error {
	var postgresError *pgconn.PgError
	if errors.As(err, &postgresError) && postgresError.Code == "23505" {
		return errAccountConflict
	}
	return fmt.Errorf("%s: %w", operation, err)
}
