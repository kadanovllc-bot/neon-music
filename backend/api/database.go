package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"time"

	_ "github.com/jackc/pgx/v5/stdlib"
)

var errDatabaseURLRequired = errors.New("DATABASE_URL is required")

// openDatabase creates a bounded PostgreSQL connection pool and verifies that
// the database is reachable before the HTTP server begins accepting traffic.
// Callers own the returned pool and must close it during shutdown.
func openDatabase(ctx context.Context, databaseURL string) (*sql.DB, error) {
	if databaseURL == "" {
		return nil, errDatabaseURLRequired
	}

	db, err := sql.Open("pgx", databaseURL)
	if err != nil {
		return nil, fmt.Errorf("open PostgreSQL pool: %w", err)
	}

	db.SetMaxOpenConns(20)
	db.SetMaxIdleConns(5)
	db.SetConnMaxLifetime(30 * time.Minute)
	db.SetConnMaxIdleTime(5 * time.Minute)

	if err := db.PingContext(ctx); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("verify PostgreSQL connection: %w", err)
	}

	return db, nil
}
