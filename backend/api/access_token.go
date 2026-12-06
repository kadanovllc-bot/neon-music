package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"
)

const accessTokenLifetime = 15 * time.Minute

var (
	errInvalidAccessToken = errors.New("invalid access token")
	errAccessTokenSecret  = errors.New("access token secret must contain at least 32 bytes")
)

type accessTokenHeader struct {
	Algorithm string `json:"alg"`
	Type      string `json:"typ"`
}

type accessTokenClaims struct {
	Issuer    string `json:"iss"`
	Subject   string `json:"sub"`
	SessionID string `json:"sid"`
	IssuedAt  int64  `json:"iat"`
	ExpiresAt int64  `json:"exp"`
}

// accessTokenManager signs short-lived tokens. Its secret must come from the
// runtime environment and must never be committed to source control.
type accessTokenManager struct {
	secret []byte
}

func newAccessTokenManager(secret []byte) (*accessTokenManager, error) {
	if len(secret) < 32 {
		return nil, errAccessTokenSecret
	}
	return &accessTokenManager{secret: append([]byte(nil), secret...)}, nil
}

func (m *accessTokenManager) Issue(userID, sessionID string, now time.Time) (string, error) {
	if m == nil || len(m.secret) < 32 || strings.TrimSpace(userID) == "" || strings.TrimSpace(sessionID) == "" {
		return "", errInvalidAccessToken
	}
	header, err := json.Marshal(accessTokenHeader{Algorithm: "HS256", Type: "JWT"})
	if err != nil {
		return "", fmt.Errorf("encode access token header: %w", err)
	}
	claims, err := json.Marshal(accessTokenClaims{
		Issuer: "efir-api", Subject: userID, SessionID: sessionID,
		IssuedAt: now.Unix(), ExpiresAt: now.Add(accessTokenLifetime).Unix(),
	})
	if err != nil {
		return "", fmt.Errorf("encode access token claims: %w", err)
	}

	encode := base64.RawURLEncoding
	unsigned := encode.EncodeToString(header) + "." + encode.EncodeToString(claims)
	signature := m.sign(unsigned)
	return unsigned + "." + encode.EncodeToString(signature), nil
}

func (m *accessTokenManager) Verify(token string, now time.Time) (accessTokenClaims, error) {
	if m == nil || len(m.secret) < 32 || len(token) > 4096 {
		return accessTokenClaims{}, errInvalidAccessToken
	}
	parts := strings.Split(token, ".")
	if len(parts) != 3 || parts[0] == "" || parts[1] == "" || parts[2] == "" {
		return accessTokenClaims{}, errInvalidAccessToken
	}

	encode := base64.RawURLEncoding
	headerBytes, err := encode.DecodeString(parts[0])
	if err != nil {
		return accessTokenClaims{}, errInvalidAccessToken
	}
	var header accessTokenHeader
	if err := json.Unmarshal(headerBytes, &header); err != nil || header.Algorithm != "HS256" || header.Type != "JWT" {
		return accessTokenClaims{}, errInvalidAccessToken
	}

	signature, err := encode.DecodeString(parts[2])
	if err != nil || !hmac.Equal(signature, m.sign(parts[0]+"."+parts[1])) {
		return accessTokenClaims{}, errInvalidAccessToken
	}
	claimsBytes, err := encode.DecodeString(parts[1])
	if err != nil {
		return accessTokenClaims{}, errInvalidAccessToken
	}
	var claims accessTokenClaims
	decoder := json.NewDecoder(strings.NewReader(string(claimsBytes)))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&claims); err != nil {
		return accessTokenClaims{}, errInvalidAccessToken
	}
	if claims.Issuer != "efir-api" || claims.Subject == "" || claims.SessionID == "" ||
		claims.IssuedAt <= 0 || claims.ExpiresAt <= claims.IssuedAt ||
		claims.ExpiresAt-claims.IssuedAt > int64(accessTokenLifetime/time.Second) ||
		now.Unix() >= claims.ExpiresAt || claims.IssuedAt > now.Add(30*time.Second).Unix() {
		return accessTokenClaims{}, errInvalidAccessToken
	}
	return claims, nil
}

func (m *accessTokenManager) sign(value string) []byte {
	mac := hmac.New(sha256.New, m.secret)
	_, _ = mac.Write([]byte(value))
	return mac.Sum(nil)
}
