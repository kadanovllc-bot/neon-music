package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"
)

type authHTTP struct {
	accounts  *postgresAccountStore
	sessions  *postgresSessionStore
	tokens    *accessTokenManager
	profiles  profileStore
	chats     chatStore
	devices   deviceStore
	limiter   *fixedWindowLimiter
	eventHub  *chatEventHub
	eventOnce sync.Once
}

type authTokenResponse struct {
	TokenType        string    `json:"token_type"`
	AccessToken      string    `json:"access_token"`
	AccessExpiresIn  int64     `json:"access_expires_in"`
	RefreshToken     string    `json:"refresh_token"`
	RefreshExpiresAt time.Time `json:"refresh_expires_at"`
	UserID           string    `json:"user_id"`
}

func (a *authHTTP) routes(mux *http.ServeMux) {
	if a.limiter == nil {
		a.limiter = newFixedWindowLimiter(20000)
	}
	mux.Handle("POST /v1/auth/register", a.limiter.middleware("register", 3, time.Hour, a.writeError, http.HandlerFunc(a.register)))
	mux.Handle("POST /v1/auth/login", a.limiter.middleware("login", 5, time.Minute, a.writeError, http.HandlerFunc(a.login)))
	mux.Handle("POST /v1/auth/refresh", a.limiter.middleware("refresh", 30, time.Minute, a.writeError, http.HandlerFunc(a.refresh)))
	protected := a.authenticate
	mux.Handle("POST /v1/auth/logout", protected(http.HandlerFunc(a.logout)))
	mux.Handle("POST /v1/auth/logout-all", protected(http.HandlerFunc(a.logoutAll)))
	mux.Handle("GET /v1/me/sessions", protected(http.HandlerFunc(a.listSessions)))
	if a.devices != nil {
		mux.Handle("GET /v1/me/devices", protected(http.HandlerFunc(a.listDevices)))
		mux.Handle("POST /v1/me/devices", a.limiter.middleware("device-register", 20, time.Hour, a.writeError, protected(http.HandlerFunc(a.registerDevice))))
		mux.Handle("DELETE /v1/me/devices/{id}", a.limiter.middleware("device-revoke", 30, time.Minute, a.writeError, protected(http.HandlerFunc(a.revokeDevice))))
	}
	if a.chats != nil {
		mux.Handle("POST /v1/chats/direct", a.limiter.middleware("chat-create", 20, time.Minute, a.writeError, protected(http.HandlerFunc(a.createDirectChat))))
		mux.Handle("POST /v1/chats/groups", a.limiter.middleware("group-create", 10, time.Minute, a.writeError, protected(http.HandlerFunc(a.createGroupChat))))
		mux.Handle("GET /v1/chats", protected(http.HandlerFunc(a.listChats)))
		mux.Handle("GET /v1/events", protected(http.HandlerFunc(a.streamChatEvents)))
		mux.Handle("GET /v1/chats/{id}/messages", protected(http.HandlerFunc(a.listChatMessages)))
		mux.Handle("POST /v1/chats/{id}/messages", a.limiter.middleware("chat-send", 60, time.Minute, a.writeError, protected(http.HandlerFunc(a.sendChatMessage))))
		mux.Handle("POST /v1/chats/{id}/read", protected(http.HandlerFunc(a.markChatRead)))
		mux.Handle("PUT /v1/chats/{id}/messages/{messageId}/reactions", a.limiter.middleware("chat-reaction", 120, time.Minute, a.writeError, protected(http.HandlerFunc(a.setChatReaction))))
		mux.Handle("DELETE /v1/chats/{id}/messages/{messageId}/reactions", a.limiter.middleware("chat-reaction", 120, time.Minute, a.writeError, protected(http.HandlerFunc(a.setChatReaction))))
		mux.Handle("PATCH /v1/chats/{id}/messages/{messageId}", a.limiter.middleware("chat-edit", 60, time.Minute, a.writeError, protected(http.HandlerFunc(a.editChatMessage))))
		mux.Handle("DELETE /v1/chats/{id}/messages/{messageId}", a.limiter.middleware("chat-delete", 60, time.Minute, a.writeError, protected(http.HandlerFunc(a.deleteChatMessage))))
	}
	if a.profiles != nil {
		mux.Handle("GET /v1/me/profile", protected(http.HandlerFunc(a.getProfile)))
		mux.Handle("PUT /v1/me/profile", protected(http.HandlerFunc(a.putProfile)))
	}
	mux.Handle("DELETE /v1/me/sessions/{id}", protected(http.HandlerFunc(a.revokeSession)))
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

func (a *authHTTP) logoutAll(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	count, err := a.sessions.RevokeAllSessions(r.Context(), claims.Subject, "security_reset", time.Now().UTC())
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"status": "logged_out_all", "revoked_sessions": count})
}

func (a *authHTTP) listSessions(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	items, err := a.sessions.ListActiveSessions(r.Context(), claims.Subject, claims.SessionID, time.Now().UTC())
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"sessions": items})
}

func (a *authHTTP) revokeSession(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	sessionID := strings.TrimSpace(r.PathValue("id"))
	if sessionID == "" || sessionID == claims.SessionID {
		a.writeError(w, r, http.StatusBadRequest, "invalid_session")
		return
	}
	if err := a.sessions.RevokeSession(r.Context(), claims.Subject, sessionID, "logout", time.Now().UTC()); err != nil {
		if errors.Is(err, errRefreshSessionInvalid) {
			a.writeError(w, r, http.StatusNotFound, "session_not_found")
			return
		}
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "session_revoked"})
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
		RefreshToken:    refreshToken, RefreshExpiresAt: refreshExpiry, UserID: userID,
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

// fixedWindowLimiter bounds unauthenticated auth traffic per remote IP.
// It intentionally ignores forwarded headers unless a trusted proxy layer
// is explicitly configured in front of this service.
type fixedWindowLimiter struct {
	mu         sync.Mutex
	entries    map[string]rateWindow
	maxEntries int
	operations uint64
}
type rateWindow struct {
	started time.Time
	count   int
	window  time.Duration
}

func newFixedWindowLimiter(maxEntries int) *fixedWindowLimiter {
	if maxEntries < 1 {
		maxEntries = 1
	}
	return &fixedWindowLimiter{entries: make(map[string]rateWindow), maxEntries: maxEntries}
}

func (l *fixedWindowLimiter) allow(key string, now time.Time, limit int, window time.Duration) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.operations++
	if l.operations%128 == 0 {
		for k, entry := range l.entries {
			if now.Sub(entry.started) >= entry.window {
				delete(l.entries, k)
			}
		}
	}
	entry, exists := l.entries[key]
	if !exists {
		if len(l.entries) >= l.maxEntries {
			return false
		}
		l.entries[key] = rateWindow{started: now, count: 1, window: window}
		return true
	}
	if now.Sub(entry.started) >= window || now.Before(entry.started) {
		l.entries[key] = rateWindow{started: now, count: 1}
		return true
	}
	if entry.count >= limit {
		return false
	}
	entry.count++
	l.entries[key] = entry
	return true
}

func (l *fixedWindowLimiter) middleware(route string, limit int, window time.Duration,
	writeError func(http.ResponseWriter, *http.Request, int, string), next http.Handler,
) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		host := r.RemoteAddr
		if parsed, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
			host = parsed
		}
		if !l.allow(route+"|"+host, time.Now().UTC(), limit, window) {
			w.Header().Set("Retry-After", strconv.FormatInt(int64(window.Seconds()), 10))
			writeError(w, r, http.StatusTooManyRequests, "rate_limited")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (a *authHTTP) getProfile(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	profile, err := a.profiles.GetProfile(r.Context(), claims.Subject)
	if errors.Is(err, errProfileNotFound) {
		a.writeError(w, r, http.StatusNotFound, "profile_not_found")
		return
	}
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, profile)
}
func (a *authHTTP) putProfile(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	var input struct {
		Username             string `json:"username"`
		DisplayName          string `json:"display_name"`
		Bio                  string `json:"bio"`
		WebsiteURL           string `json:"website_url"`
		ProfileVisibility    string `json:"profile_visibility"`
		SearchableByUsername bool   `json:"searchable_by_username"`
	}
	if !decodeStrictJSON(w, r, &input, 8<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	normalized, validationErr := validateProfileInput(profileInput{Username: input.Username, DisplayName: input.DisplayName, Bio: input.Bio, WebsiteURL: input.WebsiteURL})
	if validationErr != nil {
		a.writeError(w, r, http.StatusBadRequest, "invalid_profile")
		return
	}
	updated, err := a.profiles.UpdateProfile(r.Context(), claims.Subject, userProfile{Username: normalized.Username, DisplayName: normalized.DisplayName, Bio: normalized.Bio, WebsiteURL: normalized.WebsiteURL, ProfileVisibility: input.ProfileVisibility, SearchableByUsername: input.SearchableByUsername}, time.Now().UTC())
	switch {
	case errors.Is(err, errProfileInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_profile")
	case errors.Is(err, errProfileNotFound):
		a.writeError(w, r, http.StatusNotFound, "profile_not_found")
	case errors.Is(err, errAccountConflict):
		a.writeError(w, r, http.StatusConflict, "username_unavailable")
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
	default:
		writeJSON(w, http.StatusOK, updated)
	}
}

func isUUIDString(value string) bool {
	value = strings.TrimSpace(value)
	if len(value) != 36 {
		return false
	}
	for i, c := range value {
		if i == 8 || i == 13 || i == 18 || i == 23 {
			if c != '-' {
				return false
			}
			continue
		}
		if !strings.ContainsRune("0123456789abcdefABCDEF", c) {
			return false
		}
	}
	return true
}
func (a *authHTTP) createDirectChat(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	var input struct {
		Recipient string `json:"recipient"`
	}
	if !decodeStrictJSON(w, r, &input, 4<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	input.Recipient = strings.TrimSpace(input.Recipient)
	if input.Recipient == "" || (!isUUIDString(input.Recipient) && !profileUsernamePattern.MatchString(strings.ToLower(input.Recipient))) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	id, err := a.chats.CreateDirect(r.Context(), claims.Subject, input.Recipient)
	switch {
	case errors.Is(err, errChatInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_chat")
	case errors.Is(err, errChatNotFound):
		a.writeError(w, r, http.StatusNotFound, "user_not_found")
	case errors.Is(err, errChatBlocked):
		a.writeError(w, r, http.StatusForbidden, "chat_not_allowed")
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
	default:
		writeJSON(w, http.StatusOK, map[string]string{"conversation_id": id})
	}
}
func (a *authHTTP) listChats(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	items, err := a.chats.ListChats(r.Context(), claims.Subject)
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"chats": items})
}
func (a *authHTTP) listChatMessages(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	id := r.PathValue("id")
	if !isUUIDString(id) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_chat")
		return
	}
	limit := 50
	if raw := r.URL.Query().Get("limit"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil {
			a.writeError(w, r, http.StatusBadRequest, "invalid_request")
			return
		}
		limit = n
	}
	before := r.URL.Query().Get("before")
	if before != "" {
		if _, err := time.Parse(time.RFC3339Nano, before); err != nil {
			a.writeError(w, r, http.StatusBadRequest, "invalid_cursor")
			return
		}
	}
	items, err := a.chats.ListMessages(r.Context(), claims.Subject, id, before, limit)
	if errors.Is(err, errChatNotFound) {
		a.writeError(w, r, http.StatusNotFound, "chat_not_found")
		return
	}
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"messages": items})
}
func (a *authHTTP) sendChatMessage(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	id := r.PathValue("id")
	if !isUUIDString(id) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_chat")
		return
	}
	var input struct {
		ClientMessageID  string `json:"client_message_id"`
		Body             string `json:"body"`
		ReplyToMessageID string `json:"reply_to_message_id"`
	}
	if !decodeStrictJSON(w, r, &input, 16<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	msg, err := a.chats.SendMessage(r.Context(), claims.Subject, id, input.ClientMessageID, input.Body, input.ReplyToMessageID, time.Now().UTC())
	switch {
	case errors.Is(err, errChatInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_message")
	case errors.Is(err, errChatNotFound):
		a.writeError(w, r, http.StatusNotFound, "chat_not_found")
	case errors.Is(err, errChatBlocked):
		a.writeError(w, r, http.StatusForbidden, "chat_not_allowed")
	case errors.Is(err, errChatIdempotencyConflict):
		a.writeError(w, r, http.StatusConflict, "message_id_conflict")
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
	default:
		a.publishChatEvent(r.Context(), id, chatLiveEvent{Type: "chat.message", ConversationID: id, Message: msg})
		writeJSON(w, http.StatusCreated, msg)
	}
}
func (a *authHTTP) markChatRead(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	id := r.PathValue("id")
	if !isUUIDString(id) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_chat")
		return
	}
	err := a.chats.MarkRead(r.Context(), claims.Subject, id, time.Now().UTC())
	if errors.Is(err, errChatNotFound) {
		a.writeError(w, r, http.StatusNotFound, "chat_not_found")
		return
	}
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	a.publishChatEvent(r.Context(), id, chatLiveEvent{Type: "chat.read", ConversationID: id})
	writeJSON(w, http.StatusOK, map[string]string{"status": "read"})
}

func (a *authHTTP) listDevices(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	items, err := a.devices.ListDevices(r.Context(), claims.Subject)
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"devices": items})
}
func (a *authHTTP) registerDevice(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	var input struct {
		DeviceLabel  string `json:"device_label"`
		Platform     string `json:"platform"`
		PushToken    string `json:"push_token"`
		PushProvider string `json:"push_provider"`
		AppVersion   string `json:"app_version"`
	}
	if !decodeStrictJSON(w, r, &input, 8<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	device, err := a.devices.RegisterDevice(r.Context(), claims.Subject, deviceRegistration{DeviceLabel: input.DeviceLabel, Platform: input.Platform, PushToken: input.PushToken, PushProvider: input.PushProvider, AppVersion: input.AppVersion}, time.Now().UTC())
	if errors.Is(err, errDeviceInvalid) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_device")
		return
	}
	if err != nil && !errors.Is(err, errDeviceInvalid) {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	if err == nil {
		writeJSON(w, http.StatusOK, device)
	}
}
func (a *authHTTP) revokeDevice(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	id := r.PathValue("id")
	if !isUUIDString(id) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_device")
		return
	}
	err := a.devices.RevokeDevice(r.Context(), claims.Subject, id, time.Now().UTC())
	if errors.Is(err, errDeviceNotFound) {
		a.writeError(w, r, http.StatusNotFound, "device_not_found")
		return
	}
	if err != nil {
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"status": "device_revoked"})
}

func (a *authHTTP) createGroupChat(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	var input struct {
		Title   string   `json:"title"`
		Members []string `json:"members"`
	}
	if !decodeStrictJSON(w, r, &input, 16<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	input.Title = strings.TrimSpace(input.Title)
	if input.Title == "" || len(input.Title) > 120 || len(input.Members) < 1 || len(input.Members) > 99 {
		a.writeError(w, r, http.StatusBadRequest, "invalid_group")
		return
	}
	id, err := a.chats.CreateGroup(r.Context(), claims.Subject, input.Title, input.Members)
	switch {
	case errors.Is(err, errChatInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_group")
	case errors.Is(err, errChatNotFound):
		a.writeError(w, r, http.StatusNotFound, "member_not_found")
	case errors.Is(err, errChatBlocked):
		a.writeError(w, r, http.StatusForbidden, "group_member_blocked")
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
	default:
		writeJSON(w, http.StatusCreated, map[string]string{"conversation_id": id})
	}
}

func (a *authHTTP) setChatReaction(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	conversationID, messageID := r.PathValue("id"), r.PathValue("messageId")
	if !isUUIDString(conversationID) || !isUUIDString(messageID) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_message")
		return
	}
	var input struct {
		Reaction string `json:"reaction"`
	}
	if r.Method == http.MethodPut && !decodeStrictJSON(w, r, &input, 1<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	if r.Method == http.MethodPut && !validChatReaction(input.Reaction) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_reaction")
		return
	}
	enabled := r.Method == http.MethodPut
	reaction := input.Reaction
	if !enabled {
		reaction = strings.TrimSpace(r.URL.Query().Get("reaction"))
	}
	if !validChatReaction(reaction) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_reaction")
		return
	}
	err := a.chats.SetReaction(r.Context(), claims.Subject, conversationID, messageID, reaction, enabled)
	switch {
	case errors.Is(err, errChatInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_reaction")
	case errors.Is(err, errChatNotFound):
		a.writeError(w, r, http.StatusNotFound, "message_not_found")
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
	default:
		status := "removed"
		if enabled {
			status = "added"
		}
		a.publishChatEvent(r.Context(), conversationID, chatLiveEvent{Type: "chat.reaction", ConversationID: conversationID})
		writeJSON(w, http.StatusOK, map[string]string{"status": status, "reaction": reaction})
	}
}

func (a *authHTTP) editChatMessage(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	var input struct {
		Body string `json:"body"`
	}
	if !decodeStrictJSON(w, r, &input, 12<<10) {
		a.writeError(w, r, http.StatusBadRequest, "invalid_request")
		return
	}
	err := a.chats.EditMessage(r.Context(), claims.Subject, r.PathValue("id"), r.PathValue("messageId"), input.Body, time.Now().UTC())
	switch {
	case errors.Is(err, errChatInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_message")
	case errors.Is(err, errChatNotFound):
		a.writeError(w, r, http.StatusNotFound, "message_not_found")
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
	default:
		a.publishChatEvent(r.Context(), r.PathValue("id"), chatLiveEvent{Type: "chat.message.edited", ConversationID: r.PathValue("id")})
		writeJSON(w, http.StatusOK, map[string]string{"status": "edited"})
	}
}
func (a *authHTTP) deleteChatMessage(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	err := a.chats.DeleteMessage(r.Context(), claims.Subject, r.PathValue("id"), r.PathValue("messageId"), time.Now().UTC())
	switch {
	case errors.Is(err, errChatInvalid):
		a.writeError(w, r, http.StatusBadRequest, "invalid_message")
	case errors.Is(err, errChatNotFound):
		a.writeError(w, r, http.StatusNotFound, "message_not_found")
	case err != nil:
		a.writeError(w, r, http.StatusInternalServerError, "internal_error")
	default:
		a.publishChatEvent(r.Context(), r.PathValue("id"), chatLiveEvent{Type: "chat.message.deleted", ConversationID: r.PathValue("id")})
		writeJSON(w, http.StatusOK, map[string]string{"status": "deleted"})
	}
}

func (a *authHTTP) publishChatEvent(ctx context.Context, conversationID string, event chatLiveEvent) {
	if a.chats == nil {
		return
	}
	members, err := a.chats.ListMemberIDs(ctx, conversationID)
	if err != nil {
		return
	}
	a.events().publish(members, event)
}

type chatLiveEvent struct {
	Type           string      `json:"type"`
	ConversationID string      `json:"conversation_id"`
	Message        chatMessage `json:"message"`
}

type chatEventHub struct {
	mu          sync.Mutex
	subscribers map[string]map[chan chatLiveEvent]struct{}
}

func newChatEventHub() *chatEventHub {
	return &chatEventHub{subscribers: make(map[string]map[chan chatLiveEvent]struct{})}
}

func (h *chatEventHub) subscribe(userID string) (chan chatLiveEvent, func()) {
	ch := make(chan chatLiveEvent, 16)
	h.mu.Lock()
	if h.subscribers[userID] == nil {
		h.subscribers[userID] = make(map[chan chatLiveEvent]struct{})
	}
	h.subscribers[userID][ch] = struct{}{}
	h.mu.Unlock()
	var once sync.Once
	cancel := func() {
		once.Do(func() {
			h.mu.Lock()
			delete(h.subscribers[userID], ch)
			if len(h.subscribers[userID]) == 0 {
				delete(h.subscribers, userID)
			}
			close(ch)
			h.mu.Unlock()
		})
	}
	return ch, cancel
}

func (h *chatEventHub) publish(userIDs []string, event chatLiveEvent) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, userID := range userIDs {
		for ch := range h.subscribers[userID] {
			select {
			case ch <- event:
			default:
				select {
				case <-ch:
				default:
				}
				select {
				case ch <- event:
				default:
				}
			}
		}
	}
}

func (a *authHTTP) events() *chatEventHub {
	a.eventOnce.Do(func() {
		if a.eventHub == nil {
			a.eventHub = newChatEventHub()
		}
	})
	return a.eventHub
}

func (a *authHTTP) streamChatEvents(w http.ResponseWriter, r *http.Request) {
	claims, ok := accessClaimsFromContext(r.Context())
	if !ok {
		a.writeError(w, r, http.StatusUnauthorized, "unauthorized")
		return
	}
	flusher, ok := w.(http.Flusher)
	if !ok {
		a.writeError(w, r, http.StatusInternalServerError, "stream_unsupported")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache, no-transform")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	ch, cancel := a.events().subscribe(claims.Subject)
	defer cancel()
	_, _ = w.Write([]byte("retry: 3000\n\n"))
	flusher.Flush()
	heartbeat := time.NewTicker(20 * time.Second)
	defer heartbeat.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case event, open := <-ch:
			if !open {
				return
			}
			payload, err := json.Marshal(event)
			if err != nil {
				continue
			}
			if _, err := w.Write([]byte("event: " + event.Type + "\ndata: " + string(payload) + "\n\n")); err != nil {
				return
			}
			flusher.Flush()
		case <-heartbeat.C:
			if _, err := w.Write([]byte(": keep-alive\n\n")); err != nil {
				return
			}
			flusher.Flush()
		}
	}
}
