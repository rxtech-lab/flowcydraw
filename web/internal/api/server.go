package api

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"

	"flowcydraw/internal/migrations"

	"github.com/coreos/go-oidc/v3/oidc"
	"github.com/redis/go-redis/v9"
	"github.com/tursodatabase/libsql-client-go/libsql"
	_ "modernc.org/sqlite"
)

type Server struct {
	DB             *sql.DB
	Root           string
	Cache          *redis.Client
	clientID       string
	accessVerifier *oidc.IDTokenVerifier
	mu             sync.Mutex
	feeds          map[string]map[chan []byte]bool
	refreshMu      sync.Mutex
	refreshing     map[string]*refreshCall
	endpoints      map[string]string
}
type Result map[string]any
type Payload struct {
	profileName                                                        string // Set only from the authenticated session.
	Room, Device, Pub, Title, Envelope, Body, Role, Target, Client, ID string
	PreviousTitle                                                      string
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
		d, e = sql.Open("sqlite", path+"?_pragma=busy_timeout(5000)&_pragma=journal_mode(WAL)&_txlock=immediate")
		if e != nil {
			return nil, e
		}
		d.SetMaxOpenConns(1)
	}
	if e = migrations.Apply(d); e != nil {
		d.Close()
		return nil, e
	}
	s := &Server{DB: d, Root: os.Getenv("NEXT_PUBLIC_APP_URL"), feeds: map[string]map[chan []byte]bool{}}
	s.clientID = os.Getenv("FLOWCY_CLIENT_ID")
	if s.clientID == "" || s.clientID == "replace_me" {
		s.clientID = publicClientID
	}
	s.accessVerifier = newAccessVerifier(rxAuthIssuer + "/.well-known/jwks.json")
	if s.Root == "" {
		s.Root = "http://localhost:3000"
	}
	return s, nil
}

var (
	denied       = errors.New("access denied")
	wrongSession = errors.New("device requires its registered account")
	roomConflict = errors.New("room state changed")
)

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
	session, err := s.authenticate(w, r)
	user := session.User
	if err != nil || user == "" {
		if errors.Is(err, errRefreshTransient) {
			http.Error(w, "Account provider unavailable", http.StatusServiceUnavailable)
		} else {
			http.Error(w, "Sign in required", http.StatusUnauthorized)
		}
		return
	}
	if route == "me" {
		me := Result{"user": user}
		if session.Picture != "" {
			me["picture"] = session.Picture
		}
		write(w, me)
		return
	}
	if strings.HasPrefix(route, "agent/") {
		s.agent(w, r, route, session)
		return
	}
	if route == "events" || route == "presence" {
		s.live(w, r, session, route)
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
	if route == "register" {
		p.profileName = session.roomName(r.Context())
	}
	result, err := s.apply(r.Context(), user, route, p)
	if err != nil {
		switch {
		case errors.Is(err, wrongSession):
			http.Error(w, "Sign in required", http.StatusUnauthorized)
		case errors.Is(err, denied):
			http.Error(w, "Access denied", http.StatusForbidden)
		case errors.Is(err, roomConflict):
			http.Error(w, "Refresh room state", http.StatusConflict)
		default:
			http.Error(w, "Service unavailable", http.StatusServiceUnavailable)
		}
		return
	}
	write(w, result)
}

// A missing invite or membership denies access. Once membership is
// established, missing data must be retryable or clients may purge offline work.
func accessError(err error) error {
	if errors.Is(err, sql.ErrNoRows) {
		return denied
	}
	return err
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
		run("INSERT INTO users(id,name) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name WHERE excluded.name!='' AND users.name!=excluded.name", user, p.profileName)
		run("INSERT OR IGNORE INTO devices VALUES(?,?,?)", p.Device, user, p.Pub)
		if e != nil {
			return nil, e
		}
	}
	var pub string
	if err := tx.QueryRow("SELECT pub FROM devices WHERE id=? AND user_id=?", p.Device, user).Scan(&pub); err != nil {
		// A different tab can replace the login cookie while this device still
		// has unsent edits. Only a verified device can infer revocation from 403.
		if route != "register" && errors.Is(err, sql.ErrNoRows) {
			return nil, wrongSession
		}
		return nil, accessError(err)
	}
	if route == "register" {
		if p.Pub != pub {
			return nil, denied
		}
		return finish(Result{"user": user, "name": p.profileName})
	}
	if route == "rooms" {
		// A library can unwrap approved titles without fetching each drawing's
		// full membership and history. Pending devices only see a placeholder.
		query := `SELECT r.id,r.seq,r.epoch,r.updated,m.role,k.envelope,t.title,d.pub AS owner
			FROM rooms r JOIN room_members m ON r.id=m.room_id
			LEFT JOIN room_keys k ON k.room_id=r.id AND k.device=m.device AND k.epoch=r.epoch AND m.role!='pending'
			LEFT JOIN room_metadata t ON t.room_id=r.id AND m.role!='pending'
			LEFT JOIN room_members o ON o.room_id=r.id AND o.role='owner' AND m.role!='pending'
			LEFT JOIN devices d ON d.id=o.device
			WHERE m.device=? AND r.deleted IS NULL AND (r.updated>? OR (r.updated=? AND r.id>?))
			ORDER BY r.updated,r.id`
		// Library views request the full index. Only incremental readers pass a cursor.
		if p.Seq != 0 || p.ID != "" {
			query += " LIMIT 100"
		}
		return rows(tx, query, p.Device, p.Seq, p.Seq, p.ID)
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
		res, err := tx.Exec("INSERT INTO rooms(id,owner,updated) VALUES(?,?,?) ON CONFLICT(id) DO NOTHING", p.Room, user, now)
		if err != nil {
			return nil, err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return nil, roomConflict
		}
		run("INSERT INTO room_members VALUES(?,?,?,'owner')", p.Room, user, p.Device)
		run("INSERT INTO room_keys VALUES(?,?,1,?)", p.Room, p.Device, p.Envelope)
		run("INSERT INTO room_metadata VALUES(?,?,1)", p.Room, p.Title)
		run("INSERT INTO scene_snapshots VALUES(?,0,1,?)", p.Room, p.Body)
		return finish(Result{"room": p.Room})
	}
	finishEvent := func(reply Result) (any, error) {
		run("INSERT INTO room_events VALUES(?,?,?,?,?)", Token(), p.Room, p.Target, route, now)
		run("UPDATE rooms SET updated=max(updated+1,?) WHERE id=?", now, p.Room)
		result, err := finish(reply)
		if err == nil {
			// Membership and title changes don't advance the drawing sequence. Prompt
			// connected editors to refetch their role-filtered state after commit.
			switch route {
			case "join", "approve", "decline", "remove", "rotate", "rename", "delete":
				s.notify(p.Room, []byte("members"))
			}
		}
		return result, err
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
			return nil, accessError(err)
		}
		res, err = tx.Exec("INSERT OR IGNORE INTO room_members VALUES(?,?,?,'pending')", p.Room, user, p.Device)
		if err != nil {
			return nil, err
		}
		reply := Result{"room": p.Room}
		if n, _ := res.RowsAffected(); n == 0 {
			// An existing member can open the link without claiming a fresh
			// invitation. The deferred rollback restores its redemption state.
			return reply, nil
		}
		p.Target = p.Device
		return finishEvent(reply)
	}
	var role string
	var seq, epoch, paused int64
	if err := tx.QueryRow("SELECT m.role,r.seq,r.epoch,r.paused FROM rooms r JOIN room_members m ON m.room_id=r.id WHERE r.id=? AND m.device=? AND r.deleted IS NULL", p.Room, p.Device).Scan(&role, &seq, &epoch, &paused); err != nil {
		return nil, accessError(err)
	}
	owner := role == "owner"
	if route == "state" {
		if role == "pending" {
			return Result{"role": role}, nil
		}
		var envelope, title string
		if err := tx.QueryRow("SELECT k.envelope,t.title FROM room_keys k JOIN room_metadata t ON t.room_id=k.room_id WHERE k.room_id=? AND k.epoch=? AND k.device=?", p.Room, epoch, p.Device).Scan(&envelope, &title); err != nil {
			return nil, err
		}
		members, err := rows(tx, "SELECT m.device,m.user_id,CASE WHEN u.name!=u.id THEN u.name ELSE '' END AS name,m.role,d.pub FROM room_members m JOIN users u ON u.id=m.user_id JOIN devices d ON d.id=m.device WHERE m.room_id=? AND (m.role!='pending' OR ?=1)", p.Room, owner)
		state := Result{"seq": seq, "paused": paused, "role": role, "epoch": epoch, "title": title, "envelope": envelope, "members": members}
		// Check only the link the owner is displaying. A join on another
		// invitation must not retire this one or reveal any invitation tokens.
		if err == nil && owner && p.ID != "" {
			var available bool
			err = tx.QueryRow("SELECT EXISTS(SELECT 1 FROM room_invites WHERE id=? AND room_id=? AND redeemed IS NULL AND revoked=0 AND expires>?)", p.ID, p.Room, now).Scan(&available)
			state["invitationActive"] = available
		}
		return state, err
	}
	if role == "pending" {
		return nil, denied
	}
	if route == "history" {
		if p.Epoch != epoch {
			return nil, roomConflict
		}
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
	if route == "asset" {
		if p.Epoch != epoch || paused != 0 {
			return nil, roomConflict
		}
		return s.asset(ctx, p, role)
	}
	if role == "viewer" {
		return nil, denied
	}
	switch route {
	case "append":
		if p.Epoch != epoch || paused != 0 {
			return nil, roomConflict
		}
		if !sealed(p.Body) || len(p.Client) > 128 || len(p.Client) < 8 || p.ClientSeq < 1 {
			return nil, denied
		}
		var existing int64
		if err := tx.QueryRow("SELECT seq FROM scene_operations WHERE room_id=? AND client_id=? AND client_seq=?", p.Room, p.Device+"/"+p.Client, p.ClientSeq).Scan(&existing); err == nil {
			return Result{"seq": existing}, nil
		} else if !errors.Is(err, sql.ErrNoRows) {
			return nil, err
		}
		if err := tx.QueryRow("UPDATE rooms SET seq=seq+1,updated=max(updated+1,?) WHERE id=? AND epoch=? AND paused=0 RETURNING seq", now, p.Room, epoch).Scan(&seq); err != nil {
			return nil, err
		}
		run("INSERT INTO scene_operations VALUES(?,?,?,?,?,?)", p.Room, seq, p.Device+"/"+p.Client, p.ClientSeq, epoch, p.Body)
		result, err := finish(Result{"seq": seq})
		if err == nil {
			s.notify(p.Room, []byte(strconv.FormatInt(seq, 10)))
		}
		return result, err
	case "snapshot":
		if seq != p.Seq || epoch != p.Epoch || paused != 0 {
			return nil, roomConflict
		}
		if !sealed(p.Body) {
			return nil, denied
		}
		run("INSERT OR IGNORE INTO scene_snapshots VALUES(?,?,?,?)", p.Room, seq, epoch, p.Body)
	default:
		if !owner {
			return nil, denied
		}
		switch route {
		case "rename":
			if p.Epoch != epoch || paused != 0 {
				return nil, roomConflict
			}
			if !sealed(p.Title) {
				return nil, denied
			}
			res, err := tx.Exec("UPDATE room_metadata SET title=?,rev=rev+1 WHERE room_id=? AND title=?", p.Title, p.Room, p.PreviousTitle)
			if err != nil {
				return nil, err
			}
			if n, _ := res.RowsAffected(); n != 1 {
				return nil, roomConflict
			}
		case "invite":
			id := Token()
			run("INSERT INTO room_invites(id,room_id,expires) VALUES(?,?,?)", id, p.Room, now+3600000)
			return finish(Result{"id": id})
		case "revoke":
			run("UPDATE room_invites SET revoked=1 WHERE id=? AND room_id=?", p.ID, p.Room)
		case "approve":
			if epoch != p.Epoch || paused != 0 {
				return nil, roomConflict
			}
			if !sealed(p.Envelope) || (p.Role != "editor" && p.Role != "viewer") {
				return nil, denied
			}
			res, err := tx.Exec("UPDATE room_members SET role=? WHERE room_id=? AND device=? AND role='pending'", p.Role, p.Room, p.Target)
			if err != nil {
				return nil, err
			}
			if n, _ := res.RowsAffected(); n != 1 {
				return nil, roomConflict
			}
			run("INSERT INTO room_keys VALUES(?,?,?,?)", p.Room, p.Target, epoch, p.Envelope)
		case "decline":
			// A pending device never received a key. Reject it without pausing
			// active editors or invalidating invitations for other devices.
			res, err := tx.Exec("DELETE FROM room_members WHERE room_id=? AND device=? AND role='pending'", p.Room, p.Target)
			if err != nil {
				return nil, err
			}
			if n, _ := res.RowsAffected(); n != 1 {
				return nil, roomConflict
			}
			run("UPDATE room_invites SET revoked=1 WHERE room_id=? AND redeemed=?", p.Room, p.Target)
		case "remove":
			res, err := tx.Exec("DELETE FROM room_members WHERE room_id=? AND device=? AND role IN ('editor','viewer')", p.Room, p.Target)
			if err != nil {
				return nil, err
			}
			if n, _ := res.RowsAffected(); n != 1 {
				return nil, roomConflict
			}
			run("UPDATE room_invites SET revoked=1 WHERE room_id=?", p.Room)
			run("UPDATE rooms SET paused=1 WHERE id=?", p.Room)
		case "rotate":
			if paused != 1 || seq != p.Seq || epoch+1 != p.Epoch {
				return nil, roomConflict
			}
			if !sealed(p.Body) || !sealed(p.Title) {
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
	return finishEvent(Result{"ok": true})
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
func (s *Server) SubscribeRedis(ctx context.Context) {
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
