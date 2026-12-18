package api

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"flowcydraw/internal/migrations"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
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
	ownerPub, initialTitle := opaque(), opaque()
	call(0, "register", Payload{Pub: ownerPub})
	for i := 1; i < 7; i++ {
		call(i, "register", Payload{Pub: opaque()})
	}
	call(0, "create", Payload{Body: opaque(), Title: initialTitle, Envelope: opaque()})
	invite := func() string { return call(0, "invite", Payload{}).(Result)["id"].(string) }
	checkLink := func(id string, active bool) {
		t.Helper()
		if call(0, "state", Payload{ID: id}).(Result)["invitationActive"] != active {
			t.Fatalf("expected invitationActive=%v", active)
		}
	}
	id := invite()
	checkLink(id, true)
	call(0, "revoke", Payload{ID: id})
	checkLink(id, false)
	reject(1, "join", Payload{ID: id})
	id = invite()
	s.DB.Exec("UPDATE room_invites SET expires=0 WHERE id=?", id)
	checkLink(id, false)
	reject(1, "join", Payload{ID: id})
	reserved := invite()
	// Previewing the invitation in the owner's browser must leave it available
	// for the new device that follows it later.
	call(0, "join", Payload{ID: reserved})
	id = invite()
	cursor := call(0, "rooms", Payload{}).([]Result)[0]["updated"].(int64)
	call(6, "join", Payload{ID: id})
	if row := call(6, "rooms", Payload{}).([]Result)[0]; row["role"] != "pending" ||
		row["title"] != nil || row["owner"] != nil || row["envelope"] != nil {
		t.Fatal("pending device received protected room metadata")
	}
	checkLink(id, false)
	checkLink(reserved, true)
	if changes := call(0, "rooms", Payload{Seq: cursor, ID: room}).([]Result); len(changes) != 1 {
		t.Fatal("the owner's incremental room listing missed a join request")
	}
	reject(6, "decline", Payload{Target: "device0006"})
	reject(0, "remove", Payload{Target: "device0006"})
	call(0, "decline", Payload{Target: "device0006"})
	reject(0, "remove", Payload{Target: "device0006"})
	reject(6, "state", Payload{})
	reject(6, "join", Payload{ID: id})
	for i := 1; i <= 5; i++ {
		j := Payload{ID: reserved}
		if i > 1 {
			j.ID = invite()
		}
		call(i, "join", j)
		call(i, "join", j)
		reject(6, "join", j)
		reject(i, "history", Payload{Seq: -1, Epoch: 1})
		if i == 2 {
			reject(1, "decline", Payload{Target: "device0002"})
			state := call(1, "state", Payload{ID: reserved}).(Result)
			if _, ok := state["invitationActive"]; ok {
				t.Fatal("non-owner received invitation status")
			}
			members := state["members"].([]Result)
			if len(members) != 2 {
				t.Fatal("pending requests should only appear to the owner")
			}
		}
		role := "editor"
		if i == 5 {
			role = "viewer"
		}
		envelope := opaque()
		call(0, "approve", Payload{Role: role, Target: fmt.Sprintf("device000%d", i), Envelope: envelope, Epoch: 1})
		if row := call(i, "rooms", Payload{}).([]Result)[0]; row["role"] != role || row["epoch"] != int64(1) ||
			row["title"] != initialTitle || row["owner"] != ownerPub || row["envelope"] != envelope {
			t.Fatal("approved member could not recover their room title from the library")
		}
	}
	reject(0, "decline", Payload{Target: "device0001"})
	title := call(0, "state", Payload{}).(Result)["title"].(string)
	rename := Payload{Epoch: 1, PreviousTitle: title, Title: opaque()}
	reject(1, "rename", rename)
	reject(5, "rename", rename)
	reject(0, "rename", Payload{Epoch: 1, PreviousTitle: title, Title: "plain text"})
	cursor = call(1, "rooms", Payload{}).([]Result)[0]["updated"].(int64)
	call(0, "rename", rename)
	if changes := call(1, "rooms", Payload{Seq: cursor, ID: room}).([]Result); len(changes) != 1 || changes[0]["title"] != rename.Title {
		t.Fatal("the member's incremental room listing missed the rename")
	}
	conflict := func(p Payload) {
		t.Helper()
		if _, err := op(0, "rename", p); err != roomConflict {
			t.Fatalf("expected rename conflict, got %v", err)
		}
	}
	conflict(Payload{Epoch: 1, PreviousTitle: title, Title: opaque()})
	nextTitle := Payload{Epoch: 1, PreviousTitle: rename.Title, Title: opaque()}
	conflict(Payload{Epoch: 0, PreviousTitle: rename.Title, Title: nextTitle.Title})
	if state := call(5, "state", Payload{}).(Result); state["title"] != rename.Title || state["seq"] != int64(0) {
		t.Fatal("rename must update the shared title without advancing the drawing sequence")
	}
	var rev int
	if err := s.DB.QueryRow("SELECT rev FROM room_metadata WHERE room_id=?", room).Scan(&rev); err != nil || rev != 2 {
		t.Fatalf("expected exactly one title revision, got %d: %v", rev, err)
	}
	batch := Payload{Client: "client000000", Epoch: 1, ClientSeq: 1, Body: opaque()}
	reject(5, "append", batch)
	reject(6, "append", batch)
	reject(1, "append", Payload{Client: "client0000", ClientSeq: 1, Epoch: 1, Body: "text"})
	var wg sync.WaitGroup
	for i := 0; i < 5; i++ {
		wg.Go(func() {
			for j := 1; j <= 24; j++ {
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
		if len(list) != 100 {
			t.Fatal("missing operations", len(list))
		}
		next := call(i, "history", Payload{Epoch: 1, Seq: list[len(list)-1]["seq"].(int64)}).(Result)
		list = append(list, next["ops"].([]Result)...)
		if len(list) != 110 {
			t.Fatal("missing second page of operations", len(list))
		}
		for n, item := range list {
			if item["seq"] != int64(11+n) {
				t.Error("nonconsecutive sequence")
			}
		}
	}
	call(0, "remove", Payload{Target: "device0004"})
	conflict(nextTitle)
	reject(4, "state", Payload{})
	reject(4, "append", batch)
	reject(1, "append", batch)
	rekey := Payload{Body: opaque(), Title: opaque(), Seq: 120, Epoch: 2, Envelopes: map[string]string{}}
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
	if v := call(1, "history", Payload{Epoch: 2, Seq: -1}).(Result); v["snapshot"] != rekey.Body || v["seq"] != int64(121) {
		t.Fatal("failed to recover")
	}
}

func TestFullRoomLibrary(t *testing.T) {
	s, err := Open(filepath.Join(t.TempDir(), "library.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.DB.Close()
	call := func(route string, p Payload) any {
		t.Helper()
		p.Device = "device001"
		result, err := s.apply(t.Context(), "owner", route, p)
		if err != nil {
			t.Fatal(err)
		}
		return result
	}
	call("register", Payload{Pub: opaque()})
	for i := range 101 {
		call("create", Payload{Room: fmt.Sprintf("shared-room-%04d", i), Title: opaque(), Body: opaque(), Envelope: opaque()})
	}
	all := call("rooms", Payload{}).([]Result)
	if len(all) != 101 {
		t.Fatalf("full library returned %d rooms", len(all))
	}
	first := call("rooms", Payload{Seq: 1}).([]Result)
	if len(first) != 100 {
		t.Fatalf("incremental listing returned %d rooms", len(first))
	}
	last := first[len(first)-1]
	next := call("rooms", Payload{Seq: last["updated"].(int64), ID: last["id"].(string)}).([]Result)
	if len(next) != 1 || next[0]["id"] != all[100]["id"] {
		t.Fatal("missing final room after cursor")
	}
}

// The native app uses a signed bearer, while the browser uses a sealed OAuth
// cookie. Keep both credentials for the server restart and retry a queued edit.
func testCrossClientRoom(t *testing.T, bearer string, cookie *http.Cookie, jwksURL string) {
	path := filepath.Join(t.TempDir(), "room.db")
	open := func() *Server {
		s, err := Open(path)
		if err != nil {
			t.Fatal(err)
		}
		s.accessVerifier = newAccessVerifier(jwksURL)
		return s
	}
	s := open()
	defer func() { s.DB.Close() }()
	const room, mac, web = "shared-room-00001", "mac-device", "web-device"
	sendAs := func(session, device, route string, data Result) *httptest.ResponseRecorder {
		t.Helper()
		data["room"], data["device"] = room, device
		raw, err := json.Marshal(data)
		if err != nil {
			t.Fatal(err)
		}
		req := httptest.NewRequest("POST", "/api/"+route, bytes.NewReader(raw))
		req.Header.Set("Content-Type", "application/json")
		if session == mac {
			req.Header.Set("Authorization", "Bearer "+bearer)
		} else {
			req.Header.Set("Origin", s.Root)
			req.AddCookie(cookie)
		}
		w := httptest.NewRecorder()
		s.ServeHTTP(w, req)
		return w
	}
	send := func(device, route string, data Result) *httptest.ResponseRecorder {
		return sendAs(device, device, route, data)
	}
	post := func(device, route string, data Result) Result {
		t.Helper()
		w := send(device, route, data)
		var result Result
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &result) != nil {
			t.Fatalf("%s %s: %d %s", device, route, w.Code, w.Body)
		}
		return result
	}
	pub, snapshot, edit, key := opaque(), opaque(), opaque(), opaque()
	post(mac, "register", Result{"pub": opaque()})
	post(web, "register", Result{"pub": pub})
	initialTitle, renamed := opaque(), opaque()
	post(mac, "create", Result{"body": snapshot, "title": initialTitle, "envelope": opaque()})
	invite := post(mac, "invite", Result{})

	// Subscribe before redeeming the link. No drawing edit should be needed
	// for the owner to receive the approval request.
	server := httptest.NewServer(s)
	defer server.Close()
	req, err := http.NewRequest("GET", server.URL+"/api/events?room="+room+"&device="+mac, nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+bearer)
	stream, err := (&http.Client{Timeout: 5 * time.Second}).Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer stream.Body.Close()
	lines := bufio.NewScanner(stream.Body)
	await := func(hint string) {
		t.Helper()
		for lines.Scan() {
			if lines.Text() == "data: "+hint {
				return
			}
		}
		t.Fatalf("missing room event %q: %v", hint, lines.Err())
	}
	await("0")
	post(web, "join", Result{"id": invite["id"]})
	await("members")
	if state := post(web, "state", Result{}); len(state) != 1 || state["role"] != "pending" {
		t.Fatal("web guest obtained room data before approval")
	}
	members := post(mac, "state", Result{})["members"].([]any)
	if !slices.ContainsFunc(members, func(entry any) bool {
		m := entry.(map[string]any)
		return m["device"] == mac && m["name"] == "Mia"
	}) {
		t.Fatal("missing native owner's verified username")
	}
	if !slices.ContainsFunc(members, func(entry any) bool {
		m := entry.(map[string]any)
		return m["device"] == web && m["user_id"] == "alice" && m["name"] == "Alice Chen" && m["pub"] == pub && m["role"] == "pending"
	}) {
		t.Fatal("Mac owner did not receive web guest's pending key")
	}
	post(mac, "approve", Result{"epoch": 1, "role": "editor", "target": web, "envelope": key})
	await("members")
	// A second owner tab may still show the request after the first answered.
	for _, route := range []string{"approve", "decline"} {
		if w := send(mac, route, Result{"epoch": 1, "role": "viewer", "target": web, "envelope": opaque()}); w.Code != http.StatusConflict {
			t.Fatalf("stale %s returned %d", route, w.Code)
		}
	}
	post(mac, "rename", Result{"epoch": 1, "previousTitle": initialTitle, "title": renamed})
	await("members")
	batch := Result{"client": "web-client", "clientSeq": 1, "epoch": 1, "body": edit}
	post(web, "append", batch)
	await("1")
	stream.Body.Close()
	server.Close()
	s.DB.Close()
	s = open()
	if state := post(web, "state", Result{}); state["role"] != "editor" || state["envelope"] != key || state["title"] != renamed {
		t.Fatal("approval or rename did not survive reconnect")
	}
	post(web, "append", batch)
	history := post(mac, "history", Result{"epoch": 1, "seq": -1})
	ops := history["ops"].([]any)
	if history["snapshot"] != snapshot || len(ops) != 1 || ops[0].(map[string]any)["body"] != edit {
		t.Fatal("reconnect did not restore snapshot and exactly one queued edit")
	}

	// Only an authorization error should discard the guest's offline copy.
	// A signed-in account change must leave another account's queued edits
	// intact until its owner signs back in.
	for _, route := range []string{"state", "history", "append"} {
		if w := sendAs(mac, web, route, batch); w.Code != http.StatusUnauthorized {
			t.Fatalf("wrong account %s returned %d", route, w.Code)
		}
	}
	batch["epoch"] = 0
	for _, route := range []string{"append", "history", "snapshot", "asset"} {
		if w := send(web, route, batch); w.Code != http.StatusConflict {
			t.Fatalf("outdated %s returned %d", route, w.Code)
		}
	}
	// A missing snapshot or key is a server-side recovery failure. Membership
	// is still valid, so the client should retain its offline copy.
	if _, err := s.DB.Exec("DELETE FROM scene_snapshots WHERE room_id=?", room); err != nil {
		t.Fatal(err)
	}
	if w := send(web, "history", Result{"epoch": 1, "seq": -1}); w.Code != http.StatusServiceUnavailable {
		t.Fatalf("missing snapshot returned %d", w.Code)
	}
	if _, err := s.DB.Exec("DELETE FROM room_keys WHERE room_id=? AND device=?", room, web); err != nil {
		t.Fatal(err)
	}
	if w := send(web, "state", Result{}); w.Code != http.StatusServiceUnavailable {
		t.Fatalf("missing key returned %d", w.Code)
	}
	post(mac, "remove", Result{"target": web})
	if w := send(web, "state", Result{}); w.Code != http.StatusForbidden {
		t.Fatalf("revoked access returned %d", w.Code)
	}
	// Shadow the membership table on this test connection to fail the read.
	if _, err := s.DB.Exec("CREATE TEMP TABLE room_members (unavailable TEXT)"); err != nil {
		t.Fatal(err)
	}
	if w := send(web, "state", Result{}); w.Code != http.StatusServiceUnavailable {
		t.Fatalf("failed database read returned %d", w.Code)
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
