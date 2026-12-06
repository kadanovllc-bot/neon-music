package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

type fakePreferenceStore struct {
	doc         preferenceDocument
	putErr      error
	gotUser     string
	gotGroup    string
	gotExpected int64
}

func (f *fakePreferenceStore) GetPreference(_ context.Context, userID, group string) (preferenceDocument, error) {
	f.gotUser, f.gotGroup = userID, group
	return f.doc, nil
}

func (f *fakePreferenceStore) PutPreference(_ context.Context, userID, group string, expected int64, values json.RawMessage) (preferenceDocument, error) {
	f.gotUser, f.gotGroup, f.gotExpected = userID, group, expected
	if f.putErr != nil {
		return preferenceDocument{}, f.putErr
	}
	f.doc = preferenceDocument{Revision: expected + 1, Values: values}
	return f.doc, nil
}

func preferenceRequest(method, body string, userID string) *http.Request {
	req := httptest.NewRequest(method, "/v1/me/preferences/music", strings.NewReader(body))
	req.SetPathValue("group", "music")
	if userID != "" {
		req = req.WithContext(withAuthenticatedUser(req.Context(), userID))
	}
	return req
}

func TestPreferenceGetRequiresAuthenticatedUser(t *testing.T) {
	store := &fakePreferenceStore{}
	rec := httptest.NewRecorder()
	preferenceHandler(store).ServeHTTP(rec, preferenceRequest(http.MethodGet, "", ""))
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want 401", rec.Code)
	}
}

func TestPreferenceGetReturnsRevision(t *testing.T) {
	store := &fakePreferenceStore{doc: preferenceDocument{Revision: 7, Values: json.RawMessage(`{"quality":"high"}`)}}
	rec := httptest.NewRecorder()
	preferenceHandler(store).ServeHTTP(rec, preferenceRequest(http.MethodGet, "", "user-123"))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200", rec.Code)
	}
	if got := rec.Header().Get("ETag"); got != "\"7\"" {
		t.Fatalf("ETag = %q, want %q", got, "\"7\"")
	}
	if store.gotUser != "user-123" || store.gotGroup != "music" {
		t.Fatalf("wrong scope: user=%q group=%q", store.gotUser, store.gotGroup)
	}
}

func TestPreferencePutUsesOptimisticRevision(t *testing.T) {
	store := &fakePreferenceStore{doc: preferenceDocument{Revision: 9, Values: json.RawMessage(`{"quality":"lossless"}`)}}
	rec := httptest.NewRecorder()
	preferenceHandler(store).ServeHTTP(rec, preferenceRequest(http.MethodPut, `{"expected_revision":8,"values":{"quality":"lossless"}}`, "user-123"))
	if rec.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", rec.Code, rec.Body.String())
	}
	if store.gotExpected != 8 {
		t.Fatalf("expected revision = %d, want 8", store.gotExpected)
	}
	if got := rec.Header().Get("ETag"); got != "\"9\"" {
		t.Fatalf("ETag = %q, want %q", got, "\"9\"")
	}
}

func TestPreferencePutConflict(t *testing.T) {
	store := &fakePreferenceStore{putErr: errPreferenceConflict}
	rec := httptest.NewRecorder()
	preferenceHandler(store).ServeHTTP(rec, preferenceRequest(http.MethodPut, `{"expected_revision":2,"values":{}}`, "user-123"))
	if rec.Code != http.StatusConflict {
		t.Fatalf("status = %d, want 409", rec.Code)
	}
}

func TestPreferencePutRejectsInvalidPayload(t *testing.T) {
	for _, body := range []string{
		`{"expected_revision":-1,"values":{}}`,
		`{"expected_revision":0,"values":[]}`,
		`{"expected_revision":0,"values":{},"unexpected":true}`,
		`{"expected_revision":0,"values":{}} {}`,
	} {
		store := &fakePreferenceStore{}
		rec := httptest.NewRecorder()
		preferenceHandler(store).ServeHTTP(rec, preferenceRequest(http.MethodPut, body, "user-123"))
		if rec.Code != http.StatusBadRequest {
			t.Errorf("body %s: status = %d, want 400", body, rec.Code)
		}
	}
}

func TestPreferenceStoreConflictSentinel(t *testing.T) {
	if !errors.Is(errPreferenceConflict, errPreferenceConflict) {
		t.Fatal("conflict sentinel must be comparable")
	}
}

func TestPreferenceRoutesRequireConfiguredDependencies(t *testing.T) {
	store := &fakePreferenceStore{doc: preferenceDocument{Revision: 1, Values: json.RawMessage(`{}`)}}
	auth := func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			next.ServeHTTP(w, r.WithContext(withAuthenticatedUser(r.Context(), "route-user")))
		})
	}
	handler := newRouterWithPreferences("test", store, auth)
	req := httptest.NewRequest(http.MethodGet, "/v1/me/preferences/music", nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("configured route status = %d, want 200", rec.Code)
	}

	unconfigured := newRouter("test")
	req = httptest.NewRequest(http.MethodGet, "/v1/me/preferences/music", nil)
	rec = httptest.NewRecorder()
	unconfigured.ServeHTTP(rec, req)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("unconfigured route status = %d, want 404", rec.Code)
	}
}

func TestPreferenceColumnAllowlist(t *testing.T) {
	for group, want := range map[string]string{
		"music":         "music",
		"podcasts":      "podcasts",
		"shorts":        "shorts",
		"chats":         "chats",
		"appearance":    "appearance",
		"accessibility": "accessibility",
	} {
		got, err := preferenceColumn(group)
		if err != nil || got != want {
			t.Errorf("preferenceColumn(%q) = %q, %v; want %q", group, got, err, want)
		}
	}
	for _, group := range []string{"", "users", "music; DROP TABLE users"} {
		if _, err := preferenceColumn(group); err == nil {
			t.Errorf("preferenceColumn(%q) unexpectedly accepted an unknown group", group)
		}
	}
}
