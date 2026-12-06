package main

import (
	"bytes"
	"context"
	"crypto"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"
)

const googleMessagingScope = "https://www.googleapis.com/auth/firebase.messaging"

type fcmPushConfig struct {
	ProjectID  string
	ClientEmail string
	PrivateKey *rsa.PrivateKey
}

type fcmServiceAccount struct {
	ProjectID  string `json:"project_id"`
	ClientEmail string `json:"client_email"`
	PrivateKey string `json:"private_key"`
}

func parseRSAPrivateKey(pemValue string) (*rsa.PrivateKey, error) {
	block, _ := pem.Decode([]byte(pemValue))
	if block == nil {
		return nil, errors.New("private key PEM is invalid")
	}
	if key, err := x509.ParsePKCS8PrivateKey(block.Bytes); err == nil {
		if rsaKey, ok := key.(*rsa.PrivateKey); ok {
			return rsaKey, nil
		}
		return nil, errors.New("private key is not RSA")
	}
	return x509.ParsePKCS1PrivateKey(block.Bytes)
}

func fcmPushConfigFromEnv() (fcmPushConfig, bool, error) {
	raw := strings.TrimSpace(os.Getenv("EFIR_FCM_SERVICE_ACCOUNT_JSON"))
	if raw == "" {
		return fcmPushConfig{}, false, nil
	}
	var account fcmServiceAccount
	if err := json.Unmarshal([]byte(raw), &account); err != nil {
		return fcmPushConfig{}, false, fmt.Errorf("invalid FCM service account JSON: %w", err)
	}
	key, err := parseRSAPrivateKey(account.PrivateKey)
	if err != nil {
		return fcmPushConfig{}, false, fmt.Errorf("invalid FCM service account key: %w", err)
	}
	account.ProjectID = strings.TrimSpace(account.ProjectID)
	account.ClientEmail = strings.TrimSpace(account.ClientEmail)
	if account.ProjectID == "" || account.ClientEmail == "" {
		return fcmPushConfig{}, false, errors.New("FCM service account is missing project_id or client_email")
	}
	return fcmPushConfig{ProjectID: account.ProjectID, ClientEmail: account.ClientEmail, PrivateKey: key}, true, nil
}

type fcmPushSender struct {
	config fcmPushConfig
	client *http.Client
	oauthURL string
	apiBaseURL string
	mu sync.Mutex
	accessToken string
	tokenExpires time.Time
}

func newFCMPushSender(config fcmPushConfig) *fcmPushSender {
	return &fcmPushSender{
		config: config,
		client: &http.Client{Timeout: 12 * time.Second},
		oauthURL: "https://oauth2.googleapis.com/token",
		apiBaseURL: "https://fcm.googleapis.com",
	}
}

func (s *fcmPushSender) token(ctx context.Context) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.accessToken != "" && time.Until(s.tokenExpires) > time.Minute {
		return s.accessToken, nil
	}
	now := time.Now().UTC()
	header, _ := json.Marshal(map[string]string{"alg": "RS256", "typ": "JWT"})
	claims, _ := json.Marshal(map[string]any{
		"iss": s.config.ClientEmail,
		"scope": googleMessagingScope,
		"aud": s.oauthURL,
		"iat": now.Unix(),
		"exp": now.Add(time.Hour).Unix(),
	})
	unsigned := base64.RawURLEncoding.EncodeToString(header) + "." + base64.RawURLEncoding.EncodeToString(claims)
	digest := sha256.Sum256([]byte(unsigned))
	signature, err := rsa.SignPKCS1v15(rand.Reader, s.config.PrivateKey, crypto.SHA256, digest[:])
	if err != nil {
		return "", err
	}
	assertion := unsigned + "." + base64.RawURLEncoding.EncodeToString(signature)
	form := url.Values{
		"grant_type": {"urn:ietf:params:oauth:grant-type:jwt-bearer"},
		"assertion": {assertion},
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.oauthURL, strings.NewReader(form.Encode()))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	res, err := s.client.Do(req)
	if err != nil {
		return "", err
	}
	defer res.Body.Close()
	body, err := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	if err != nil {
		return "", err
	}
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return "", fmt.Errorf("Google OAuth returned HTTP %d", res.StatusCode)
	}
	var parsed struct {
		AccessToken string `json:"access_token"`
		ExpiresIn int `json:"expires_in"`
	}
	if err := json.Unmarshal(body, &parsed); err != nil {
		return "", err
	}
	if parsed.AccessToken == "" || parsed.ExpiresIn <= 0 {
		return "", errors.New("Google OAuth response is incomplete")
	}
	s.accessToken = parsed.AccessToken
	s.tokenExpires = now.Add(time.Duration(parsed.ExpiresIn) * time.Second)
	return s.accessToken, nil
}

func (s *fcmPushSender) Send(ctx context.Context, tokens []string, title, body string) error {
	if s == nil || s.config.ProjectID == "" || s.config.ClientEmail == "" || s.config.PrivateKey == nil {
		return errors.New("Firebase Cloud Messaging is not configured")
	}
	access, err := s.token(ctx)
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(s.apiBaseURL, "/") + "/v1/projects/" + url.PathEscape(s.config.ProjectID) + "/messages:send"
	for _, token := range tokens {
		token = strings.TrimSpace(token)
		if token == "" {
			continue
		}
		payload, err := json.Marshal(map[string]any{"message": map[string]any{
			"token": token,
			"notification": map[string]string{"title": title, "body": body},
		}})
		if err != nil {
			return err
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
		if err != nil {
			return err
		}
		req.Header.Set("Content-Type", "application/json; charset=UTF-8")
		req.Header.Set("Authorization", "Bearer "+access)
		res, err := s.client.Do(req)
		if err != nil {
			return err
		}
		response, readErr := io.ReadAll(io.LimitReader(res.Body, 64<<10))
		res.Body.Close()
		if readErr != nil {
			return readErr
		}
		if res.StatusCode < 200 || res.StatusCode >= 300 {
			var providerError struct {
				Error struct {
					Status string `json:"status"`
					Details []struct { ErrorCode string `json:"errorCode"` } `json:"details"`
				} `json:"error"`
			}
			_ = json.Unmarshal(response, &providerError)
			if providerError.Error.Status == "NOT_FOUND" || res.StatusCode == http.StatusNotFound {
				return &pushTokenInvalidError{Provider: "fcm", Token: token}
			}
			for _, detail := range providerError.Error.Details {
				if detail.ErrorCode == "UNREGISTERED" {
					return &pushTokenInvalidError{Provider: "fcm", Token: token}
				}
			}
			return fmt.Errorf("FCM send returned HTTP %d", res.StatusCode)
		}
	}
	return nil
}

type apnsPushConfig struct {
	TeamID string
	KeyID string
	BundleID string
	PrivateKey *ecdsa.PrivateKey
	Sandbox bool
}

func parseECDSAPrivateKey(pemValue string) (*ecdsa.PrivateKey, error) {
	block, _ := pem.Decode([]byte(pemValue))
	if block == nil {
		return nil, errors.New("APNs private key PEM is invalid")
	}
	key, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, err
	}
	ecKey, ok := key.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("APNs private key is not ECDSA")
	}
	return ecKey, nil
}

func apnsPushConfigFromEnv() (apnsPushConfig, bool, error) {
	teamID := strings.TrimSpace(os.Getenv("EFIR_APNS_TEAM_ID"))
	keyID := strings.TrimSpace(os.Getenv("EFIR_APNS_KEY_ID"))
	bundleID := strings.TrimSpace(os.Getenv("EFIR_APNS_BUNDLE_ID"))
	privateKeyPEM := strings.TrimSpace(os.Getenv("EFIR_APNS_PRIVATE_KEY"))
	if teamID == "" && keyID == "" && bundleID == "" && privateKeyPEM == "" {
		return apnsPushConfig{}, false, nil
	}
	key, err := parseECDSAPrivateKey(privateKeyPEM)
	if err != nil {
		return apnsPushConfig{}, false, fmt.Errorf("invalid APNs private key: %w", err)
	}
	if teamID == "" || keyID == "" || bundleID == "" {
		return apnsPushConfig{}, false, errors.New("APNs requires team ID, key ID and bundle ID")
	}
	sandbox := strings.EqualFold(strings.TrimSpace(os.Getenv("EFIR_APNS_USE_SANDBOX")), "true")
	return apnsPushConfig{TeamID: teamID, KeyID: keyID, BundleID: bundleID, PrivateKey: key, Sandbox: sandbox}, true, nil
}

type apnsPushSender struct {
	config apnsPushConfig
	client *http.Client
	apiBaseURL string
	mu sync.Mutex
	providerToken string
	tokenIssuedAt time.Time
}

func newAPNsPushSender(config apnsPushConfig) *apnsPushSender {
	baseURL := "https://api.push.apple.com"
	if config.Sandbox {
		baseURL = "https://api.sandbox.push.apple.com"
	}
	return &apnsPushSender{config: config, client: &http.Client{Timeout: 12 * time.Second}, apiBaseURL: baseURL}
}

func (s *apnsPushSender) token() (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.providerToken != "" && time.Since(s.tokenIssuedAt) < 50*time.Minute {
		return s.providerToken, nil
	}
	header, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": s.config.KeyID})
	claims, _ := json.Marshal(map[string]any{"iss": s.config.TeamID, "iat": time.Now().UTC().Unix()})
	unsigned := base64.RawURLEncoding.EncodeToString(header) + "." + base64.RawURLEncoding.EncodeToString(claims)
	digest := sha256.Sum256([]byte(unsigned))
	r, ss, err := ecdsa.Sign(rand.Reader, s.config.PrivateKey, digest[:])
	if err != nil {
		return "", err
	}
	rawSignature := make([]byte, 64)
	r.FillBytes(rawSignature[:32])
	ss.FillBytes(rawSignature[32:])
	s.providerToken = unsigned + "." + base64.RawURLEncoding.EncodeToString(rawSignature)
	s.tokenIssuedAt = time.Now()
	return s.providerToken, nil
}

func (s *apnsPushSender) Send(ctx context.Context, tokens []string, title, body string) error {
	if s == nil || s.config.TeamID == "" || s.config.KeyID == "" || s.config.BundleID == "" || s.config.PrivateKey == nil {
		return errors.New("Apple Push Notification service is not configured")
	}
	providerToken, err := s.token()
	if err != nil {
		return err
	}
	for _, deviceToken := range tokens {
		deviceToken = strings.TrimSpace(deviceToken)
		if deviceToken == "" {
			continue
		}
		payload, err := json.Marshal(map[string]any{"aps": map[string]any{
			"alert": map[string]string{"title": title, "body": body},
			"sound": "default",
		}})
		if err != nil {
			return err
		}
		endpoint := strings.TrimRight(s.apiBaseURL, "/") + "/3/device/" + url.PathEscape(deviceToken)
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
		if err != nil {
			return err
		}
		req.Header.Set("Authorization", "bearer "+providerToken)
		req.Header.Set("apns-topic", s.config.BundleID)
		req.Header.Set("apns-push-type", "alert")
		req.Header.Set("apns-priority", "10")
		req.Header.Set("Content-Type", "application/json")
		res, err := s.client.Do(req)
		if err != nil {
			return err
		}
		response, readErr := io.ReadAll(io.LimitReader(res.Body, 64<<10))
		res.Body.Close()
		if readErr != nil {
			return readErr
		}
		if res.StatusCode < 200 || res.StatusCode >= 300 {
			var providerError struct { Reason string `json:"reason"` }
			_ = json.Unmarshal(response, &providerError)
			if res.StatusCode == http.StatusGone || providerError.Reason == "Unregistered" || providerError.Reason == "BadDeviceToken" {
				return &pushTokenInvalidError{Provider: "apns", Token: deviceToken}
			}
			return fmt.Errorf("APNs send returned HTTP %d", res.StatusCode)
		}
	}
	return nil
}
