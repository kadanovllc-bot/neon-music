package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
)

var (
	errPreferenceNotFound = errors.New("preference group not found")
	errPreferenceConflict = errors.New("preference revision conflict")
)

var allowedPreferenceGroups = map[string]bool{
	"music": true, "podcasts": true, "shorts": true,
	"chats": true, "appearance": true, "accessibility": true,
}

type preferenceDocument struct {
	Revision  int64           `json:"revision"`
	Values    json.RawMessage `json:"values"`
	UpdatedAt string          `json:"updated_at,omitempty"`
}

// preferenceStore implementations must commit the JSON document and its
// revision increment atomically. expectedRevision provides optimistic locking.
type preferenceStore interface {
	GetPreference(context.Context, string, string) (preferenceDocument, error)
	PutPreference(context.Context, string, string, int64, json.RawMessage) (preferenceDocument, error)
}

type authenticatedUserKey struct{}

func withAuthenticatedUser(ctx context.Context, userID string) context.Context {
	return context.WithValue(ctx, authenticatedUserKey{}, userID)
}

func authenticatedUserID(r *http.Request) (string, bool) {
	id, ok := r.Context().Value(authenticatedUserKey{}).(string)
	return id, ok && strings.TrimSpace(id) != ""
}

func preferenceHandler(store preferenceStore) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		userID, ok := authenticatedUserID(r)
		if !ok {
			writeJSON(w, http.StatusUnauthorized, errorResponse{Error: "unauthorized", RequestID: requestIDFromContext(r.Context())})
			return
		}
		group := strings.TrimSpace(r.PathValue("group"))
		if !allowedPreferenceGroups[group] {
			writeJSON(w, http.StatusNotFound, errorResponse{Error: "preference_group_not_found", RequestID: requestIDFromContext(r.Context())})
			return
		}

		switch r.Method {
		case http.MethodGet:
			doc, err := store.GetPreference(r.Context(), userID, group)
			if err != nil {
				if errors.Is(err, errPreferenceNotFound) {
					writeJSON(w, http.StatusNotFound, errorResponse{Error: "preference_group_not_found", RequestID: requestIDFromContext(r.Context())})
					return
				}
				writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "internal_error", RequestID: requestIDFromContext(r.Context())})
				return
			}
			w.Header().Set("ETag", strconv.Quote(strconv.FormatInt(doc.Revision, 10)))
			writeJSON(w, http.StatusOK, doc)
		case http.MethodPut:
			if r.Body == nil {
				writeJSON(w, http.StatusBadRequest, errorResponse{Error: "invalid_request", RequestID: requestIDFromContext(r.Context())})
				return
			}
			r.Body = http.MaxBytesReader(w, r.Body, 64<<10)
			body, err := io.ReadAll(r.Body)
			if err != nil || len(bytes.TrimSpace(body)) == 0 {
				writeJSON(w, http.StatusBadRequest, errorResponse{Error: "invalid_request", RequestID: requestIDFromContext(r.Context())})
				return
			}
			var input struct {
				ExpectedRevision int64           `json:"expected_revision"`
				Values            json.RawMessage `json:"values"`
			}
			decoder := json.NewDecoder(bytes.NewReader(body))
			decoder.DisallowUnknownFields()
			if err := decoder.Decode(&input); err != nil || input.ExpectedRevision < 0 || !isJSONObject(input.Values) {
				writeJSON(w, http.StatusBadRequest, errorResponse{Error: "invalid_request", RequestID: requestIDFromContext(r.Context())})
				return
			}
			var extra any
			if err := decoder.Decode(&extra); err != io.EOF {
				writeJSON(w, http.StatusBadRequest, errorResponse{Error: "invalid_request", RequestID: requestIDFromContext(r.Context())})
				return
			}
			doc, err := store.PutPreference(r.Context(), userID, group, input.ExpectedRevision, input.Values)
			switch {
			case errors.Is(err, errPreferenceConflict):
				writeJSON(w, http.StatusConflict, errorResponse{Error: "revision_conflict", RequestID: requestIDFromContext(r.Context())})
			case err != nil:
				writeJSON(w, http.StatusInternalServerError, errorResponse{Error: "internal_error", RequestID: requestIDFromContext(r.Context())})
			default:
				w.Header().Set("ETag", strconv.Quote(strconv.FormatInt(doc.Revision, 10)))
				writeJSON(w, http.StatusOK, doc)
			}
		default:
			w.Header().Set("Allow", "GET, PUT")
			writeJSON(w, http.StatusMethodNotAllowed, errorResponse{Error: "method_not_allowed", RequestID: requestIDFromContext(r.Context())})
		}
	})
}

func isJSONObject(raw json.RawMessage) bool {
	trimmed := bytes.TrimSpace(raw)
	return len(trimmed) >= 2 && trimmed[0] == '{' && json.Valid(trimmed)
}
