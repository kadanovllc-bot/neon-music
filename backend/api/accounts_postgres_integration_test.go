package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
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
		Email:       " Efir-" + suffix + "@Example.test ",
		Username:    "efir_" + suffix,
		DisplayName: "Efir Integration",
		Password:    "integration test password",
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

	// Exercise the real HTTP endpoints against PostgreSQL, including protected
	// preferences, refresh rotation/reuse detection, and logout revocation.
	tokenManager, err := newAccessTokenManager([]byte("integration-only-secret-with-32-bytes-minimum"))
	if err != nil {
		t.Fatalf("create integration token manager: %v", err)
	}
	httpAuth := &authHTTP{
		accounts: store,
		sessions: newPostgresSessionStore(db),
		tokens:   tokenManager,
	}
	httpHandler := newRouterWithAuth("integration", newPostgresPreferenceStore(db), httpAuth)
	send := func(method, path string, payload any, bearer string) *httptest.ResponseRecorder {
		t.Helper()
		var body strings.Reader
		if payload != nil {
			encoded, marshalErr := json.Marshal(payload)
			if marshalErr != nil {
				t.Fatalf("marshal request: %v", marshalErr)
			}
			body = *strings.NewReader(string(encoded))
		}
		req := httptest.NewRequest(method, path, &body)
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		rec := httptest.NewRecorder()
		httpHandler.ServeHTTP(rec, req)
		return rec
	}
	loginResponse := send(http.MethodPost, "/v1/auth/login", map[string]string{
		"email": input.Email, "password": input.Password, "device_label": "HTTP integration",
	}, "")
	if loginResponse.Code != http.StatusOK {
		t.Fatalf("HTTP login status=%d body=%s", loginResponse.Code, loginResponse.Body.String())
	}
	var httpTokens authTokenResponse
	if err := json.Unmarshal(loginResponse.Body.Bytes(), &httpTokens); err != nil || httpTokens.AccessToken == "" || httpTokens.RefreshToken == "" {
		t.Fatalf("decode HTTP login token response: %v", err)
	}
	deviceList := send(http.MethodGet, "/v1/me/sessions", nil, httpTokens.AccessToken)
	if deviceList.Code != http.StatusOK || !strings.Contains(deviceList.Body.String(), httpTokens.UserID) && !strings.Contains(deviceList.Body.String(), "sessions") {
		t.Fatalf("list sessions status=%d body=%s", deviceList.Code, deviceList.Body.String())
	}
	revokeOther := send(http.MethodDelete, "/v1/me/sessions/"+loggedIn.Session.SessionID, nil, httpTokens.AccessToken)
	if revokeOther.Code != http.StatusOK {
		t.Fatalf("revoke other device status=%d body=%s", revokeOther.Code, revokeOther.Body.String())
	}
	preferencesResponse := send(http.MethodGet, "/v1/me/preferences/music", nil, httpTokens.AccessToken)
	if preferencesResponse.Code != http.StatusOK {
		t.Fatalf("authenticated preferences status=%d body=%s", preferencesResponse.Code, preferencesResponse.Body.String())
	}
	refreshResponse := send(http.MethodPost, "/v1/auth/refresh", map[string]string{
		"refresh_token": httpTokens.RefreshToken, "device_label": "HTTP integration",
	}, "")
	if refreshResponse.Code != http.StatusOK {
		t.Fatalf("HTTP refresh status=%d body=%s", refreshResponse.Code, refreshResponse.Body.String())
	}
	var rotated authTokenResponse
	if err := json.Unmarshal(refreshResponse.Body.Bytes(), &rotated); err != nil || rotated.RefreshToken == "" || rotated.RefreshToken == httpTokens.RefreshToken {
		t.Fatalf("decode rotated token response: %v", err)
	}
	reuseResponse := send(http.MethodPost, "/v1/auth/refresh", map[string]string{
		"refresh_token": httpTokens.RefreshToken,
	}, "")
	if reuseResponse.Code != http.StatusUnauthorized {
		t.Fatalf("reused refresh status=%d body=%s", reuseResponse.Code, reuseResponse.Body.String())
	}
	revokedPreferences := send(http.MethodGet, "/v1/me/preferences/music", nil, rotated.AccessToken)
	if revokedPreferences.Code != http.StatusUnauthorized {
		t.Fatalf("reused-token family access status=%d, want 401", revokedPreferences.Code)
	}
	logoutLogin := send(http.MethodPost, "/v1/auth/login", map[string]string{
		"email": input.Email, "password": input.Password, "device_label": "Logout integration",
	}, "")
	if logoutLogin.Code != http.StatusOK {
		t.Fatalf("login before logout status=%d body=%s", logoutLogin.Code, logoutLogin.Body.String())
	}
	var logoutTokens authTokenResponse
	if err := json.Unmarshal(logoutLogin.Body.Bytes(), &logoutTokens); err != nil {
		t.Fatalf("decode logout login response: %v", err)
	}
	logoutResponse := send(http.MethodPost, "/v1/auth/logout", nil, logoutTokens.AccessToken)
	if logoutResponse.Code != http.StatusOK {
		t.Fatalf("HTTP logout status=%d body=%s", logoutResponse.Code, logoutResponse.Body.String())
	}
	logoutAllLogin := send(http.MethodPost, "/v1/auth/login", map[string]string{
		"email": input.Email, "password": input.Password, "device_label": "Logout all integration",
	}, "")
	if logoutAllLogin.Code != http.StatusOK {
		t.Fatalf("login before logout-all status=%d body=%s", logoutAllLogin.Code, logoutAllLogin.Body.String())
	}
	var logoutAllTokens authTokenResponse
	if err := json.Unmarshal(logoutAllLogin.Body.Bytes(), &logoutAllTokens); err != nil {
		t.Fatalf("decode logout-all login response: %v", err)
	}
	logoutAll := send(http.MethodPost, "/v1/auth/logout-all", nil, logoutAllTokens.AccessToken)
	if logoutAll.Code != http.StatusOK {
		t.Fatalf("logout-all status=%d body=%s", logoutAll.Code, logoutAll.Body.String())
	}
	loggedOutPreferences := send(http.MethodGet, "/v1/me/preferences/music", nil, logoutAllTokens.AccessToken)
	if loggedOutPreferences.Code != http.StatusUnauthorized {
		t.Fatalf("logged-out access status=%d, want 401", loggedOutPreferences.Code)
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
