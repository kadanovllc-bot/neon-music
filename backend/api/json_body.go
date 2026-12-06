package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strings"
	"unicode/utf8"
)

const maxJSONBodyBytes = 1 << 20

var (
	errEmptyJSONBody       = errors.New("request body is required")
	errInvalidJSON         = errors.New("request body must contain one JSON object")
	profileUsernamePattern = regexp.MustCompile(`^[a-z0-9_]{3,32}$`)
)

type profileInput struct {
	Username    string `json:"username"`
	DisplayName string `json:"display_name"`
	Bio         string `json:"bio"`
	WebsiteURL  string `json:"website_url"`
}

// validateProfileInput normalizes user-editable fields and enforces the
// database profile constraints before any persistence layer is called.
func validateProfileInput(input profileInput) (profileInput, error) {
	input.Username = strings.ToLower(strings.TrimSpace(input.Username))
	input.DisplayName = strings.TrimSpace(input.DisplayName)
	input.Bio = strings.TrimSpace(input.Bio)
	input.WebsiteURL = strings.TrimSpace(input.WebsiteURL)

	if !profileUsernamePattern.MatchString(input.Username) {
		return profileInput{}, errors.New("username must be 3-32 lowercase letters, digits, or underscores")
	}
	if input.DisplayName == "" || utf8.RuneCountInString(input.DisplayName) > 80 {
		return profileInput{}, errors.New("display name must contain 1-80 characters")
	}
	if utf8.RuneCountInString(input.Bio) > 500 {
		return profileInput{}, errors.New("bio must not exceed 500 characters")
	}
	if input.WebsiteURL != "" {
		parsed, err := url.ParseRequestURI(input.WebsiteURL)
		if err != nil || parsed.Scheme != "https" || parsed.Host == "" || parsed.User != nil {
			return profileInput{}, errors.New("website URL must be a valid HTTPS URL")
		}
	}
	return input, nil
}

// decodeJSONBody applies a hard size limit, rejects unknown fields, and
// requires exactly one JSON object. Use it for future write endpoints.
func decodeJSONBody(w http.ResponseWriter, r *http.Request, destination any) error {
	if r.Body == nil {
		return errEmptyJSONBody
	}
	defer r.Body.Close()

	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxJSONBodyBytes))
	if err != nil {
		return errInvalidJSON
	}
	body = bytes.TrimSpace(body)
	if len(body) == 0 {
		return errEmptyJSONBody
	}
	if body[0] != '{' {
		return errInvalidJSON
	}

	decoder := json.NewDecoder(bytes.NewReader(body))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(destination); err != nil {
		return errInvalidJSON
	}
	var trailing any
	if err := decoder.Decode(&trailing); !errors.Is(err, io.EOF) {
		return errInvalidJSON
	}
	return nil
}
