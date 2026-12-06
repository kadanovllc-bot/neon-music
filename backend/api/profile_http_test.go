package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type fakeProfileStore struct {
	profile        userProfile
	getErr, putErr error
}

func (f *fakeProfileStore) GetProfile(context.Context, string) (userProfile, error) {
	return f.profile, f.getErr
}
func (f *fakeProfileStore) UpdateProfile(_ context.Context, id string, p userProfile, _ time.Time) (userProfile, error) {
	if f.putErr != nil {
		return userProfile{}, f.putErr
	}
	p.UserID = id
	f.profile = p
	return p, nil
}
func profileRequestContext(r *http.Request) *http.Request {
	claims := accessTokenClaims{Subject: "user-123", SessionID: "session-123"}
	return r.WithContext(context.WithValue(r.Context(), accessClaimsKey{}, claims))
}
func TestProfileGetReturnsAuthenticatedProfile(t *testing.T) {
	store := &fakeProfileStore{profile: userProfile{UserID: "user-123", Username: "efir_user", DisplayName: "Эфир", ProfileVisibility: "public"}}
	auth := &authHTTP{profiles: store}
	req := profileRequestContext(httptest.NewRequest(http.MethodGet, "/v1/me/profile", nil))
	res := httptest.NewRecorder()
	auth.getProfile(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
	var got userProfile
	if err := json.Unmarshal(res.Body.Bytes(), &got); err != nil {
		t.Fatal(err)
	}
	if got.Username != "efir_user" || got.UserID != "user-123" {
		t.Fatalf("unexpected profile: %+v", got)
	}
}
func TestProfilePutValidatesAndUpdates(t *testing.T) {
	store := &fakeProfileStore{}
	auth := &authHTTP{profiles: store}
	body := strings.NewReader(`{"username":"New_User","display_name":"New name","bio":"About me","website_url":"https://example.com","profile_visibility":"members","searchable_by_username":true}`)
	req := profileRequestContext(httptest.NewRequest(http.MethodPut, "/v1/me/profile", body))
	res := httptest.NewRecorder()
	auth.putProfile(res, req)
	if res.Code != http.StatusOK {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
	if store.profile.Username != "new_user" || store.profile.DisplayName != "New name" {
		t.Fatalf("profile not normalized/saved: %+v", store.profile)
	}
}
func TestProfilePutRejectsUnknownFields(t *testing.T) {
	auth := &authHTTP{profiles: &fakeProfileStore{}}
	req := profileRequestContext(httptest.NewRequest(http.MethodPut, "/v1/me/profile", strings.NewReader(`{"username":"efir_user","display_name":"Name","is_admin":true}`)))
	res := httptest.NewRecorder()
	auth.putProfile(res, req)
	if res.Code != http.StatusBadRequest {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}
func TestProfilePutMapsUsernameConflict(t *testing.T) {
	auth := &authHTTP{profiles: &fakeProfileStore{putErr: errAccountConflict}}
	req := profileRequestContext(httptest.NewRequest(http.MethodPut, "/v1/me/profile", strings.NewReader(`{"username":"efir_user","display_name":"Name","profile_visibility":"public"}`)))
	res := httptest.NewRecorder()
	auth.putProfile(res, req)
	if res.Code != http.StatusConflict {
		t.Fatalf("status=%d body=%s", res.Code, res.Body.String())
	}
}
func TestProfileGetMapsMissingProfile(t *testing.T) {
	auth := &authHTTP{profiles: &fakeProfileStore{getErr: errProfileNotFound}}
	req := profileRequestContext(httptest.NewRequest(http.MethodGet, "/v1/me/profile", nil))
	res := httptest.NewRecorder()
	auth.getProfile(res, req)
	if res.Code != http.StatusNotFound {
		t.Fatalf("status=%d", res.Code)
	}
}
func TestProfilePutMapsInvalidProfile(t *testing.T) {
	auth := &authHTTP{profiles: &fakeProfileStore{putErr: errProfileInvalid}}
	req := profileRequestContext(httptest.NewRequest(http.MethodPut, "/v1/me/profile", strings.NewReader(`{"username":"x","display_name":"Name","profile_visibility":"public"}`)))
	res := httptest.NewRecorder()
	auth.putProfile(res, req)
	if res.Code != http.StatusBadRequest {
		t.Fatalf("status=%d", res.Code)
	}
}

var _ = errors.Is
