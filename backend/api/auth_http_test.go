package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAuthRoutesAreMountedAndValidateInput(t *testing.T) {
	tokens, err := newAccessTokenManager([]byte("test-secret-with-at-least-32-bytes"))
	if err != nil {
		t.Fatal(err)
	}
	auth := &authHTTP{tokens: tokens}
	handler := newRouterWithAuth("test", nil, auth)

	req := httptest.NewRequest(http.MethodPost, "/v1/auth/register", strings.NewReader(`{"email":}`))
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("register status = %d, want 400; body=%s", rec.Code, rec.Body.String())
	}

	req = httptest.NewRequest(http.MethodPost, "/v1/auth/logout", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("logout without bearer status = %d, want 401", rec.Code)
	}
}

func TestAuthStrictJSONRejectsUnknownAndTrailingFields(t *testing.T) {
	for _, body := range []string{
		`{"email":"user@example.test","extra":true}`,
		`{"email":"user@example.test"} {}`,
		`{"email":`,
	} {
		req := httptest.NewRequest(http.MethodPost, "/", strings.NewReader(body))
		rec := httptest.NewRecorder()
		var input struct {
			Email string `json:"email"`
		}
		if decodeStrictJSON(rec, req, &input, 1024) {
			t.Fatalf("decodeStrictJSON accepted %q", body)
		}
	}
}

func TestAccessTokenMiddlewareRejectsInvalidBearer(t *testing.T) {
	tokens, err := newAccessTokenManager([]byte("test-secret-with-at-least-32-bytes"))
	if err != nil {
		t.Fatal(err)
	}
	auth := &authHTTP{tokens: tokens}
	handler := auth.authenticate(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		t.Fatal("protected handler must not run")
	}))
	req := httptest.NewRequest(http.MethodGet, "/private", nil)
	req.Header.Set("Authorization", "Bearer invalid")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want 401", rec.Code)
	}
}
