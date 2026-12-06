package main

import (
	"context"
	"encoding/json"
	"errors"
	"testing"
)

func TestPostgresPreferenceStoreRejectsMissingDatabase(t *testing.T) {
	var nilStore *postgresPreferenceStore
	store := newPostgresPreferenceStore(nil)
	for name, candidate := range map[string]*postgresPreferenceStore{
		"nil store":    nilStore,
		"nil database": store,
	} {
		t.Run(name, func(t *testing.T) {
			if _, err := candidate.GetPreference(context.Background(), "user-id", "music"); !errors.Is(err, errPreferenceDatabaseUnavailable) {
				t.Fatalf("GetPreference error = %v, want unavailable database", err)
			}
			if _, err := candidate.PutPreference(context.Background(), "user-id", "music", 0, json.RawMessage(`{}`)); !errors.Is(err, errPreferenceDatabaseUnavailable) {
				t.Fatalf("PutPreference error = %v, want unavailable database", err)
			}
		})
	}
}
