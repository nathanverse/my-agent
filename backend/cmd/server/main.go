// Command server is the backend. The deploy pipeline relies on this contract:
// LISTEN_ADDR and DB_PATH from the environment, GET /healthz, GET /version,
// and main.version set at build time.
package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/nathanverse/my-agent/backend/db"
)

// version is set at build time: -ldflags "-X main.version=api-vX.Y.Z".
var version = "dev"

func main() {
	if err := run(); err != nil {
		log.Fatal(err)
	}
}

func run() error {
	addr := os.Getenv("LISTEN_ADDR")
	if addr == "" {
		return errors.New("LISTEN_ADDR is not set")
	}
	path := os.Getenv("DB_PATH")
	if path == "" {
		return errors.New("DB_PATH is not set")
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	conn, err := db.Open(ctx, path)
	if err != nil {
		return err
	}
	defer conn.Close()

	srv := &http.Server{
		Addr:              addr,
		Handler:           routes(conn),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	failed := make(chan error, 1)
	go func() { failed <- srv.ListenAndServe() }()
	log.Printf("starting version=%s listening on %s", version, addr)

	select {
	case err := <-failed:
		return err
	case <-ctx.Done():
	}
	shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	return srv.Shutdown(shutdown)
}

func routes(conn *sql.DB) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, r *http.Request) {
		var one int
		if err := conn.QueryRowContext(r.Context(), "SELECT 1").Scan(&one); err != nil {
			log.Printf("healthz: %v", err)
			http.Error(w, "database unavailable", http.StatusServiceUnavailable)
			return
		}
		w.Write([]byte("ok"))
	})
	mux.HandleFunc("GET /version", func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(version))
	})
	// Temporary: proves that a release, the migration and database writes work.
	mux.HandleFunc("GET /hello", func(w http.ResponseWriter, r *http.Request) {
		var visits int
		err := conn.QueryRowContext(r.Context(), `
			INSERT INTO app_meta (key, value) VALUES ('hello_visits', '1')
			ON CONFLICT (key) DO UPDATE SET value = CAST(value AS INTEGER) + 1
			RETURNING CAST(value AS INTEGER)`).Scan(&visits)
		if err != nil {
			log.Printf("hello: %v", err)
			http.Error(w, "database unavailable", http.StatusServiceUnavailable)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]any{"message": "hello from my-agent", "visits": visits})
	})
	return mux
}
