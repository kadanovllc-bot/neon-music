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
