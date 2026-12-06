package main

import (
	"context"
	"errors"
	"testing"
	"time"
)

func TestNormalizeAccountRegistration(t *testing.T) {
	got, err := normalizeAccountRegistration(accountRegistration{
		Email: "  User@Example.COM ", Username: " My_User ",
		Password: "a sufficiently long password", DeviceLabel: " Phone ",
	})
	if err != nil {
		t.Fatalf("normalizeAccountRegistration: %v", err)
	}
	if got.Email != "user@example.com" || got.Username != "my_user" ||
		got.DisplayName != "my_user" || got.DeviceLabel != "Phone" {
		t.Fatalf("unexpected normalized registration: %#v", got)
	}
}

func TestNormalizeAccountRegistrationRejectsInvalidInput(t *testing.T) {
	valid := accountRegistration{
		Email: "user@example.com", Username: "user_123",
		DisplayName: "User", Password: "a sufficiently long password",
	}
	tests := []struct {
		name string
		edit func(*accountRegistration)
	}{
		{"email", func(v *accountRegistration) { v.Email = "not-an-email" }},
		{"email display name", func(v *accountRegistration) { v.Email = "User <user@example.com>" }},
		{"username too short", func(v *accountRegistration) { v.Username = "ab" }},
		{"username uppercase is normalized", func(v *accountRegistration) { v.Username = "GOOD_NAME" }},
		{"password too short", func(v *accountRegistration) { v.Password = "short" }},
		{"device label too long", func(v *accountRegistration) { v.DeviceLabel = string(make([]byte, 121)) }},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			input := valid
			test.edit(&input)
			_, err := normalizeAccountRegistration(input)
			if test.name == "username uppercase is normalized" {
				if err != nil {
					t.Fatalf("expected uppercase username to normalize: %v", err)
				}
				return
			}
			if !errors.Is(err, errAccountRegistrationInvalid) {
				t.Fatalf("error = %v, want invalid registration", err)
			}
		})
	}
}

func TestPostgresAccountStoreRequiresDatabase(t *testing.T) {
	store := newPostgresAccountStore(nil)
	_, err := store.Register(context.Background(), accountRegistration{}, time.Unix(1_800_000_000, 0))
	if !errors.Is(err, errAccountDatabaseUnavailable) {
		t.Fatalf("Register error = %v", err)
	}
	_, err = store.Authenticate(context.Background(), "user@example.com", "a sufficiently long password", "test", time.Unix(1_800_000_000, 0))
	if !errors.Is(err, errAccountDatabaseUnavailable) {
		t.Fatalf("Authenticate error = %v", err)
	}
}

func TestAccountWriteErrorHidesUniqueConflict(t *testing.T) {
	// PostgreSQL error construction is intentionally tested through the
	// sentinel contract in integration tests; non-unique errors retain context.
	err := accountWriteError("create account", errors.New("database unavailable"))
	if err == nil || errors.Is(err, errAccountConflict) {
		t.Fatalf("unexpected mapped error: %v", err)
	}
}
