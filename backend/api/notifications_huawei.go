package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"sort"
	"strings"
	"sync"
	"time"
)

type pushTokenStore interface {
	PushTokensForUser(context.Context, string) (map[string][]string, error)
	RevokePushToken(context.Context, string, string) error
}

func (s *postgresDeviceStore) PushTokensForUser(ctx context.Context, userID string) (map[string][]string, error) {
	if s == nil || s.db == nil {
		return nil, errors.New("device database unavailable")
	}
	rows, err := s.db.QueryContext(ctx, `SELECT push_provider,push_token FROM user_devices WHERE user_id=$1::uuid AND push_token IS NOT NULL AND revoked_at IS NULL AND push_provider IN ('hms','fcm','apns') ORDER BY last_seen_at DESC LIMIT 80`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	tokens := make(map[string][]string)
	for rows.Next() {
		var provider, token string
		if err := rows.Scan(&provider, &token); err != nil {
			return nil, err
		}
		provider = strings.TrimSpace(provider)
		token = strings.TrimSpace(token)
		if provider != "" && token != "" {
			tokens[provider] = append(tokens[provider], token)
		}
	}
	return tokens, rows.Err()
}

type pushSender interface {
	Send(context.Context, []string, string, string) error
}
type pushTokenInvalidError struct{ Provider, Token string }

func (e *pushTokenInvalidError) Error() string { return e.Provider + " push token is no longer valid" }

type pushSenderRegistry map[string]pushSender

func (r pushSenderRegistry) SendToUser(ctx context.Context, tokens map[string][]string, title, body string, onInvalid ...func(string, string) error) error {
	providers := make([]string, 0, len(tokens))
	for provider := range tokens {
		if r[provider] == nil {
			return fmt.Errorf("push provider %s is not configured", provider)
		}
		providers = append(providers, provider)
	}
	sort.Strings(providers)
	var deliveryErrors []error
	for _, provider := range providers {
		providerTokens := tokens[provider]
		// HMS supports efficient multi-token batches. FCM/APNs return token-specific
		// errors, so send individually to isolate and revoke expired registrations.
		if provider == "hms" {
			if err := r[provider].Send(ctx, providerTokens, title, body); err != nil {
				deliveryErrors = append(deliveryErrors, fmt.Errorf("%s push delivery failed: %w", provider, err))
			}
			continue
		}
		for _, token := range providerTokens {
			if err := r[provider].Send(ctx, []string{token}, title, body); err != nil {
				var invalid *pushTokenInvalidError
				if errors.As(err, &invalid) && len(onInvalid) > 0 {
					if revokeErr := onInvalid[0](invalid.Provider, invalid.Token); revokeErr != nil {
						deliveryErrors = append(deliveryErrors, fmt.Errorf("revoke invalid %s token: %w", provider, revokeErr))
					}
					continue
				}
				deliveryErrors = append(deliveryErrors, fmt.Errorf("%s push delivery failed: %w", provider, err))
			}
		}
	}
	return errors.Join(deliveryErrors...)
}

type huaweiPushConfig struct{ AppID, ClientID, ClientSecret string }
type huaweiPushSender struct {
	config            huaweiPushConfig
	client            *http.Client
	oauthURL, pushURL string
	mu                sync.Mutex
	accessToken       string
	tokenExpires      time.Time
}

func newHuaweiPushSender(config huaweiPushConfig) *huaweiPushSender {
	return &huaweiPushSender{config: config, client: &http.Client{Timeout: 12 * time.Second}, oauthURL: "https://oauth-login.cloud.huawei.com/oauth2/v3/token", pushURL: "https://push-api.cloud.huawei.com"}
}
func huaweiPushConfigFromEnv() (huaweiPushConfig, bool) {
	c := huaweiPushConfig{AppID: strings.TrimSpace(os.Getenv("EFIR_HMS_APP_ID")), ClientID: strings.TrimSpace(os.Getenv("EFIR_HMS_CLIENT_ID")), ClientSecret: strings.TrimSpace(os.Getenv("EFIR_HMS_CLIENT_SECRET"))}
	return c, c.AppID != "" && c.ClientID != "" && c.ClientSecret != ""
}
func (s *huaweiPushSender) token(ctx context.Context) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.accessToken != "" && time.Until(s.tokenExpires) > time.Minute {
		return s.accessToken, nil
	}
	form := url.Values{"grant_type": {"client_credentials"}, "client_id": {s.config.ClientID}, "client_secret": {s.config.ClientSecret}}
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
		return "", fmt.Errorf("Huawei OAuth returned HTTP %d", res.StatusCode)
	}
	var parsed struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
	}
	if err := json.Unmarshal(body, &parsed); err != nil {
		return "", err
	}
	if parsed.AccessToken == "" || parsed.ExpiresIn <= 0 {
		return "", errors.New("Huawei OAuth response is incomplete")
	}
	s.accessToken = parsed.AccessToken
	s.tokenExpires = time.Now().Add(time.Duration(parsed.ExpiresIn) * time.Second)
	return s.accessToken, nil
}
func (s *huaweiPushSender) Send(ctx context.Context, tokens []string, title, body string) error {
	if s == nil || s.config.AppID == "" || s.config.ClientID == "" || s.config.ClientSecret == "" {
		return errors.New("Huawei Push Kit is not configured")
	}
	clean := make([]string, 0, len(tokens))
	for _, token := range tokens {
		if token = strings.TrimSpace(token); token != "" {
			clean = append(clean, token)
		}
	}
	if len(clean) == 0 {
		return nil
	}
	if len(clean) > 1000 {
		return errors.New("Huawei push batch exceeds 1000 tokens")
	}
	access, err := s.token(ctx)
	if err != nil {
		return err
	}
	payload := map[string]any{"validate_only": false, "message": map[string]any{
		"notification": map[string]string{"title": title, "body": body},
		"android":      map[string]any{"notification": map[string]any{"title": title, "body": body, "click_action": map[string]any{"type": 3}}},
		"token":        clean,
	}}
	encoded, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	endpoint := strings.TrimRight(s.pushURL, "/") + "/v1/" + url.PathEscape(s.config.AppID) + "/messages:send"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(encoded))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")
	req.Header.Set("Authorization", "Bearer "+access)
	res, err := s.client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	response, err := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	if err != nil {
		return err
	}
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return fmt.Errorf("Huawei Push Kit returned HTTP %d", res.StatusCode)
	}
	var result struct {
		Code string `json:"code"`
		Msg  string `json:"msg"`
	}
	if err := json.Unmarshal(response, &result); err != nil {
		return err
	}
	if result.Code != "" && result.Code != "80000000" {
		if result.Code == "80200001" || result.Code == "80200003" {
			s.mu.Lock()
			s.accessToken = ""
			s.tokenExpires = time.Time{}
			s.mu.Unlock()
		}
		return fmt.Errorf("Huawei Push Kit rejected message: code %s", result.Code)
	}
	return nil
}

func processNotificationJob(ctx context.Context, store notificationStore, devices pushTokenStore, senders pushSenderRegistry, workerID string, job notificationJob) {
	jobCtx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	tokens, err := devices.PushTokensForUser(jobCtx, job.RecipientUserID)
	if err == nil && len(tokens) > 0 {
		err = senders.SendToUser(jobCtx, tokens, "Эфир", "Новое сообщение", func(provider, token string) error { return devices.RevokePushToken(jobCtx, provider, token) })
	}
	if err == nil {
		err = store.MarkDelivered(jobCtx, job.ID, workerID, time.Now().UTC())
	}
	if err != nil {
		if retryErr := store.Retry(jobCtx, job.ID, workerID, time.Now().UTC(), err.Error(), 8); retryErr != nil {
			slogWarn("notification retry failed", retryErr)
		}
	}
}
func runNotificationWorker(ctx context.Context, store notificationStore, devices pushTokenStore, senders pushSenderRegistry, workerID string) {
	ticker := time.NewTicker(2 * time.Second)
	defer ticker.Stop()
	for {
		if _, err := store.ReleaseExpiredLeases(ctx, time.Now().UTC(), 2*time.Minute); err != nil {
			slogWarn("notification lease recovery failed", err)
		}
		jobs, err := store.ClaimPending(ctx, workerID, 25, time.Now().UTC())
		if err != nil {
			slogWarn("notification claim failed", err)
		} else {
			var workers sync.WaitGroup
			semaphore := make(chan struct{}, 8)
			for _, job := range jobs {
				select {
				case semaphore <- struct{}{}:
				case <-ctx.Done():
					break
				}
				if ctx.Err() != nil {
					select {
					case <-semaphore:
					default:
					}
					break
				}
				current := job
				workers.Add(1)
				go func() {
					defer workers.Done()
					defer func() { <-semaphore }()
					processNotificationJob(ctx, store, devices, senders, workerID, current)
				}()
			}
			workers.Wait()
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}
func slogWarn(message string, err error) { fmt.Fprintf(os.Stderr, "%s: %v\n", message, err) }
