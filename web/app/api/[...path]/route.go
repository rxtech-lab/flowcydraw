package route

import (
	"context"
	"flowcydraw/internal/api"
	"net/http"
	"sync"
)

// Share the database, subscriptions and room feeds across all API requests.
// Retry initialization on the next request if the database was unavailable.
var (
	mu     sync.Mutex
	server *api.Server
)

func handler() (*api.Server, error) {
	mu.Lock()
	defer mu.Unlock()
	if server == nil {
		s, err := api.OpenConfigured()
		if err != nil {
			return nil, err
		}
		s.SubscribeRedis(context.Background())
		server = s
	}
	return server, nil
}

func serve(w http.ResponseWriter, r *http.Request) {
	s, err := handler()
	if err != nil {
		http.Error(w, "Database unavailable", http.StatusServiceUnavailable)
		return
	}
	s.ServeHTTP(w, r)
}

func GET(w http.ResponseWriter, r *http.Request)  { serve(w, r) }
func POST(w http.ResponseWriter, r *http.Request) { serve(w, r) }
