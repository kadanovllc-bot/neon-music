package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

type samplePayload struct {
	Name string `json:"name"`
}

func TestDecodeJSONBodyAcceptsSingleObject(t *testing.T) {
	req := httptest.NewRequest("POST", "/", strings.NewReader(`{"name":"Efir"}`))
	rec := httptest.NewRecorder()
	var payload samplePayload
	if err := decodeJSONBody(rec, req, &payload); err != nil {
		t.Fatalf("decodeJSONBody() error = %v", err)
	}
	if payload.Name != "Efir" {
		t.Fatalf("Name = %q, want Efir", payload.Name)
	}
}

func TestDecodeJSONBodyRejectsUnknownFields(t *testing.T) {
	req := httptest.NewRequest("POST", "/", strings.NewReader(`{"name":"Efir","is_admin":true}`))
	rec := httptest.NewRecorder()
	var payload samplePayload
	if err := decodeJSONBody(rec, req, &payload); err == nil {
		t.Fatal("expected unknown field to be rejected")
	}
}

func TestDecodeJSONBodyRejectsTrailingValue(t *testing.T) {
	req := httptest.NewRequest("POST", "/", strings.NewReader(`{"name":"Efir"} {"name":"other"}`))
	rec := httptest.NewRecorder()
	var payload samplePayload
	if err := decodeJSONBody(rec, req, &payload); err == nil {
		t.Fatal("expected trailing JSON value to be rejected")
	}
}

func TestDecodeJSONBodyRejectsMalformedAndEmptyBodies(t *testing.T) {
	for _, body := range []string{"", "{", "null trailing"} {
		req := httptest.NewRequest("POST", "/", strings.NewReader(body))
		rec := httptest.NewRecorder()
		var payload samplePayload
		if err := decodeJSONBody(rec, req, &payload); err == nil {
			t.Errorf("body %q: expected an error", body)
		}
	}
}

func TestDecodeJSONBodyEnforcesSizeLimit(t *testing.T) {
	body := `{"name":"` + strings.Repeat("x", maxJSONBodyBytes) + `"}`
	req := httptest.NewRequest("POST", "/", strings.NewReader(body))
	rec := httptest.NewRecorder()
	var payload samplePayload
	if err := decodeJSONBody(rec, req, &payload); err == nil {
		t.Fatal("expected oversized body to be rejected")
	}
}

func TestValidateProfileInputNormalizesFields(t *testing.T) {
	got, err := validateProfileInput(profileInput{
		Username:    "  Listener_01 ",
		DisplayName: "  My Name  ",
		Bio:         "  Hello  ",
		WebsiteURL:  " https://example.com/profile ",
	})
	if err != nil {
		t.Fatalf("validateProfileInput() error = %v", err)
	}
	if got.Username != "listener_01" || got.DisplayName != "My Name" || got.Bio != "Hello" {
		t.Fatalf("unexpected normalized profile: %+v", got)
	}
}

func TestValidateProfileInputRejectsInvalidFields(t *testing.T) {
	tests := []struct {
		name  string
		input profileInput
	}{
		{name: "short username", input: profileInput{Username: "ab", DisplayName: "Name"}},
		{name: "invalid username characters", input: profileInput{Username: "bad-name", DisplayName: "Name"}},
		{name: "empty display name", input: profileInput{Username: "listener", DisplayName: "  "}},
		{name: "long display name", input: profileInput{Username: "listener", DisplayName: strings.Repeat("я", 81)}},
		{name: "long bio", input: profileInput{Username: "listener", DisplayName: "Name", Bio: strings.Repeat("я", 501)}},
		{name: "non-https website", input: profileInput{Username: "listener", DisplayName: "Name", WebsiteURL: "http://example.com"}},
		{name: "website with credentials", input: profileInput{Username: "listener", DisplayName: "Name", WebsiteURL: "https://user:pass@example.com"}},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			if _, err := validateProfileInput(test.input); err == nil {
				t.Fatal("expected invalid profile to be rejected")
			}
		})
	}
}
