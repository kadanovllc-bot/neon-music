package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestFCMPushSenderAuthorizesAndSendsPerDevice(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	var oauthCalls, sendCalls int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/token":
			oauthCalls++
			if err := r.ParseForm(); err != nil {
				t.Fatal(err)
			}
			assertion := strings.Split(r.Form.Get("assertion"), ".")
			if len(assertion) != 3 {
				t.Fatal("missing service-account JWT assertion")
			}
			claimsJSON, err := base64.RawURLEncoding.DecodeString(assertion[1])
			if err != nil {
				t.Fatal(err)
			}
			var claims map[string]any
			if err := json.Unmarshal(claimsJSON, &claims); err != nil {
				t.Fatal(err)
			}
			if claims["iss"] != "efir@example.iam.gserviceaccount.com" || claims["scope"] != googleMessagingScope {
				t.Fatalf("unexpected JWT claims: %+v", claims)
			}
			_, _ = w.Write([]byte(`{"access_token":"google-access-token","expires_in":3600}`))
		case "/v1/projects/efir-project/messages:send":
			sendCalls++
			if r.Header.Get("Authorization") != "Bearer google-access-token" {
				t.Fatal("missing FCM bearer token")
			}
			var payload struct {
				Message struct {
					Token        string            `json:"token"`
					Notification map[string]string `json:"notification"`
				} `json:"message"`
			}
			if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
				t.Fatal(err)
			}
			if payload.Message.Token == "" || payload.Message.Notification["title"] != "Эфир" {
				t.Fatalf("unexpected FCM payload: %+v", payload)
			}
			_, _ = w.Write([]byte(`{"name":"projects/efir-project/messages/123"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer server.Close()
	sender := newFCMPushSender(fcmPushConfig{ProjectID: "efir-project", ClientEmail: "efir@example.iam.gserviceaccount.com", PrivateKey: key})
	sender.oauthURL = server.URL + "/token"
	sender.apiBaseURL = server.URL
	if err := sender.Send(context.Background(), []string{"token-one", "token-two"}, "Эфир", "Новое сообщение"); err != nil {
		t.Fatal(err)
	}
	if oauthCalls != 1 || sendCalls != 2 {
		t.Fatalf("OAuth calls=%d FCM sends=%d", oauthCalls, sendCalls)
	}
}

func TestAPNsPushSenderSignsAndSendsNotification(t *testing.T) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	var calls int
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		if r.URL.Path != "/3/device/device-token" {
			t.Fatalf("unexpected APNs path: %s", r.URL.Path)
		}
		if !strings.HasPrefix(r.Header.Get("Authorization"), "bearer ") {
			t.Fatal("missing APNs provider token")
		}
		if r.Header.Get("apns-topic") != "ru.efir.app" || r.Header.Get("apns-push-type") != "alert" {
			t.Fatal("missing APNs headers")
		}
		var payload struct {
			APS struct {
				Alert map[string]string `json:"alert"`
			} `json:"aps"`
		}
		if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
			t.Fatal(err)
		}
		if payload.APS.Alert["title"] != "Эфир" {
			t.Fatalf("unexpected APNs payload: %+v", payload)
		}
		w.WriteHeader(http.StatusOK)
	}))
	defer server.Close()
	sender := newAPNsPushSender(apnsPushConfig{TeamID: "TEAM123", KeyID: "KEY123", BundleID: "ru.efir.app", PrivateKey: key})
	sender.apiBaseURL = server.URL
	if err := sender.Send(context.Background(), []string{"device-token"}, "Эфир", "Новое сообщение"); err != nil {
		t.Fatal(err)
	}
	if calls != 1 {
		t.Fatalf("APNs calls=%d", calls)
	}
}

func TestPushPrivateKeyParsers(t *testing.T) {
	rsaKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	rsaDER, err := x509.MarshalPKCS8PrivateKey(rsaKey)
	if err != nil {
		t.Fatal(err)
	}
	rsaPEM := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: rsaDER})
	if _, err := parseRSAPrivateKey(string(rsaPEM)); err != nil {
		t.Fatal(err)
	}
	ecKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	ecDER, err := x509.MarshalPKCS8PrivateKey(ecKey)
	if err != nil {
		t.Fatal(err)
	}
	ecPEM := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: ecDER})
	if _, err := parseECDSAPrivateKey(string(ecPEM)); err != nil {
		t.Fatal(err)
	}
}

func TestFCMSenderIdentifiesUnregisteredToken(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/token" {
			_, _ = w.Write([]byte(`{"access_token":"access","expires_in":3600}`))
			return
		}
		w.WriteHeader(http.StatusNotFound)
		_, _ = w.Write([]byte(`{"error":{"status":"NOT_FOUND","details":[{"errorCode":"UNREGISTERED"}]}}`))
	}))
	defer server.Close()
	sender := newFCMPushSender(fcmPushConfig{ProjectID: "project", ClientEmail: "sender@example.com", PrivateKey: key})
	sender.oauthURL = server.URL + "/token"
	sender.apiBaseURL = server.URL
	err = sender.Send(context.Background(), []string{"expired-token"}, "Эфир", "Новое сообщение")
	var invalid *pushTokenInvalidError
	if !errors.As(err, &invalid) || invalid.Provider != "fcm" || invalid.Token != "expired-token" {
		t.Fatalf("expected typed invalid FCM token error, got %v", err)
	}
}

func TestAPNsSenderIdentifiesUnregisteredToken(t *testing.T) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusGone)
		_, _ = w.Write([]byte(`{"reason":"Unregistered"}`))
	}))
	defer server.Close()
	sender := newAPNsPushSender(apnsPushConfig{TeamID: "TEAM", KeyID: "KEY", BundleID: "ru.efir.app", PrivateKey: key})
	sender.apiBaseURL = server.URL
	err = sender.Send(context.Background(), []string{"expired-apns-token"}, "Эфир", "Новое сообщение")
	var invalid *pushTokenInvalidError
	if !errors.As(err, &invalid) || invalid.Provider != "apns" || invalid.Token != "expired-apns-token" {
		t.Fatalf("expected typed invalid APNs token error, got %v", err)
	}
}
