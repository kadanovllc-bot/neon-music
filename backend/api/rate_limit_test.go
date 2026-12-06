package main

import (
	"net/http"
	"net/http/httptest"
	"strconv"
	"testing"
	"time"
)

func TestFixedWindowLimiter(t *testing.T) {
	limiter := newFixedWindowLimiter(10)
	now := time.Unix(1_800_000_000, 0)
	for i := 0; i < 5; i++ {
		if !limiter.allow("login|127.0.0.1", now, 5, time.Minute) {
			t.Fatalf("request %d unexpectedly rejected", i+1)
		}
	}
	if limiter.allow("login|127.0.0.1", now, 5, time.Minute) {
		t.Fatal("sixth request should be rate limited")
	}
	if !limiter.allow("login|127.0.0.2", now, 5, time.Minute) {
		t.Fatal("different client should have independent limit")
	}
	if !limiter.allow("login|127.0.0.1", now.Add(time.Minute), 5, time.Minute) {
		t.Fatal("request after window should be allowed")
	}
}

func TestRateLimitMiddlewareReturns429(t *testing.T) {
	limiter := newFixedWindowLimiter(10)
	handler := limiter.middleware("login", 1, time.Minute,
		func(w http.ResponseWriter, r *http.Request, status int, code string) {
			writeJSON(w, status, map[string]string{"error": code})
		},
		http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusNoContent) }),
	)
	for i, want := range []int{http.StatusNoContent, http.StatusTooManyRequests} {
		req := httptest.NewRequest(http.MethodPost, "/v1/auth/login", nil)
		req.RemoteAddr = "192.0.2.1:1234"
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		if rec.Code != want {
			t.Fatalf("request %d status=%d want=%d", i+1, rec.Code, want)
		}
	}
}

func TestLimiterCleanupRespectsEachRoutesWindow(t *testing.T) {
	limiter := newFixedWindowLimiter(1000)
	start := time.Unix(1_800_000_000, 0)
	for i := 0; i < 3; i++ {
		if !limiter.allow("register|127.0.0.1", start, 3, time.Hour) {
			t.Fatal("registration request unexpectedly rejected")
		}
	}
	// Trigger periodic cleanup with a shorter route window. The registration
	// bucket must retain its own one-hour lifetime.
	for i := 0; i < 128; i++ {
		key := "login|" + strconv.Itoa(i)
		if !limiter.allow(key, start.Add(2*time.Minute), 5, time.Minute) {
			t.Fatalf("independent login key %d unexpectedly rejected", i)
		}
	}
	if limiter.allow("register|127.0.0.1", start.Add(2*time.Minute), 3, time.Hour) {
		t.Fatal("hourly registration bucket was incorrectly cleared by minute cleanup")
	}
}
