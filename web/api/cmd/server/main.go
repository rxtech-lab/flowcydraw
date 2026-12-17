package main

import (
	"context"
	service "flowcydraw/api/internal"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

func main() {
	path := os.Getenv("TURSO_DATABASE_URL")
	if os.Getenv("FLOWCY_ENV") == "production" {
		token := os.Getenv("TURSO_AUTH_TOKEN")
		if !strings.HasPrefix(path, "libsql://") || strings.Contains(path, "your-database.turso.io") || token == "" || token == "replace_me" {
			log.Fatal("Production requires a configured shared Turso database")
		}
		if !strings.HasPrefix(os.Getenv("NEXT_PUBLIC_APP_URL"), "https://") || len(os.Getenv("SESSION_SECRET")) < 32 {
			log.Fatal("Production requires a public HTTPS origin and session secret")
		}
	}
	if path == "" || strings.Contains(path, "your-database.turso.io") {
		path = "flowcydraw.db"
	}
	srv, e := service.Open(path)
	if e != nil {
		log.Fatal("Database initialization failed")
	}
	defer srv.DB.Close()
	if len(os.Args) > 1 && os.Args[1] == "migrate" {
		return
	}
	port := os.Getenv("GO_API_PORT")
	if port == "" {
		port = "8080"
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	srv.Listen(ctx)
	server := http.Server{Addr: ":" + port, Handler: srv, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 90 * time.Second, MaxHeaderBytes: 64 << 10}
	stopped := make(chan struct{})
	go func() {
		defer close(stopped)
		<-ctx.Done()
		drain, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		if err := server.Shutdown(drain); err != nil {
			log.Print("HTTP drain deadline reached")
		}
		srv.WaitForSockets(drain)
	}()
	log.Print("Listening on " + port)
	if err := server.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		log.Fatal(err)
	}
	<-stopped
}
