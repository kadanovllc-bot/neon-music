package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type fakeDeviceStore struct {
	registered             userDevice
	items                  []userDevice
	input                  deviceRegistration
	registerErr, revokeErr error
}

func (f *fakeDeviceStore) RegisterDevice(_ context.Context, _ string, input deviceRegistration, _ time.Time) (userDevice, error) {
	f.input = input
	return f.registered, f.registerErr
}
func (f *fakeDeviceStore) ListDevices(context.Context, string) ([]userDevice, error) {
	return f.items, nil
}
func (f *fakeDeviceStore) RevokeDevice(context.Context, string, string, time.Time) error {
	return f.revokeErr
}
func TestRegisterDeviceHandler(t *testing.T) {
	store := &fakeDeviceStore{registered: userDevice{ID: "device-1", Platform: "android"}}
	a := &authHTTP{devices: store}
	req := profileRequestContext(httptest.NewRequest(http.MethodPost, "/v1/me/devices", strings.NewReader(`{"platform":"android","device_label":"Huawei Pura 70","app_version":"1.0"}`)))
	res := httptest.NewRecorder()
	a.registerDevice(res, req)
	if res.Code != http.StatusOK || !strings.Contains(res.Body.String(), "device-1") {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}
func TestRegisterDeviceRejectsUnknownFields(t *testing.T) {
	a := &authHTTP{devices: &fakeDeviceStore{}}
	req := profileRequestContext(httptest.NewRequest(http.MethodPost, "/v1/me/devices", strings.NewReader(`{"platform":"android","admin":true}`)))
	res := httptest.NewRecorder()
	a.registerDevice(res, req)
	if res.Code != http.StatusBadRequest {
		t.Fatalf("status=%d", res.Code)
	}
}
func TestRevokeDeviceMapsMissing(t *testing.T) {
	a := &authHTTP{devices: &fakeDeviceStore{revokeErr: errDeviceNotFound}}
	req := profileRequestContext(httptest.NewRequest(http.MethodDelete, "/v1/me/devices/550e8400-e29b-41d4-a716-446655440000", nil))
	req.SetPathValue("id", "550e8400-e29b-41d4-a716-446655440000")
	res := httptest.NewRecorder()
	a.revokeDevice(res, req)
	if res.Code != http.StatusNotFound {
		t.Fatalf("status=%d", res.Code)
	}
}

func TestRegisterDevicePassesProviderAndPlatform(t *testing.T) {
	store := &fakeDeviceStore{registered: userDevice{ID: "ios-1", Platform: "ios"}}
	a := &authHTTP{devices: store}
	body := `{"platform":"ios","device_label":"iPhone","push_provider":"apns","push_token":"apns-device-token","app_version":"2.0"}`
	req := profileRequestContext(httptest.NewRequest(http.MethodPost, "/v1/me/devices", strings.NewReader(body)))
	res := httptest.NewRecorder()
	a.registerDevice(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
	if store.input.Platform != "ios" || store.input.PushProvider != "apns" || store.input.PushToken != "apns-device-token" {
		t.Fatalf("provider registration payload lost: %+v", store.input)
	}
}
