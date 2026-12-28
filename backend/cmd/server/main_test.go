package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"github.com/nathanverse/my-agent/backend/db"
)

func TestRoutes(t *testing.T) {
	path := filepath.Join(t.TempDir(), "test.db")
	fsys, err := db.Migrations()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Up(context.Background(), path, fsys); err != nil {
		t.Fatal(err)
	}
	conn, err := db.Open(context.Background(), path)
	if err != nil {
		t.Fatal(err)
	}
	h := routes(conn)

	for url, want := range map[string]string{"/healthz": "ok", "/version": version} {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest("GET", url, nil))
		if rec.Code != http.StatusOK || rec.Body.String() != want {
			t.Errorf("%s: %d %q, want 200 %q", url, rec.Code, rec.Body, want)
		}
	}

	for _, want := range []string{
		`{"message":"hello from my-agent","visits":1}` + "\n",
		`{"message":"hello from my-agent","visits":2}` + "\n",
	} {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest("GET", "/hello", nil))
		if rec.Code != http.StatusOK || rec.Body.String() != want {
			t.Errorf("/hello: %d %q, want 200 %q", rec.Code, rec.Body, want)
		}
	}

	conn.Close()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest("GET", "/healthz", nil))
	if rec.Code != http.StatusServiceUnavailable {
		t.Errorf("/healthz with a closed database: %d, want 503", rec.Code)
	}
}
