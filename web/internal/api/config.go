package api

import (
	"errors"
	"os"
	"strings"
)

func OpenConfigured() (*Server, error) {
	path := os.Getenv("TURSO_DATABASE_URL")
	if os.Getenv("FLOWCY_ENV") == "production" {
		token := os.Getenv("TURSO_AUTH_TOKEN")
		if !strings.HasPrefix(path, "libsql://") || strings.Contains(path, "your-database.turso.io") || token == "" || token == "replace_me" {
			return nil, errors.New("Production requires a configured shared Turso database")
		}
		if !strings.HasPrefix(os.Getenv("NEXT_PUBLIC_APP_URL"), "https://") || len(os.Getenv("SESSION_SECRET")) < 32 {
			return nil, errors.New("Production requires a public HTTPS origin and session secret")
		}
	}
	if path == "" || strings.Contains(path, "your-database.turso.io") {
		path = os.Getenv("LOCAL_DATABASE_PATH")
		if path == "" {
			path = "flowcydraw.db"
			if _, err := os.Stat("api/flowcydraw.db"); err == nil {
				path = "api/flowcydraw.db"
			}
		}
	}
	return Open(path)
}
