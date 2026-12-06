package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestHuaweiPushSenderGetsTokenAndSendsNotification(t *testing.T) {
	var tokenCalls, pushCalls int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/oauth2/v3/token":
			tokenCalls++
			if r.Method != http.MethodPost {
				t.Fatalf("oauth method=%s", r.Method)
			}
			if err := r.ParseForm(); err != nil {
				t.Fatal(err)
			}
			if r.Form.Get("client_id") != "client-id" || r.Form.Get("client_secret") != "secret" {
				t.Fatal("oauth credentials missing")
			}
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"access_token":"access-token","expires_in":3600}`))
		case "/v1/app-id/messages:send":
			pushCalls++
			if r.Header.Get("Authorization") != "Bearer access-token" {
				t.Fatal("missing bearer token")
			}
			var payload struct {
				ValidateOnly bool `json:"validate_only"`
				Message      struct {
					Notification map[string]string `json:"notification"`
					Token        []string          `json:"token"`
				} `json:"message"`
			}
			if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
				t.Fatal(err)
			}
			if payload.ValidateOnly || payload.Message.Notification["title"] != "Эфир" || len(payload.Message.Token) != (3-pushCalls) {
				t.Fatalf("unexpected push payload: %+v", payload)
			}
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"code":"80000000","msg":"success"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	sender := newHuaweiPushSender(huaweiPushConfig{AppID: "app-id", ClientID: "client-id", ClientSecret: "secret"})
	sender.oauthURL = server.URL + "/oauth2/v3/token"
	sender.pushURL = server.URL
	if err := sender.Send(context.Background(), []string{"token-1", "token-2"}, "Эфир", "Новое сообщение"); err != nil {
		t.Fatal(err)
	}
	if err := sender.Send(context.Background(), []string{"token-1"}, "Эфир", "Новое сообщение"); err != nil {
		t.Fatal(err)
	}
	if tokenCalls != 1 || pushCalls != 2 {
		t.Fatalf("oauth calls=%d push calls=%d", tokenCalls, pushCalls)
	}
}
func TestHuaweiPushSenderRejectsUnconfiguredOrFailedProvider(t *testing.T) {
	sender := newHuaweiPushSender(huaweiPushConfig{})
	if err := sender.Send(context.Background(), []string{"token"}, "Эфир", "Новое сообщение"); err == nil {
		t.Fatal("expected missing config error")
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.Contains(r.URL.Path, "oauth2") {
			_, _ = w.Write([]byte(`{"access_token":"x","expires_in":3600}`))
			return
		}
		_, _ = w.Write([]byte(`{"code":"80300002","msg":"permission denied"}`))
	}))
	defer server.Close()
	sender = newHuaweiPushSender(huaweiPushConfig{AppID: "app", ClientID: "id", ClientSecret: "secret"})
	sender.oauthURL = server.URL + "/oauth2/v3/token"
	sender.pushURL = server.URL
	if err := sender.Send(context.Background(), []string{"token"}, "Эфир", "Новое сообщение"); err == nil {
		t.Fatal("expected provider rejection")
	}
}

type fakeNotificationStore struct {
	delivered, retried int
	retryError         string
}

func (f *fakeNotificationStore) ClaimPending(context.Context, string, int, time.Time) ([]notificationJob, error) {
	return nil, nil
}
func (f *fakeNotificationStore) MarkDelivered(context.Context, string, string, time.Time) error {
	f.delivered++
	return nil
}
func (f *fakeNotificationStore) Retry(_ context.Context, _, _ string, _ time.Time, lastError string, _ int) error {
	f.retried++
	f.retryError = lastError
	return nil
}
func (f *fakeNotificationStore) ReleaseExpiredLeases(context.Context, time.Time, time.Duration) (int64, error) {
	return 0, nil
}

type fakePushTokens struct {
	tokens  map[string][]string
	err     error
	revoked []string
}

func (f *fakePushTokens) PushTokensForUser(context.Context, string) (map[string][]string, error) {
	return f.tokens, f.err
}
func (f *fakePushTokens) RevokePushToken(_ context.Context, provider, token string) error {
	f.revoked = append(f.revoked, provider+":"+token)
	return nil
}

type fakePushSender struct {
	err   error
	calls int
}

func (f *fakePushSender) Send(context.Context, []string, string, string) error {
	f.calls++
	return f.err
}
func TestProcessNotificationWithoutTokensCompletesQueueItem(t *testing.T) {
	store := &fakeNotificationStore{}
	sender := &fakePushSender{}
	processNotificationJob(context.Background(), store, &fakePushTokens{}, pushSenderRegistry{"hms": sender}, "worker", notificationJob{ID: "event-1", RecipientUserID: "user-1"})
	if store.delivered != 1 || store.retried != 0 || sender.calls != 0 {
		t.Fatalf("store=%+v sender=%+v", store, sender)
	}
}
func TestProcessNotificationRetriesProviderFailure(t *testing.T) {
	store := &fakeNotificationStore{}
	sender := &fakePushSender{err: errors.New("temporary provider failure")}
	processNotificationJob(context.Background(), store, &fakePushTokens{tokens: map[string][]string{"hms": {"hms-token"}}}, pushSenderRegistry{"hms": sender}, "worker", notificationJob{ID: "event-2", RecipientUserID: "user-2"})
	if store.delivered != 0 || store.retried != 1 || sender.calls != 1 || store.retryError == "" {
		t.Fatalf("store=%+v sender=%+v", store, sender)
	}
}

func TestPushSenderRegistryRoutesByProvider(t *testing.T) {
	hms := &fakePushSender{}
	registry := pushSenderRegistry{"hms": hms}
	if err := registry.SendToUser(context.Background(), map[string][]string{"hms": {"hms-token"}}, "Эфир", "Новое сообщение"); err != nil {
		t.Fatal(err)
	}
	if hms.calls != 1 {
		t.Fatalf("HMS sender calls = %d, want 1", hms.calls)
	}
	if err := registry.SendToUser(context.Background(), map[string][]string{"fcm": {"fcm-token"}}, "Эфир", "Новое сообщение"); err == nil {
		t.Fatal("expected an error for an unconfigured provider")
	}
}

type invalidTokenSender struct {
	provider string
	calls    int
}

func (s *invalidTokenSender) Send(_ context.Context, tokens []string, _, _ string) error {
	s.calls++
	if len(tokens) > 0 {
		return &pushTokenInvalidError{Provider: s.provider, Token: tokens[0]}
	}
	return nil
}
func TestPushDeliveryRevokesExpiredProviderToken(t *testing.T) {
	tokens := &fakePushTokens{tokens: map[string][]string{"fcm": {"expired-fcm-token"}}}
	sender := &invalidTokenSender{provider: "fcm"}
	err := (pushSenderRegistry{"fcm": sender}).SendToUser(context.Background(), tokens.tokens, "Эфир", "Новое сообщение", func(provider, token string) error {
		return tokens.RevokePushToken(context.Background(), provider, token)
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(tokens.revoked) != 1 || tokens.revoked[0] != "fcm:expired-fcm-token" {
		t.Fatalf("invalid token was not revoked: %+v", tokens.revoked)
	}
	if sender.calls != 1 {
		t.Fatalf("sender calls=%d", sender.calls)
	}
}

func TestPushRegistryRejectsUnimplementedWebPushProvider(t *testing.T) {
	err := (pushSenderRegistry{}).SendToUser(context.Background(), map[string][]string{"webpush": {"web-token"}}, "Эфир", "Новое сообщение")
	if err == nil {
		t.Fatal("expected unsupported web push provider to be rejected")
	}
}
