package main

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestNotificationRetryDelay(t *testing.T) {
	cases := []struct {
		attempt int
		want    time.Duration
	}{{0, 5 * time.Second}, {1, 5 * time.Second}, {2, 10 * time.Second}, {3, 20 * time.Second}, {20, 15 * time.Minute}}
	for _, tc := range cases {
		if got := notificationRetryDelay(tc.attempt); got != tc.want {
			t.Fatalf("attempt %d: got %s want %s", tc.attempt, got, tc.want)
		}
	}
}
func TestPostgresNotificationStoreRequiresDatabase(t *testing.T) {
	store := newPostgresNotificationStore(nil)
	if _, err := store.ClaimPending(context.Background(), "worker", 10, time.Now()); !errors.Is(err, errNotificationDatabaseUnavailable) {
		t.Fatalf("claim error=%v", err)
	}
	if err := store.MarkDelivered(context.Background(), "id", "worker", time.Now()); !errors.Is(err, errNotificationDatabaseUnavailable) {
		t.Fatalf("mark delivered error=%v", err)
	}
	if err := store.Retry(context.Background(), "id", "worker", time.Now(), "failure", 3); !errors.Is(err, errNotificationDatabaseUnavailable) {
		t.Fatalf("retry error=%v", err)
	}
	if _, err := store.ReleaseExpiredLeases(context.Background(), time.Now(), time.Minute); !errors.Is(err, errNotificationDatabaseUnavailable) {
		t.Fatalf("release error=%v", err)
	}
}
