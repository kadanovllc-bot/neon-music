package main

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func TestNewAccessTokenManagerRequiresStrongSecret(t *testing.T) {
	if _, err := newAccessTokenManager([]byte("too-short")); !errors.Is(err, errAccessTokenSecret) {
		t.Fatalf("expected secret policy error, got %v", err)
	}
}

func TestAccessTokenIssueAndVerify(t *testing.T) {
	manager, err := newAccessTokenManager([]byte(strings.Repeat("s", 32)))
	if err != nil {
		t.Fatal(err)
	}
	now := time.Unix(1_800_000_000, 0)
	token, err := manager.Issue("user-123", "session-456", now)
	if err != nil {
		t.Fatal(err)
	}
	claims, err := manager.Verify(token, now.Add(time.Minute))
	if err != nil {
		t.Fatal(err)
	}
	if claims.Subject != "user-123" || claims.SessionID != "session-456" {
		t.Fatalf("unexpected claims: %#v", claims)
	}
	if claims.ExpiresAt-claims.IssuedAt != int64(accessTokenLifetime/time.Second) {
		t.Fatalf("unexpected lifetime: %#v", claims)
	}
}

func TestAccessTokenRejectsExpiredAndTamperedTokens(t *testing.T) {
	manager, _ := newAccessTokenManager([]byte(strings.Repeat("s", 32)))
	now := time.Unix(1_800_000_000, 0)
	token, err := manager.Issue("user-123", "session-456", now)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := manager.Verify(token, now.Add(accessTokenLifetime)); !errors.Is(err, errInvalidAccessToken) {
		t.Fatalf("expected expired token rejection, got %v", err)
	}
	tampered := token[:len(token)-1] + "A"
	if _, err := manager.Verify(tampered, now); !errors.Is(err, errInvalidAccessToken) {
		t.Fatalf("expected tampered token rejection, got %v", err)
	}
}

func TestAccessTokenRejectsWrongSecretAndMalformedInput(t *testing.T) {
	first, _ := newAccessTokenManager([]byte(strings.Repeat("a", 32)))
	second, _ := newAccessTokenManager([]byte(strings.Repeat("b", 32)))
	now := time.Unix(1_800_000_000, 0)
	token, err := first.Issue("user-123", "session-456", now)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := second.Verify(token, now); !errors.Is(err, errInvalidAccessToken) {
		t.Fatalf("expected signature rejection, got %v", err)
	}
	if _, err := first.Verify("not.a.jwt", now); !errors.Is(err, errInvalidAccessToken) {
		t.Fatalf("expected malformed token rejection, got %v", err)
	}
}

func TestAccessTokenRejectsMissingIdentity(t *testing.T) {
	manager, _ := newAccessTokenManager([]byte(strings.Repeat("s", 32)))
	if _, err := manager.Issue("", "session-456", time.Now()); !errors.Is(err, errInvalidAccessToken) {
		t.Fatalf("expected missing subject rejection, got %v", err)
	}
}

func TestRefreshTokenIsOpaqueAndVerifiable(t *testing.T) {
	first, err := generateRefreshToken()
	if err != nil {
		t.Fatal(err)
	}
	second, err := generateRefreshToken()
	if err != nil {
		t.Fatal(err)
	}
	if first == second {
		t.Fatal("refresh tokens must be unique")
	}
	digest, err := hashRefreshToken(first)
	if err != nil {
		t.Fatal(err)
	}
	if len(digest) != 64 {
		t.Fatalf("unexpected digest length: %d", len(digest))
	}
	if !verifyRefreshToken(first, digest) {
		t.Fatal("valid refresh token was rejected")
	}
	if verifyRefreshToken(second, digest) {
		t.Fatal("different refresh token was accepted")
	}
	if verifyRefreshToken("malformed", digest) {
		t.Fatal("malformed refresh token was accepted")
	}
	if verifyRefreshToken(first, "not-a-hash") {
		t.Fatal("malformed stored digest was accepted")
	}
}
