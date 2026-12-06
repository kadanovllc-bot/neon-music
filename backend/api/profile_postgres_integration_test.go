package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"testing"
	"time"
)

func TestPostgresProfileRepositoryIntegration(t *testing.T) {
	databaseURL := os.Getenv("DATABASE_URL")
	if databaseURL == "" {
		t.Skip("DATABASE_URL is not configured")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	db, err := openDatabase(ctx, databaseURL)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	now := time.Now().UTC()
	suffix := fmt.Sprintf("%d", now.UnixNano())
	accounts := newPostgresAccountStore(db)
	first, err := accounts.Register(ctx, accountRegistration{Email: "profile-" + suffix + "@example.test", Username: "profile_" + suffix[len(suffix)-8:], DisplayName: "Profile User", Password: "CorrectHorseBattery!2026", DeviceLabel: "profile integration"}, now)
	if err != nil {
		t.Fatal(err)
	}
	second, err := accounts.Register(ctx, accountRegistration{Email: "profile2-" + suffix + "@example.test", Username: "other_" + suffix[len(suffix)-8:], DisplayName: "Second User", Password: "CorrectHorseBattery!2026", DeviceLabel: "profile integration"}, now)
	if err != nil {
		t.Fatal(err)
	}
	store := newPostgresProfileStore(db)
	original, err := store.GetProfile(ctx, first.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if original.Username != "profile_"+suffix[len(suffix)-8:] || original.ProfileVisibility != "public" {
		t.Fatalf("unexpected defaults: %+v", original)
	}
	updated, err := store.UpdateProfile(ctx, first.UserID, userProfile{Username: "updated_" + suffix[len(suffix)-8:], DisplayName: "Updated Profile", Bio: "Synced biography", WebsiteURL: "https://example.test", ProfileVisibility: "members", SearchableByUsername: false}, now.Add(time.Second))
	if err != nil {
		t.Fatal(err)
	}
	if updated.Username != "updated_"+suffix[len(suffix)-8:] || updated.Bio != "Synced biography" || updated.ProfileVisibility != "members" || updated.SearchableByUsername {
		t.Fatalf("unexpected update: %+v", updated)
	}
	if _, err := store.UpdateProfile(ctx, first.UserID, userProfile{Username: "bad", DisplayName: "Invalid", ProfileVisibility: "public"}, now); !errors.Is(err, errProfileInvalid) {
		t.Fatalf("invalid username error=%v", err)
	}
	_, err = store.UpdateProfile(ctx, second.UserID, userProfile{Username: updated.Username, DisplayName: "Collision", ProfileVisibility: "public"}, now)
	if !errors.Is(err, errAccountConflict) {
		t.Fatalf("duplicate username error=%v", err)
	}
	fetched, err := store.GetProfile(ctx, first.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if fetched.DisplayName != "Updated Profile" {
		t.Fatalf("profile update not persisted: %+v", fetched)
	}
}
