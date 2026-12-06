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
	if _, err := store.ListActiveSessions(context.Background(), "user", "session", now); !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("ListActiveSessions error = %v", err)
	}
	if _, err := store.RevokeAllSessions(context.Background(), "user", "security_reset", now); !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("RevokeAllSessions error = %v", err)
	}
	if err := store.RevokeSession(context.Background(), "user", "session", "logout", now); !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("RevokeSession error = %v", err)
	}
	if active, err := store.IsSessionActive(context.Background(), "user", "session", now); active || !errors.Is(err, errSessionDatabaseUnavailable) {
		t.Fatalf("IsSessionActive = %v, %v", active, err)
	}
}

func TestRefreshSessionLifetime(t *testing.T) {
	if refreshTokenLifetime != 30*24*time.Hour {
		t.Fatalf("unexpected refresh token lifetime: %s", refreshTokenLifetime)
	}
}
