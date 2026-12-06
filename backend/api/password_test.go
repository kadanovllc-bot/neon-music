package main

import (
	"strings"
	"testing"
)

func TestHashPasswordAndVerify(t *testing.T) {
	password := "correct horse battery staple"
	hash, err := hashPassword(password)
	if err != nil {
		t.Fatalf("hashPassword: %v", err)
	}
	if !strings.HasPrefix(hash, "$argon2id$v=19$") {
		t.Fatalf("unexpected hash format: %q", hash)
	}
	ok, err := verifyPasswordHash(password, hash)
	if err != nil || !ok {
		t.Fatalf("expected password to verify, ok=%v err=%v", ok, err)
	}
	ok, err = verifyPasswordHash("different password", hash)
	if err != nil || ok {
		t.Fatalf("expected wrong password not to verify, ok=%v err=%v", ok, err)
	}
}

func TestHashPasswordRejectsShortPassword(t *testing.T) {
	if _, err := hashPassword("short"); err == nil {
		t.Fatal("expected short password to be rejected")
	}
}

func TestVerifyPasswordHashRejectsMalformedAndUnboundedParameters(t *testing.T) {
	for _, encoded := range []string{
		"not-a-hash",
		"$argon2id$v=19$m=999999999,t=3,p=2$YWJj$YWJj",
		"$argon2id$v=19$m=1,t=1,p=1$YWJj$YWJj",
	} {
		if _, err := verifyPasswordHash("any password", encoded); err == nil {
			t.Fatalf("expected invalid hash to be rejected: %q", encoded)
		}
	}
}
