package service

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flowcydraw/api/migrations"
	"github.com/coder/websocket"
	_ "github.com/mattn/go-sqlite3"
	"github.com/redis/go-redis/v9"
	"github.com/tursodatabase/libsql-client-go/libsql"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

type Server struct {
	DB       *sql.DB
	Root     string
	Cache    *redis.Client
	mu       sync.Mutex
	feeds    map[string]map[chan []byte]bool
	draining <-chan struct{}
	sockets  sync.WaitGroup
	user     func(*http.Request) (string, string, error)
}
type Result map[string]any
type Payload struct {
	Room, Device, Pub, Title, Envelope, Body, Role, Target, Client, ID string
	Epoch, Seq, ClientSeq                                              int64
	Envelopes                                                          map[string]string
}

func Token() string {
	b := make([]byte, 24)
	if _, e := rand.Read(b); e != nil {
		panic(e)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}
func Open(path string) (*Server, error) {
	var d *sql.DB
	var e error
	if strings.HasPrefix(path, "libsql://") {
		c, err := libsql.NewConnector(path, libsql.WithAuthToken(os.Getenv("TURSO_AUTH_TOKEN")))
		if err != nil {
			return nil, err
		}
		d = sql.OpenDB(c)
	} else {
		d, e = sql.Open("sqlite3", path+"?_busy_timeout=5000&_journal_mode=WAL&_txlock=immediate")
		if e != nil {
			return nil, e
		}
		d.SetMaxOpenConns(1)
	}
	if e = migrations.Apply(d); e != nil {
		return nil, e
	}
	s := &Server{DB: d, Root: os.Getenv("NEXT_PUBLIC_APP_URL"), feeds: map[string]map[chan []byte]bool{}}
	if s.Root == "" {
		s.Root = "http://localhost:3000"
	}
	s.user = s.identity
	return s, nil
}

var denied = errors.New("access denied")

func write(w http.ResponseWriter, value any) {
	w.Header().Set("Content-Type", "application/json")
	json.NewEncoder(w).Encode(value)
}
func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	route := strings.TrimPrefix(r.URL.Path, "/api/")
	if route == "health" {
		if s.DB.PingContext(r.Context()) != nil {
			w.WriteHeader(503)
		} else {
			write(w, Result{"ok": true})
		}
		return
	}
	if r.Method != "GET" && r.Header.Get("Origin") != "" && r.Header.Get("Origin") != s.Root {
		http.Error(w, "Origin mismatch", 403)
		return
	}
	if route == "exchange" {
		s.exchange(w, r)
		return
	}
	if route == "login" || route == "callback" || route == "logout" {
		s.auth(w, r, route)
		return
	}
	user, token, err := s.user(r)
	if err != nil || user == "" {
		http.Error(w, "Sign in required", 401)
		return
	}
	if route == "me" {
		write(w, Result{"user": user})
		return
	}
	if strings.HasPrefix(route, "agent/") {
		s.agent(w, r, route, token)
		return
	}
	if strings.HasPrefix(route, "/ws/") {
		s.socket(w, r, user)
		return
	}
	if r.Method != "POST" || !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
		http.Error(w, "POST JSON required", 405)
		return
	}
	var p Payload
	if json.NewDecoder(http.MaxBytesReader(w, r.Body, 5<<20)).Decode(&p) != nil || len(p.Device) < 8 || len(p.Device) > 128 {
		http.Error(w, "Invalid request", 400)
		return
	}
	result, err := s.apply(r.Context(), user, route, p)
	if err != nil {
		if errors.Is(err, denied) || errors.Is(err, sql.ErrNoRows) {
			http.Error(w, "Access denied", 403)
		} else {
			http.Error(w, "Could not save this operation", 409)
		}
		return
	}
	write(w, result)
}
func sealed(body string) bool {
	b, e := base64.StdEncoding.DecodeString(body)
	return e == nil && len(b) >= 29
}
func rows(tx *sql.Tx, query string, args ...any) ([]Result, error) {
	r, e := tx.Query(query, args...)
	if e != nil {
		return nil, e
	}
	defer r.Close()
	cols, _ := r.Columns()
	out := []Result{}
	for r.Next() {
		values := make([]any, len(cols))
		ptrs := make([]any, len(cols))
		for i := range values {
			ptrs[i] = &values[i]
		}
		if e = r.Scan(ptrs...); e != nil {
			return nil, e
		}
		row := Result{}
		for i, k := range cols {
			v := values[i]
			if b, ok := v.([]byte); ok {
				v = string(b)
			}
			row[k] = v
		}
		out = append(out, row)
	}
	return out, r.Err()
}
func (s *Server) apply(ctx context.Context, user, route string, p Payload) (any, error) {
	tx, e := s.DB.BeginTx(ctx, nil)
	if e != nil {
		return nil, e
	}
	defer tx.Rollback()
	now := time.Now().UnixMilli()
	run := func(q string, args ...any) {
		if e == nil {
			_, e = tx.Exec(q, args...)
		}
	}
	finish := func(data any) (any, error) {
		if e != nil {
			return nil, e
		}
		if e = tx.Commit(); e != nil {
			return nil, e
		}
		return data, nil
	}
	if route == "register" {
		if b, err := base64.StdEncoding.DecodeString(p.Pub); err != nil || len(b) != 32 {
			return nil, denied
		}
		run("INSERT OR IGNORE INTO users VALUES(?,?)", user, user)
		run("INSERT OR IGNORE INTO devices VALUES(?,?,?)", p.Device, user, p.Pub)
	}
	var pub string
	if err := tx.QueryRow("SELECT pub FROM devices WHERE id=? AND user_id=?", p.Device, user).Scan(&pub); err != nil {
		return nil, denied
	}
	if route == "register" {
		if p.Pub != pub {
			return nil, denied
		}
		return finish(Result{"user": user})
	}
	if route == "rooms" {
		return rows(tx, "SELECT r.id,r.seq,r.epoch,r.updated,m.role,k.envelope,t.title FROM rooms r JOIN room_members m ON r.id=m.room_id LEFT JOIN room_keys k ON k.room_id=r.id AND k.device=m.device AND k.epoch=r.epoch LEFT JOIN room_metadata t ON t.room_id=r.id WHERE m.device=? AND r.deleted IS NULL AND (r.updated>? OR (r.updated=? AND r.id>?)) ORDER BY r.updated,r.id LIMIT 100", p.Device, p.Seq, p.Seq, p.ID)
	}
	tables := map[string]string{"collections": "user_collections", "links": "user_collection_memberships", "preferences": "user_project_preferences", "metadata-keys": "user_metadata_keys"}
	if t := tables[route]; t != "" {
		if p.Body == "" {
			return rows(tx, "SELECT id,body,rev FROM "+t+" WHERE user_id=? AND (rev>? OR (rev=? AND id>?)) ORDER BY rev,id LIMIT 100", user, p.Seq, p.Seq, p.ID)
		}
		if !sealed(p.Body) || p.ID == "" {
			return nil, denied
		}
		run("INSERT INTO "+t+" VALUES(?,?,?,?) ON CONFLICT(user_id,id) DO UPDATE SET body=excluded.body,rev=excluded.rev WHERE body!=excluded.body", user, p.ID, p.Body, now)
		return finish(Result{"ok": true})
	}
	if route == "create" {
		if !sealed(p.Title) || !sealed(p.Body) || !sealed(p.Envelope) || len(p.Room) < 16 || len(p.Room) > 80 {
			return nil, denied
		}
		run("INSERT INTO rooms(id,owner,updated) VALUES(?,?,?)", p.Room, user, now)
		run("INSERT INTO room_members VALUES(?,?,?,'owner')", p.Room, user, p.Device)
		run("INSERT INTO room_keys VALUES(?,?,1,?)", p.Room, p.Device, p.Envelope)
		run("INSERT INTO room_metadata VALUES(?,?,1)", p.Room, p.Title)
		run("INSERT INTO scene_snapshots VALUES(?,0,1,?)", p.Room, p.Body)
		return finish(Result{"room": p.Room})
	}
	if route == "join" {
		res, err := tx.Exec("UPDATE room_invites SET redeemed=? WHERE id=? AND (redeemed IS NULL OR redeemed=?) AND revoked=0 AND expires>?", p.Device, p.ID, p.Device, now)
		if err != nil {
			return nil, err
		}
		if n, _ := res.RowsAffected(); n != 1 {
			return nil, denied
		}
		if err = tx.QueryRow("SELECT i.room_id FROM room_invites i JOIN rooms r ON r.id=i.room_id WHERE i.id=? AND r.deleted IS NULL", p.ID).Scan(&p.Room); err != nil {
			return nil, denied
		}
		run("INSERT OR IGNORE INTO room_members VALUES(?,?,?,'pending')", p.Room, user, p.Device)
		return finish(Result{"room": p.Room})
	}
	var role string
	var seq, epoch, paused int64
	if err := tx.QueryRow("SELECT m.role,r.seq,r.epoch,r.paused FROM rooms r JOIN room_members m ON m.room_id=r.id WHERE r.id=? AND m.device=? AND r.deleted IS NULL", p.Room, p.Device).Scan(&role, &seq, &epoch, &paused); err != nil {
		return nil, denied
	}
	owner := role == "owner"
	if route == "state" {
		if role == "pending" {
			return Result{"role": role}, nil
		}
		var envelope, title string
		if err := tx.QueryRow("SELECT k.envelope,t.title FROM room_keys k JOIN room_metadata t ON t.room_id=k.room_id WHERE k.room_id=? AND k.epoch=? AND k.device=?", p.Room, epoch, p.Device).Scan(&envelope, &title); err != nil {
			return nil, denied
		}
		members, err := rows(tx, "SELECT m.device,m.user_id,m.role,d.pub FROM room_members m JOIN devices d ON d.id=m.device WHERE m.room_id=? AND (m.role!='pending' OR ?=1)", p.Room, owner)
		return Result{"seq": seq, "paused": paused, "role": role, "epoch": epoch, "title": title, "envelope": envelope, "members": members}, err
	}
	if role == "pending" {
		return nil, denied
	}
	if route == "history" && p.Epoch == epoch {
		var body string
		var start int64
		if p.Seq < 0 {
			if err := tx.QueryRow("SELECT seq,body FROM scene_snapshots WHERE room_id=? AND epoch=? ORDER BY seq DESC LIMIT 1", p.Room, epoch).Scan(&start, &body); err != nil {
				return nil, err
			}
			p.Seq = start
		}
		ops, err := rows(tx, "SELECT seq,body,client_id,client_seq FROM scene_operations WHERE room_id=? AND epoch=? AND seq>? ORDER BY seq LIMIT 100", p.Room, epoch, p.Seq)
		return Result{"seq": seq, "start": start, "snapshot": body, "ops": ops}, err
	}
	if route == "asset" && epoch == p.Epoch && paused == 0 {
		return s.asset(ctx, p, role)
	}
	if role == "viewer" {
		return nil, denied
	}
	switch route {
	case "append":
		if p.Epoch != epoch || paused != 0 || !sealed(p.Body) || len(p.Client) > 128 || len(p.Client) < 8 || p.ClientSeq < 1 {
			return nil, denied
		}
		var existing int64
		if tx.QueryRow("SELECT seq FROM scene_operations WHERE room_id=? AND client_id=? AND client_seq=?", p.Room, p.Device+"/"+p.Client, p.ClientSeq).Scan(&existing) == nil {
			return Result{"seq": existing}, nil
		}
		if err := tx.QueryRow("UPDATE rooms SET seq=seq+1,updated=? WHERE id=? AND epoch=? AND paused=0 RETURNING seq", now, p.Room, epoch).Scan(&seq); err != nil {
			return nil, err
		}
		run("INSERT INTO scene_operations VALUES(?,?,?,?,?,?)", p.Room, seq, p.Device+"/"+p.Client, p.ClientSeq, epoch, p.Body)
		result, err := finish(Result{"seq": seq})
		if err == nil {
			s.notify(p.Room, []byte(strconv.FormatInt(seq, 10)))
		}
		return result, err
	case "snapshot":
		if seq != p.Seq || epoch != p.Epoch || paused != 0 || !sealed(p.Body) {
			return nil, denied
		}
		run("INSERT OR IGNORE INTO scene_snapshots VALUES(?,?,?,?)", p.Room, seq, epoch, p.Body)
	default:
		if !owner {
			return nil, denied
		}
		switch route {
		case "invite":
			id := Token()
			run("INSERT INTO room_invites(id,room_id,expires) VALUES(?,?,?)", id, p.Room, now+3600000)
			return finish(Result{"id": id})
		case "revoke":
			run("UPDATE room_invites SET revoked=1 WHERE id=? AND room_id=?", p.ID, p.Room)
		case "approve":
			if epoch != p.Epoch || paused != 0 || !sealed(p.Envelope) || (p.Role != "editor" && p.Role != "viewer") {
				return nil, denied
			}
			res, err := tx.Exec("UPDATE room_members SET role=? WHERE room_id=? AND device=? AND role='pending'", p.Role, p.Room, p.Target)
			if err != nil {
				return nil, err
			}
			if n, _ := res.RowsAffected(); n != 1 {
				return nil, denied
			}
			run("INSERT INTO room_keys VALUES(?,?,?,?)", p.Room, p.Target, epoch, p.Envelope)
		case "remove":
			if p.Target == p.Device {
				return nil, denied
			}
			run("DELETE FROM room_members WHERE room_id=? AND device=? AND role!='owner'", p.Room, p.Target)
			run("UPDATE room_invites SET revoked=1 WHERE room_id=?", p.Room)
			run("UPDATE rooms SET paused=1 WHERE id=?", p.Room)
		case "rotate":
			if paused != 1 || seq != p.Seq || epoch+1 != p.Epoch || !sealed(p.Body) || !sealed(p.Title) {
				return nil, denied
			}
			members, err := rows(tx, "SELECT device FROM room_members WHERE room_id=? AND role!='pending'", p.Room)
			if err != nil {
				return nil, err
			}
			for _, member := range members {
				dev := member["device"].(string)
				env := p.Envelopes[dev]
				if !sealed(env) {
					return nil, denied
				}
				run("INSERT INTO room_keys VALUES(?,?,?,?)", p.Room, dev, p.Epoch, env)
			}
			run("UPDATE rooms SET paused=0,epoch=? WHERE id=?", p.Epoch, p.Room)
			run("UPDATE room_metadata SET title=?,rev=rev+1 WHERE room_id=?", p.Title, p.Room)
			run("INSERT INTO scene_snapshots VALUES(?,?,?,?)", p.Room, seq, p.Epoch, p.Body)
		case "delete":
			run("UPDATE rooms SET deleted=? WHERE id=?", now, p.Room)
		default:
			return nil, denied
		}
	}
	run("INSERT INTO room_events VALUES(?,?,?,?,?)", Token(), p.Room, p.Target, route, now)
	run("UPDATE rooms SET updated=? WHERE id=?", now, p.Room)
	return finish(Result{"ok": true})
}
func (s *Server) broadcast(room string, b []byte) {
	s.mu.Lock()
	defer s.mu.Unlock()
	for ch := range s.feeds[room] {
		select {
		case ch <- b:
		default:
		}
	}
}
func (s *Server) notify(room string, b []byte) {
	s.broadcast(room, b)
	if s.Cache != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 250*time.Millisecond)
		defer cancel()
		s.Cache.Publish(ctx, "draw:"+room, b)
	}
}
func (s *Server) WaitForSockets(ctx context.Context) {
	done := make(chan struct{})
	go func() { s.sockets.Wait(); close(done) }()
	select {
	case <-ctx.Done():
	case <-done:
	}
}
func (s *Server) Listen(ctx context.Context) {
	s.draining = ctx.Done()
	if url := os.Getenv("REDIS_URL"); url != "" {
		opts, e := redis.ParseURL(url)
		if e != nil {
			return
		}
		s.Cache = redis.NewClient(opts)
		go func() {
			sub := s.Cache.PSubscribe(ctx, "draw:*")
			defer sub.Close()
			for {
				select {
				case <-ctx.Done():
					return
				case m, ok := <-sub.Channel():
					if !ok {
						return
					}
					s.broadcast(strings.TrimPrefix(m.Channel, "draw:"), []byte(m.Payload))
				}
			}
		}()
	}
}
func (s *Server) socket(w http.ResponseWriter, r *http.Request, user string) {
	s.sockets.Add(1)
	defer s.sockets.Done()
	if r.Header.Get("Origin") != "" && r.Header.Get("Origin") != s.Root {
		http.Error(w, "Origin denied", 403)
		return
	}
	device, room := r.URL.Query().Get("device"), strings.TrimPrefix(r.URL.Path, "/ws/")
	check := func() (int64, bool) {
		var seq int64
		err := s.DB.QueryRow("SELECT r.seq FROM rooms r JOIN room_members m ON r.id=m.room_id WHERE r.id=? AND m.device=? AND m.user_id=? AND m.role!='pending' AND r.deleted IS NULL", room, device, user).Scan(&seq)
		return seq, err == nil
	}
	if _, ok := check(); !ok {
		http.Error(w, "Denied", 403)
		return
	}
	c, e := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if e != nil {
		return
	}
	defer c.CloseNow()
	c.SetReadLimit(4096)
	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	ch := make(chan []byte, 16)
	s.mu.Lock()
	if s.feeds[room] == nil {
		s.feeds[room] = map[chan []byte]bool{}
	}
	s.feeds[room][ch] = true
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		delete(s.feeds[room], ch)
		if len(s.feeds[room]) == 0 {
			delete(s.feeds, room)
		}
		s.mu.Unlock()
	}()
	go func() {
		defer cancel()
		for {
			_, b, err := c.Read(ctx)
			if err != nil {
				return
			}
			if sealed(string(b)) {
				s.notify(room, append([]byte("p:"), b...))
			}
		}
	}()
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	for {
		var data []byte
		select {
		case <-ctx.Done():
			return
		case <-s.draining:
			c.Close(websocket.StatusGoingAway, "Server restarting")
			return
		case data = <-ch:
		case <-tick.C:
			current, _, err := s.user(r)
			seq, ok := check()
			if err != nil || current != user || !ok {
				c.Close(websocket.StatusPolicyViolation, "Access ended")
				return
			}
			data = []byte(strconv.FormatInt(seq, 10))
		}
		wc, stop := context.WithTimeout(ctx, 2*time.Second)
		err := c.Write(wc, websocket.MessageText, data)
		stop()
		if err != nil {
			return
		}
	}
}
