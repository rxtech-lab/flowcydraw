package api

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strconv"
	"time"
)

// Next Go routes support streaming HTTP but cannot upgrade to WebSockets.
// Send only refresh hints and encrypted cursors. Read membership using state.
func (s *Server) live(w http.ResponseWriter, r *http.Request, session Session, route string) {
	user := session.User
	if origin := r.Header.Get("Origin"); origin != "" && origin != s.Root {
		http.Error(w, "Origin denied", http.StatusForbidden)
		return
	}
	var p Payload
	if route == "presence" {
		if r.Method != "POST" || json.NewDecoder(http.MaxBytesReader(w, r.Body, 8192)).Decode(&p) != nil || len(p.Body) > 4096 || !sealed(p.Body) {
			http.Error(w, "Invalid presence", http.StatusBadRequest)
			return
		}
	} else {
		if r.Method != "GET" {
			http.Error(w, "GET required", http.StatusMethodNotAllowed)
			return
		}
		p.Device, p.Room = r.URL.Query().Get("device"), r.URL.Query().Get("room")
	}
	check := func() (int64, error) {
		var seq int64
		err := s.DB.QueryRowContext(r.Context(), "SELECT r.seq FROM rooms r JOIN room_members m ON r.id=m.room_id WHERE r.id=? AND m.device=? AND m.user_id=? AND m.role!='pending' AND r.deleted IS NULL", p.Room, p.Device, user).Scan(&seq)
		return seq, err
	}
	seq, err := check()
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			http.Error(w, "Denied", http.StatusForbidden)
		} else {
			http.Error(w, "Database unavailable", http.StatusServiceUnavailable)
		}
		return
	}
	if route == "presence" {
		s.notify(p.Room, []byte("p:"+p.Body))
		write(w, Result{"ok": true})
		return
	}

	ch := make(chan []byte, 16)
	s.mu.Lock()
	if s.feeds[p.Room] == nil {
		s.feeds[p.Room] = map[chan []byte]bool{}
	}
	s.feeds[p.Room][ch] = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		delete(s.feeds[p.Room], ch)
		if len(s.feeds[p.Room]) == 0 {
			delete(s.feeds, p.Room)
		}
		s.mu.Unlock()
	}()
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("X-Accel-Buffering", "no")
	w.Header().Set("Cache-Control", "no-store, no-transform")
	controller := http.NewResponseController(w)
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	data := []byte(strconv.FormatInt(seq, 10))
	for {
		if _, err := fmt.Fprintf(w, "data: %s\n\n", data); err != nil || controller.Flush() != nil {
			return
		}
		select {
		case <-r.Context().Done():
			return
		case data = <-ch:
		case <-tick.C:
			current, err := s.verifyLiveSession(r, session)
			seq, checkErr := check()
			if err != nil || current.User != user || checkErr != nil {
				return
			}
			session = current
			data = []byte(strconv.FormatInt(seq, 10))
		}
	}
}
