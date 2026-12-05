package main

import (
	"context"
	"errors"
	"testing"
)

func TestOpenDatabaseRequiresURL(t *testing.T) {
	db, err := openDatabase(context.Background(), "")
	if db != nil {
		t.Fatal("expected nil database when URL is missing")
	}
	if !errors.Is(err, errDatabaseURLRequired) {
		t.Fatalf("expected errDatabaseURLRequired, got %v", err)
	}
}
