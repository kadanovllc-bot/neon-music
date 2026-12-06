package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"
)

type authHTTP struct {
	accounts *postgresAccountStore
	sessions *postgresSessionStore
	tokens   *accessTokenManager
}

type authTokenResponse struct {
	TokenType         string    `json:"token_type"`
	AccessToken       string    `json:"access_token"`
	AccessExpiresIn   int64     `json:"access_expires_in"`
	RefreshToken      string    `json:"refresh_token"`
	RefreshExpiresAt  time.Time `json:"refresh_expires_at"`
	UserID            string    `json:"user_id"`
}

func (a *authHTTP) routes(mux *http.ServeMux) {
	mux.HandleFunc("POST /v1/auth/register", a.register)
	mux.HandleFunc("POST /v1/auth/login", a.login)
	mux.HandleFunc("POST /v1/auth/refresh", a.refresh)
	mux.Handle("POST /v1/auth/logout", a.authenticate(http.HandlerFunc(a.logout)))
}

func (a *authHTTP) register(w http.ResponseWriter, r *http.Request) {
	var input struct {
		Email       string `json:"email"`
		Username    string `json:"username"`
		DisplayName string `json:"display_name"`
		Password    string `json:"password"`
		DeviceLabel string `json:"device_label"`
	}
	if !decodeStrictJSON(w, r, &input, 16<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	created, err := a.accounts.Register(r.Context(), accountRegistration{
		Email: input.Email, Username: input.Username, DisplayName: input.DisplayName,
		Password: input.Password, DeviceLabel: input.DeviceLabel,
	}, time.Now().UTC())
	switch {
	case errors.Is(err, errAccountRegistrationInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_registration")
		return
	case errors.Is(err, errAccountConflict):
		a.writeError(w, r, http.StatusConflict, "account_unavailable")
		return
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	a.writeSession(w, r, created.UserID, created.Session.SessionID, created.Session.RefreshToken, created.Session.ExpiresAt, http.StatusCreated)
}

func (a *authHTTP) login(w http.ResponseWriter, r *http.Request) {
	var input struct {
		Email       string `json:"email"`
		Password    string `json:"password"`
		DeviceLabel string `json:"device_label"`
	}
	if !decodeStrictJSON(w, r, &input, 16<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	result, err := a.accounts.Authenticate(r.Context(), input.Email, input.Password, input.DeviceLabel, time.Now().UTC())
	if errors.Is(err, errInvalidCredentials) {
		a.writeError(w, r, http.StatusUnauthorized, "invalid_credentials")
		return
	}
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	a.writeSession(w, r, result.UserID, result.Session.SessionID, result.Session.RefreshToken, result.Session.ExpiresAt, http.StatusOK)
}

func (a *authHTTP) refresh(w http.ResponseWriter, r *http.Request) {
	var input struct {
		RefreshToken string `json:"refresh_token"`
		DeviceLabel  string `json:"device_label"`
	}
	if !decodeStrictJSON(w, r, &input, 8<<10) || strings.TrimSpace(input.RefreshToken) == "" {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	result, err := a.sessions.RotateRefreshToken(r.Context(), input.RefreshToken, input.DeviceLabel, time.Now().UTC())
	if errors.Is(err, errRefreshSessionInvalid) || errors.Is(err, errRefreshTokenReuse) {
		a.writeError(w, r, http.StatusUnauthorized, "invalid_refresh_token")
		return
	}
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	a.writeSession(w, r, result.UserID, result.SessionID, result.RefreshToken, result.ExpiresAt, http.StatusOK)
}

func (a *authHTTP) logout(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	if err := a.sessions.RevokeSession(r.Context(), claims.Subject, claims.SessionID, "logout", time.Now().UTC()); err != nil {
		if errors.Is(err, errRefreshSessionInvalid) {
			a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
			return
		}
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "logged_out"})
}

func (a *authHTTP) authenticate(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		header := strings.TrimSpace(r.Header.Get("Authorization"))
		if !strings.HasPrefix(header, "Bearer ") {
			a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
			return
		}
		claims, err := a.tokens.Verify(strings.TrimSpace(strings.TrimPrefix(header, "Bearer ")), time.Now().UTC())
		if err != nil {
			a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
			return
		}
		active, err := a.sessions.IsSessionActive(r.Context(), claims.Subject, claims.SessionID, time.Now().UTC())
		if err != nil {
			a.writeError(w, r, http.StatusInternalServerError, "internal_error")
			return
		}
		if !active {
			a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
			return
		}
		ctx := context.WithValue(r.Context(), accessClaimsKey{}, claims)
		ctx = withAuthenticatedUser(ctx, claims.Subject)
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

type accessClaimsKey struct{}

func accessClaimsFromContext(ctx context.Context) (accessTokenClaims, bool) {
	claims, ok := ctx.Value(accessClaimsKey{}).(accessTokenClaims)
	return claims, ok
}

func (a *authHTTP) writeSession(w http.ResponseWriter, r *http.Request, userID, sessionID, refreshToken string, refreshExpiry time.Time, status int) {
	access, err := a.tokens.Issue(userID, sessionID, time.Now().UTC())
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, status, authTokenResponse{
		TokenType: "Bearer", AccessToken: access,
		AccessExpiresIn: int64(accessTokenLifetime / time.Second),
		RefreshToken: refreshToken, RefreshExpiresAt: refreshExpiry, UserID: userID,
	})
}

func (a *authHTTP) writeError(w http.ResponseWriter, r *http.Request, status int, code string) {
	writeJSON(w, status, errorResponse{Error: code, RequestID: requestIDFromContext(r.Context())})
}

func decodeStrictJSON(w http.ResponseWriter, r *http.Request, target any, maxBytes int64) bool {
	if r.Body == nil {
		return false
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBytes))
	if err != nil || len(bytes.TrimSpace(body)) == 0 {
		return false
	}
	decoder := json.NewDecoder(bytes.NewReader(body))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(target); err != nil {
		return false
	}
	var extra any
	return decoder.Decode(&extra) == io.EOF
}
