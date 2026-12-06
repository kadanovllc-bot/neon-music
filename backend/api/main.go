package main

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"runtime/debug"
	"strings"
	"syscall"
	"time"
)

type healthResponse struct {
	Status  string `json:"status"`
	Service string `json:"service"`
	Version string `json:"version"`
}

type errorResponse struct {
	Error     string `json:"error"`
	RequestID string `json:"request_id"`
}

func newRouter(version string) http.Handler {
	return newRouterWithAuth(version, nil, nil)
}

// newRouterWithPreferences mounts protected preference routes only when both
// a persistent store and the application's real authentication middleware exist.
func newRouterWithPreferences(version string, store preferenceStore, authenticate func(http.Handler) http.Handler) http.Handler {
	return newRouterWithAuth(version, store, nil, authenticate)
}

func newRouterWithAuth(version string, store preferenceStore, auth *authHTTP, legacyAuthenticate ...func(http.Handler) http.Handler) http.Handler {
	mux := http.NewServeMux()
	if auth != nil {
		auth.routes(mux)
	}
	var authenticate func(http.Handler) http.Handler
	if auth != nil {
		authenticate = auth.authenticate
	} else if len(legacyAuthenticate) > 0 {
		authenticate = legacyAuthenticate[0]
	}
	if store != nil && authenticate != nil {
		protected := authenticate(preferenceHandler(store))
		mux.Handle("GET /v1/me/preferences/{group}", protected)
		mux.Handle("PUT /v1/me/preferences/{group}", protected)
	}

	mux.HandleFunc("GET /v1/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, healthResponse{
			Status: "ok", Service: "efir-api", Version: version,
		})
	})

	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
	})

	return requestIDMiddleware(recoveryMiddleware(securityHeadersMiddleware(loggingMiddleware(mux))))
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	if err := json.NewEncoder(w).Encode(value); err != nil {
		slog.Error("encode response", "error", err)
	}
}

func validRequestID(value string) bool {
	if value == "" || len(value) > 64 {
		return false
	}
	for _, char := range value {
		if !(char >= 'a' && char <= 'z') &&
			!(char >= 'A' && char <= 'Z') &&
			!(char >= '0' && char <= '9') &&
			char != '-' && char != '_' && char != '.' {
			return false
		}
	}
	return true
}

func requestIDMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requestID := strings.TrimSpace(r.Header.Get("X-Request-ID"))
		if !validRequestID(requestID) {
			var raw [16]byte
			if _, err := rand.Read(raw[:]); err != nil {
				http.Error(w, "internal server error", http.StatusInternalServerError)
				return
			}
			requestID = hex.EncodeToString(raw[:])
		}
		w.Header().Set("X-Request-ID", requestID)
		next.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), requestIDKey{}, requestID)))
	})
}

type requestIDKey struct{}

func recoveryMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		defer func() {
			if recovered := recover(); recovered != nil {
				slog.Error("panic recovered", "request_id", requestIDFromContext(r.Context()), "panic", fmt.Sprint(recovered), "stack", string(debug.Stack()))
				writeJSON(w, http.StatusInternalServerError, errorResponse{
					Error: "internal server error", RequestID: requestIDFromContext(r.Context()),
				})
			}
		}()
		next.ServeHTTP(w, r)
	})
}

func securityHeadersMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
		next.ServeHTTP(w, r)
	})
}

func loggingMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		started := time.Now()
		next.ServeHTTP(w, r)
		slog.Info("http request",
			"request_id", requestIDFromContext(r.Context()),
			"method", r.Method,
			"path", r.URL.Path,
			"duration_ms", time.Since(started).Milliseconds(),
		)
	})
}

func requestIDFromContext(ctx context.Context) string {
	value, _ := ctx.Value(requestIDKey{}).(string)
	return value
}

func main() {
	addr := os.Getenv("HTTP_ADDR")
	if addr == "" {
		addr = ":8080"
	}
	version := os.Getenv("APP_VERSION")
	if version == "" {
		version = "dev"
	}

	var db *sql.DB
	var deviceRepository *postgresDeviceStore
	databaseURL := strings.TrimSpace(os.Getenv("DATABASE_URL"))
	if databaseURL != "" {
		dbCtx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		opened, err := openDatabase(dbCtx, databaseURL)
		cancel()
		if err != nil {
			slog.Error("database connection failed", "error", err)
			os.Exit(1)
		}
		db = opened
		defer db.Close()
		slog.Info("PostgreSQL connection established")
	} else {
		slog.Warn("DATABASE_URL is not configured; API is running in health-only mode")
	}

	var store preferenceStore
	var auth *authHTTP
	if db != nil {
		store = newPostgresPreferenceStore(db)
		deviceRepository = newPostgresDeviceStore(db)
		secret := strings.TrimSpace(os.Getenv("ACCESS_TOKEN_SECRET"))
		if secret == "" {
			slog.Warn("ACCESS_TOKEN_SECRET is not configured; authentication routes are disabled")
		} else {
			tokens, err := newAccessTokenManager([]byte(secret))
			if err != nil {
				slog.Error("invalid ACCESS_TOKEN_SECRET", "error", err)
				os.Exit(1)
			}
			auth = &authHTTP{
				profiles: newPostgresProfileStore(db),
				chats:    newPostgresChatStore(db),
				devices:  deviceRepository,
				accounts: newPostgresAccountStore(db),
				sessions: newPostgresSessionStore(db),
				tokens:   tokens,
			}
		}
	}

	server := &http.Server{
		Addr:              addr,
		Handler:           newRouterWithAuth(version, store, auth),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    1 << 20,
	}

	rootCtx, stopWorkers := context.WithCancel(context.Background())
	defer stopWorkers()
	if db != nil && deviceRepository != nil {
		senders := make(pushSenderRegistry)
		if config, configured := huaweiPushConfigFromEnv(); configured {
			senders["hms"] = newHuaweiPushSender(config)
			slog.Info("Huawei Push Kit provider enabled")
		}
		if config, configured, err := fcmPushConfigFromEnv(); err != nil {
			slog.Error("invalid FCM configuration", "error", err)
			os.Exit(1)
		} else if configured {
			senders["fcm"] = newFCMPushSender(config)
			slog.Info("Firebase Cloud Messaging provider enabled")
		}
		if config, configured, err := apnsPushConfigFromEnv(); err != nil {
			slog.Error("invalid APNs configuration", "error", err)
			os.Exit(1)
		} else if configured {
			senders["apns"] = newAPNsPushSender(config)
			slog.Info("Apple Push Notification service provider enabled")
		}
		if len(senders) > 0 {
			hostname, _ := os.Hostname()
			workerID := fmt.Sprintf("%s-%d", hostname, os.Getpid())
			go runNotificationWorker(rootCtx, newPostgresNotificationStore(db), deviceRepository, senders, workerID)
			slog.Info("notification worker started", "worker_id", workerID, "providers", len(senders))
		} else {
			slog.Info("no push providers configured; notification worker is disabled")
		}
	}

	stopped := make(chan os.Signal, 1)
	signal.Notify(stopped, syscall.SIGINT, syscall.SIGTERM)
	defer signal.Stop(stopped)

	go func() {
		<-stopped
		stopWorkers()
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		if err := server.Shutdown(ctx); err != nil {
			slog.Error("graceful shutdown failed", "error", err)
		}
	}()

	slog.Info("Efir API starting", "address", addr, "version", version)
	if err := server.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		slog.Error("HTTP server stopped unexpectedly", "error", err)
		os.Exit(1)
	}
}
