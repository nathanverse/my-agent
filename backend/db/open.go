package db

import (
	"context"
	"database/sql"
	"fmt"
	"net/url"
)

// dsn builds the connection string for the database file at path.
func dsn(path, extra string) string {
	u := url.URL{Scheme: "file", Opaque: (&url.URL{Path: path}).EscapedPath()}
	// Wait for another writer (the app or the migrator) instead of failing.
	u.RawQuery = "_pragma=busy_timeout(10000)&_pragma=foreign_keys(1)" + extra
	return u.String()
}

// Open opens an existing database for the server. It never creates the file:
// a wrong path must fail, not start an empty database.
func Open(ctx context.Context, path string) (*sql.DB, error) {
	conn, err := sql.Open("sqlite", dsn(path, "&mode=rw&_txlock=immediate"))
	if err != nil {
		return nil, fmt.Errorf("open database: %w", err)
	}
	if err := conn.PingContext(ctx); err != nil {
		conn.Close()
		return nil, fmt.Errorf("database %s: %w", path, err)
	}
	return conn, nil
}
