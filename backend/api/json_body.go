package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
)

const maxJSONBodyBytes = 1 << 20

var (
	errEmptyJSONBody = errors.New("request body is required")
	errInvalidJSON   = errors.New("request body must contain one JSON object")
)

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
