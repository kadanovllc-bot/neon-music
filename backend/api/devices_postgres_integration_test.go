package main

import (
	"context"
	"fmt"
	"os"
	"testing"
	"time"
)

func TestPostgresDeviceRepositoryIntegration(t *testing.T) {
	databaseURL := os.Getenv("DATABASE_URL")
	if databaseURL == "" {
		t.Skip("DATABASE_URL is not configured")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	db, err := openDatabase(ctx, databaseURL)
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	now := time.Now().UTC()
	suffix := fmt.Sprintf("%d", now.UnixNano())
	tail := suffix[len(suffix)-8:]
	account, err := newPostgresAccountStore(db).Register(ctx, accountRegistration{Email: "device-" + suffix + "@example.test", Username: "device_" + tail, DisplayName: "Device User", Password: "CorrectHorseBattery!2026", DeviceLabel: "device test"}, now)
	if err != nil {
		t.Fatal(err)
	}
	store := newPostgresDeviceStore(db)
	token := "hms-token-" + suffix
	first, err := store.RegisterDevice(ctx, account.UserID, deviceRegistration{DeviceLabel: "Huawei Pura 70", Platform: "android", PushProvider: "hms", PushToken: token, AppVersion: "1.0"}, now)
	if err != nil {
		t.Fatal(err)
	}
	second, err := store.RegisterDevice(ctx, account.UserID, deviceRegistration{DeviceLabel: "Huawei Pura 70 updated", Platform: "android", PushProvider: "hms", PushToken: token, AppVersion: "1.1"}, now.Add(time.Minute))
	if err != nil {
		t.Fatal(err)
	}
	if first.ID != second.ID || second.AppVersion != "1.1" {
		t.Fatalf("device token upsert failed: first=%+v second=%+v", first, second)
	}
	items, err := store.ListDevices(ctx, account.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 || items[0].DeviceLabel != "Huawei Pura 70 updated" {
		t.Fatalf("unexpected device list: %+v", items)
	}
	tokens, err := store.PushTokensForUser(ctx, account.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if len(tokens["hms"]) != 1 || tokens["hms"][0] != token {
		t.Fatalf("unexpected HMS tokens: %+v", tokens)
	}
	if err := store.RevokeDevice(ctx, account.UserID, first.ID, now.Add(2*time.Minute)); err != nil {
		t.Fatal(err)
	}
	tokens, err = store.PushTokensForUser(ctx, account.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if len(tokens["hms"]) != 0 {
		t.Fatalf("revoked device token still active: %+v", tokens)
	}
	items, err = store.ListDevices(ctx, account.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 0 {
		t.Fatalf("revoked device still active: %+v", items)
	}
	if _, err := store.RegisterDevice(ctx, account.UserID, deviceRegistration{DeviceLabel: "Huawei Pura 70", Platform: "android", PushProvider: "hms", PushToken: token}, now.Add(3*time.Minute)); err != nil {
		t.Fatal(err)
	}
	if _, err := store.RegisterDevice(ctx, account.UserID, deviceRegistration{Platform: "unknown"}, now); err != errDeviceInvalid {
		t.Fatalf("invalid platform error=%v", err)
	}
	if _, err := store.RegisterDevice(ctx, account.UserID, deviceRegistration{Platform: "ios", PushProvider: "fcm", PushToken: "wrong-platform-token"}, now); err != errDeviceInvalid {
		t.Fatalf("cross-platform provider error=%v", err)
	}
	if _, err := store.RegisterDevice(ctx, account.UserID, deviceRegistration{Platform: "ios", PushProvider: "apns", PushToken: "apns-token-" + suffix}, now); err != nil {
		t.Fatalf("valid APNs registration failed: %v", err)
	}
	if _, err := store.RegisterDevice(ctx, account.UserID, deviceRegistration{Platform: "android", PushProvider: "fcm", PushToken: "fcm-token-" + suffix}, now); err != nil {
		t.Fatalf("valid FCM registration failed: %v", err)
	}
	if err := store.RevokePushToken(ctx, "fcm", "fcm-token-"+suffix); err != nil {
		t.Fatalf("revoke invalid FCM token: %v", err)
	}
	tokens, err = store.PushTokensForUser(ctx, account.UserID)
	if err != nil {
		t.Fatal(err)
	}
	if len(tokens["fcm"]) != 0 {
		t.Fatalf("invalid FCM token remained active: %+v", tokens["fcm"])
	}
}
