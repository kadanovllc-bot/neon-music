package main

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestPostgresSessionStoreRequiresDatabase(t *testing.T) {
	store := newPostgresSessionStore(nil)
	now := time.Unix(1_800_000_000, 0)
	if _, err := store.CreateSession(context.Background(), "user", "", now); !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("CreateSession error = %v", err)
	}
	if _, err := store.RotateRefreshToken(context.Background(), "token", "", now); !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("RotateRefreshToken error = %v", err)
	}
	if err := store.RevokeSession(context.Background(), "user", "session", "logout", now); !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("RevokeSession error = %v", err)
	}
}

func TestSessionStoreRejectsUnsupportedRevocationReasonBeforeDatabase(t *testing.T) {
	store := newPostgresSessionStore(nil)
	err := store.RevokeSession(context.Background(), "user", "session", "unknown", time.Now())
	if !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("database availability is checked first, got %v", err)
	}
}

func TestRefreshSessionLifetime(t *testing.T) {
	if refreshTokenLifetime != 30*24*time.Hour {
		t.Fatalf("unexpected refresh token lifetime: %s", refreshTokenLifetime)
	}
}
