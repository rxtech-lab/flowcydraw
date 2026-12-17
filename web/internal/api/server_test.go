package api

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"flowcydraw/internal/migrations"
	"fmt"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

func opaque() string {
	b := make([]byte, 32)
	rand.Read(b)
	return base64.StdEncoding.EncodeToString(b)
}
func TestRoom(t *testing.T) {
	path := filepath.Join(t.TempDir(), "local.db")
	s, e := Open(path)
	if e != nil {
		t.Fatal(e)
	}
	defer s.DB.Close()
	if e = migrations.Apply(s.DB); e != nil {
		t.Fatal(e)
	}
	const room = "5clientroom000000000000"
	op := func(i int, route string, p Payload) (any, error) {
		p.Device = fmt.Sprintf("device000%d", i)
		p.Room = room
		return s.apply(context.Background(), fmt.Sprint(i), route, p)
	}
	call := func(i int, route string, p Payload) any {
		r, err := op(i, route, p)
		if err != nil {
			t.Fatalf("%d %s: %v", i, route, err)
		}
		return r
	}
	reject := func(i int, route string, p Payload) {
		if _, err := op(i, route, p); err == nil {
			t.Fatalf("unauthorized %s accepted", route)
		}
	}
	for i := 0; i < 7; i++ {
		call(i, "register", Payload{Pub: opaque()})
	}
	call(0, "create", Payload{Body: opaque(), Title: opaque(), Envelope: opaque()})
	invite := func() string { return call(0, "invite", Payload{}).(Result)["id"].(string) }
	id := invite()
	call(0, "revoke", Payload{ID: id})
	reject(1, "join", Payload{ID: id})
	id = invite()
	s.DB.Exec("UPDATE room_invites SET expires=0 WHERE id=?", id)
	reject(1, "join", Payload{ID: id})
	for i := 1; i <= 5; i++ {
		j := Payload{ID: invite()}
		call(i, "join", j)
		reject(6, "join", j)
		reject(i, "history", Payload{Seq: -1, Epoch: 1})
		role := "editor"
		if i == 5 {
			role = "viewer"
		}
		call(0, "approve", Payload{Role: role, Target: fmt.Sprintf("device000%d", i), Envelope: opaque(), Epoch: 1})
	}
	batch := Payload{Client: "client000000", Epoch: 1, ClientSeq: 1, Body: opaque()}
	reject(5, "append", batch)
	reject(6, "append", batch)
	reject(1, "append", Payload{Client: "client0000", ClientSeq: 1, Epoch: 1, Body: "text"})
	var wg sync.WaitGroup
	for i := 0; i < 5; i++ {
		wg.Go(func() {
			for j := 1; j <= 12; j++ {
				p := batch
				p.ClientSeq = int64(j)
				p.Body = opaque()
				first, err := op(i, "append", p)
				if err != nil {
					t.Error(err)
					return
				}
				second, err := op(i, "append", p)
				if err != nil || first.(Result)["seq"] != second.(Result)["seq"] {
					t.Error("duplicate submission mismatch")
					return
				}
			}
		})
	}
	wg.Wait()
	for i := 0; i < 5; i++ {
		out := call(i, "history", Payload{Epoch: 1, Seq: 10}).(Result)
		list := out["ops"].([]Result)
		if len(list) != 50 {
			t.Fatal("missing operations", len(list))
		}
		for n, item := range list {
			if item["seq"] != int64(11+n) {
				t.Error("nonconsecutive sequence")
			}
		}
	}
	call(0, "remove", Payload{Target: "device0004"})
	reject(4, "state", Payload{})
	reject(4, "append", batch)
	reject(1, "append", batch)
	rekey := Payload{Body: opaque(), Title: opaque(), Seq: 60, Epoch: 2, Envelopes: map[string]string{}}
	reject(0, "rotate", rekey)
	for _, n := range []int{0, 1, 2, 3, 5} {
		rekey.Envelopes[fmt.Sprintf("device000%d", n)] = opaque()
	}
	call(0, "rotate", rekey)
	reject(1, "append", batch)
	batch.ClientSeq = 100
	batch.Epoch = 2
	reject(4, "append", batch)
	call(1, "append", batch)
	if v := call(1, "history", Payload{Epoch: 2, Seq: -1}).(Result); v["snapshot"] != rekey.Body || v["seq"] != int64(61) {
		t.Fatal("failed to recover")
	}
}
func TestSignedOut(t *testing.T) {
	t.Setenv("SESSION_SECRET", Token())
	s, e := Open(filepath.Join(t.TempDir(), "test.db"))
	if e != nil {
		t.Fatal(e)
	}
	defer s.DB.Close()
	for _, path := range []string{"/api/rooms", "/api/agent/usage", "/api/events", "/api/presence"} {
		r := httptest.NewRequest("GET", path, nil)
		w := httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if w.Code != 401 {
			t.Error("anonymous access")
		}
	}
	r := httptest.NewRequest("POST", "/api/rooms", strings.NewReader("{}"))
	r.Header.Set("Origin", "https://different.invalid")
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Error("foreign origin")
	}
}

func TestConfiguredDatabase(t *testing.T) {
	t.Setenv("TURSO_DATABASE_URL", "libsql://your-database.turso.io")
	t.Setenv("LOCAL_DATABASE_PATH", filepath.Join(t.TempDir(), "local.db"))
	t.Setenv("FLOWCY_ENV", "production")
	if server, err := OpenConfigured(); err == nil {
		server.DB.Close()
		t.Fatal("production must reject the development fallback")
	}
	t.Setenv("FLOWCY_ENV", "development")
	server, err := OpenConfigured()
	if err != nil {
		t.Fatal(err)
	}
	defer server.DB.Close()
	var mode string
	if err := server.DB.QueryRow("PRAGMA journal_mode").Scan(&mode); err != nil || mode != "wal" {
		t.Fatalf("journal mode %q, error %v", mode, err)
	}
}
