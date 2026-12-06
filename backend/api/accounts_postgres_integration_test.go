package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"testing"
	"time"
)

func TestPostgresAccountRegistrationIntegration(t *testing.T) {
	databaseURL := os.Getenv("DATABASE_URL")
	if databaseURL == "" {
		t.Skip("DATABASE_URL is not configured")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	db, err := openDatabase(ctx, databaseURL)
	if err != nil {
		t.Fatalf("open test database: %v", err)
	}
	defer db.Close()

	store := newPostgresAccountStore(db)
	suffix := fmt.Sprintf("%d", time.Now().UnixNano())
	input := accountRegistration{
		Email: " Efir-" + suffix + "@Example.test ",
		Username: "efir_" + suffix,
		DisplayName: "Efir Integration",
		Password: "integration test password",
		DeviceLabel: "CI integration",
	}
	now := time.Now().UTC().Truncate(time.Microsecond)

	created, err := store.Register(ctx, input, now)
	if err != nil {
		t.Fatalf("Register: %v", err)
	}
	if created.UserID == "" || created.Session.SessionID == "" ||
		created.Session.FamilyID == "" || created.Session.RefreshToken == "" {
		t.Fatalf("registration returned incomplete account/session: %#v", created)
	}
	if created.Session.ExpiresAt.Sub(now) != refreshTokenLifetime {
		t.Fatalf("unexpected refresh expiry: %s", created.Session.ExpiresAt)
	}
	defer func() {
		_, _ = db.ExecContext(context.Background(), "DELETE FROM users WHERE id = $1::uuid", created.UserID)
	}()

	var email, username, displayName, algorithm, storedHash string
	if err := db.QueryRowContext(ctx, `
		SELECT u.email, p.username, p.display_name, a.password_hash_algorithm, s.refresh_token_hash
		FROM users u
		JOIN user_profiles p ON p.user_id = u.id
		JOIN auth_identities a ON a.user_id = u.id AND a.provider = 'password'
		JOIN user_sessions s ON s.user_id = u.id AND s.id = $2::uuid
		WHERE u.id = $1::uuid
	`, created.UserID, created.Session.SessionID).Scan(&email, &username, &displayName, &algorithm, &storedHash); err != nil {
		t.Fatalf("read created account: %v", err)
	}
	if email != "efir-"+suffix+"@example.test" || username != "efir_"+suffix ||
		displayName != input.DisplayName || algorithm != "argon2id" {
		t.Fatalf("unexpected persisted account values: email=%q username=%q display=%q algorithm=%q",
			email, username, displayName, algorithm)
	}
	if storedHash == created.Session.RefreshToken || !verifyRefreshToken(created.Session.RefreshToken, storedHash) {
		t.Fatal("refresh token was not stored as a verifiable digest")
	}

	var privacyCount, notificationCount, preferenceCount int
	for _, item := range []struct {
		query string
		dest  *int
	}{
		{"SELECT count(*) FROM user_privacy_settings WHERE user_id = $1::uuid", &privacyCount},
		{"SELECT count(*) FROM user_notification_preferences WHERE user_id = $1::uuid", &notificationCount},
		{"SELECT count(*) FROM user_preferences WHERE user_id = $1::uuid", &preferenceCount},
	} {
		if err := db.QueryRowContext(ctx, item.query, created.UserID).Scan(item.dest); err != nil {
			t.Fatalf("verify default rows: %v", err)
		}
	}
	if privacyCount != 1 || notificationCount != 1 || preferenceCount != 1 {
		t.Fatalf("missing default rows: privacy=%d notifications=%d preferences=%d",
			privacyCount, notificationCount, preferenceCount)
	}


	// Login accepts normalized email casing and issues a distinct session.
	loggedIn, err := store.Authenticate(ctx, "  EFIR-"+suffix+"@EXAMPLE.TEST ", input.Password, "Second device", now.Add(time.Minute))
	if err != nil {
		t.Fatalf("Authenticate valid credentials: %v", err)
	}
	if loggedIn.UserID != created.UserID || loggedIn.Session.SessionID == created.Session.SessionID ||
		loggedIn.Session.RefreshToken == "" || loggedIn.Session.FamilyID == "" {
		t.Fatalf("login did not issue a separate session: %#v", loggedIn)
	}
	for _, attempt := range []struct {
		email, password string
	}{
		{input.Email, "incorrect password value"},
		{"missing-" + suffix + "@example.test", input.Password},
	} {
		_, loginErr := store.Authenticate(ctx, attempt.email, attempt.password, "CI", now.Add(2*time.Minute))
		if !errors.Is(loginErr, errInvalidCredentials) {
			t.Fatalf("Authenticate(%q) error = %v, want generic invalid credentials", attempt.email, loginErr)
		}
	}
	var activeSessions int
	if err := db.QueryRowContext(ctx, "SELECT count(*) FROM user_sessions WHERE user_id = $1::uuid AND revoked_at IS NULL", created.UserID).Scan(&activeSessions); err != nil {
		t.Fatalf("count login sessions: %v", err)
	}
	if activeSessions != 2 {
		t.Fatalf("active sessions = %d, want registration + login sessions", activeSessions)
	}

	// A profile-name conflict occurs after the users and auth rows have been
	// inserted. The transaction must roll all of them back.
	duplicate := input
	duplicate.Email = "second-" + suffix + "@example.test"
	_, err = store.Register(ctx, duplicate, now)
	if !errors.Is(err, errAccountConflict) {
		t.Fatalf("duplicate username error = %v, want account conflict", err)
	}
	var partialRows int
	if err := db.QueryRowContext(ctx,
		"SELECT count(*) FROM users WHERE email = $1", duplicate.Email).Scan(&partialRows); err != nil {
		t.Fatalf("check registration rollback: %v", err)
	}
	if partialRows != 0 {
		t.Fatalf("failed registration left %d partial user rows", partialRows)
	}

}
