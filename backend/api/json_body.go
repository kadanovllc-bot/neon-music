package main

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
)

const maxJSONBodyBytes = 1 << 20

var (
	errEmptyJSONBody = errors.New("request body is required")
	errInvalidJSON   = errors.New("request body must contain one valid JSON value")
)

// decodeJSONBody applies a hard size limit, rejects unknown fields, and
// requires exactly one JSON value. Use it for all future write endpoints.
func decodeJSONBody(w http.ResponseWriter, r *http.Request, destination any) error {
	if r.Body == nil {
		return errEmptyJSONBody
	}
	defer r.Body.Close()

	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxJSONBodyBytes))
	decoder.DisallowUnknownFields()

	if err := decoder.Decode(destination); err != nil {
		if errors.Is(err, io.EOF) {
			return errEmptyJSONBody
		}
		return errInvalidJSON
	}

	var trailing any
	if err := decoder.Decode(&trailing); !errors.Is(err, io.EOF) {
		return errInvalidJSON
	}
	return nil
}
