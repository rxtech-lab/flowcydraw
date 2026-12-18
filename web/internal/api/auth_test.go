package api

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/oauth2"
)

func TestPublicClientSignIn(t *testing.T) {
	t.Setenv("SESSION_SECRET", Token())
	t.Setenv("FLOWCY_CLIENT_ID", "replace_me")
	t.Setenv("FLOWCY_CLIENT_SECRET", "replace_me")
	t.Setenv("NEXT_PUBLIC_APP_URL", "http://localhost:3000")
	s, err := Open(filepath.Join(t.TempDir(), "auth.db"))
	if err != nil {
		t.Fatal(err)
	}
	defer s.DB.Close()

	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	encode := base64.RawURLEncoding.EncodeToString
	sign := func(t *testing.T, claims Result) string {
		t.Helper()
		raw, err := json.Marshal(claims)
		if err != nil {
			t.Fatal(err)
		}
		body := encode([]byte(`{"alg":"RS256","kid":"test"}`)) + "." + encode(raw)
		hash := sha256.Sum256([]byte(body))
		sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, hash[:])
		if err != nil {
			t.Fatal(err)
		}
		return body + "." + encode(sig)
	}

	mux := http.NewServeMux()
	issuer := httptest.NewServer(mux)
	defer issuer.Close()
	t.Setenv("FLOWCY_ISSUER", issuer.URL)
	var keyRequests atomic.Int32
	mux.HandleFunc("/keys", func(w http.ResponseWriter, r *http.Request) {
		keyRequests.Add(1)
		write(w, Result{"keys": []Result{{
			"kty": "RSA", "kid": "test", "alg": "RS256", "n": encode(key.N.Bytes()), "e": "AQAB",
		}}})
	})
	mux.HandleFunc("/.well-known/openid-configuration", func(w http.ResponseWriter, r *http.Request) {
		write(w, Result{
			"issuer": issuer.URL, "authorization_endpoint": issuer.URL + "/authorize",
			"token_endpoint": issuer.URL + "/token", "jwks_uri": issuer.URL + "/keys",
		})
	})
	login := httptest.NewRecorder()
	s.ServeHTTP(login, httptest.NewRequest("GET", "/api/login?next=/room", nil))
	redirect, err := login.Result().Location()
	if err != nil {
		t.Fatal(err)
	}
	query := redirect.Query()
	if query.Get("client_id") != publicClientID || query.Get("code_challenge_method") != "S256" ||
		query.Get("code_challenge") == "" || query.Get("nonce") == "" || query.Get("state") == "" ||
		query.Get("redirect_uri") != s.Root+"/api/callback" {
		t.Fatal("invalid PKCE authorization request")
	}
	exp := time.Now().Add(time.Hour).Unix()
	const picture = "https://auth.rxlab.app/api/avatar/alice"
	idToken := sign(t, Result{"iss": issuer.URL, "aud": publicClientID, "sub": "alice", "nonce": query.Get("nonce"), "exp": exp, "picture": picture, "name": "Alice Chen"})
	mux.HandleFunc("/token", func(w http.ResponseWriter, r *http.Request) {
		verifier := r.PostFormValue("code_verifier")
		if r.Header.Get("Authorization") != "" || r.PostForm.Has("client_secret") ||
			r.PostForm.Get("client_id") != publicClientID || r.PostForm.Get("code") != "code" ||
			verifier == "" || oauth2.S256ChallengeFromVerifier(verifier) != query.Get("code_challenge") {
			t.Error("invalid public-client exchange")
		}
		write(w, Result{"id_token": idToken, "access_token": "web-access", "token_type": "Bearer"})
	})
	callback := httptest.NewRequest("GET", "/api/callback?code=code&state="+url.QueryEscape(query.Get("state")), nil)
	callback.AddCookie(login.Result().Cookies()[0])
	result := httptest.NewRecorder()
	s.ServeHTTP(result, callback)
	if result.Code != 302 || result.Header().Get("Location") != s.Root+"/room" {
		t.Fatalf("callback failed: %d %s", result.Code, result.Body)
	}
	req := httptest.NewRequest("GET", "/api/me", nil)
	for _, cookie := range result.Result().Cookies() {
		if cookie.Name == "flowcydraw" {
			req.AddCookie(cookie)
		}
	}
	if session, err := s.identity(req); err != nil || session.User != "alice" || session.Access != "web-access" {
		t.Fatal("web session failed")
	}
	me := httptest.NewRecorder()
	s.ServeHTTP(me, req)
	var profile Result
	if err := json.Unmarshal(me.Body.Bytes(), &profile); err != nil || !maps.Equal(profile, Result{"user": "alice", "picture": picture}) {
		t.Fatal("expected only the user and profile picture from /api/me")
	}
	// Native tokens must return the same user and pass the verified access token
	// on to the agent. A malformed bearer must never fall back to a valid cookie.
	s.accessVerifier = newAccessVerifier(issuer.URL + "/keys")
	before := keyRequests.Load()
	claims := Result{"iss": rxAuthIssuer, "sub": "alice", "client_id": publicClientID, "scope": "openid read:profile", "exp": exp}
	access := sign(t, claims)
	req.Header.Set("Authorization", "Bearer "+access)
	for range 3 {
		if session, err := s.identity(req); err != nil || session.User != "alice" || session.Access != access || session.Picture != "" {
			t.Fatal("native access token failed")
		}
	}
	if keyRequests.Load()-before != 1 {
		t.Error("room polls did not reuse the signing keys")
	}
	reject := func(t *testing.T, token string) {
		t.Helper()
		req.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		s.ServeHTTP(w, req)
		if w.Code != http.StatusUnauthorized {
			t.Fatalf("invalid bearer returned %d", w.Code)
		}
	}
	for name, patch := range map[string]Result{
		"other issuer": {"iss": issuer.URL}, "other client": {"client_id": "another-app"},
		"other audience": {"aud": "another-app"}, "expired": {"exp": 1},
		"no user": {"sub": ""}, "machine token": {"sub": publicClientID},
		"missing scope": {"scope": "read:profile not-openid"},
		"ID token":      {"client_id": nil, "aud": publicClientID, "scope": nil},
	} {
		t.Run(name, func(t *testing.T) {
			modified := maps.Clone(claims)
			maps.Copy(modified, patch)
			reject(t, sign(t, modified))
		})
	}
	reject(t, access+"bad")

	t.Run("native owner and web guest", func(t *testing.T) {
		claims["sub"] = "owner"
		claims["preferred_username"] = "Mia"
		cookie, err := req.Cookie("flowcydraw")
		if err != nil {
			t.Fatal(err)
		}
		testCrossClientRoom(t, sign(t, claims), cookie, issuer.URL+"/keys")
	})
}

func TestRoomNameFallback(t *testing.T) {
	transport := agentClient.Transport
	t.Cleanup(func() { agentClient.Transport = transport })
	session := Session{User: "account-1", Access: "test-token"}
	for body, want := range map[string]string{
		`{"sub":"account-1","name":"  Mia  Chen  "}`:        "Mia Chen",
		`{"id":"account-1","preferred_username":"mia"}`:     "mia",
		`{"sub":"account-1","email":"private@example.org"}`: "",
		`{"sub":"account-2","name":"Somebody Else"}`:        "",
		`{"sub":"account-1","name":"account-1"}`:            "",
	} {
		agentClient.Transport = agentTransport(func(r *http.Request) (*http.Response, error) {
			if r.URL.String() != rxAuthIssuer+"/api/oauth/userinfo" || r.Header.Get("Authorization") != "Bearer test-token" {
				t.Fatal("unexpected userinfo request")
			}
			return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(body))}, nil
		})
		if got := session.roomName(t.Context()); got != want {
			t.Errorf("got %q, want %q", got, want)
		}
	}
}

func TestWebTokenRefresh(t *testing.T) {
	t.Setenv("SESSION_SECRET", Token())
	t.Setenv("FLOWCY_CLIENT_ID", "replace_me")
	t.Setenv("NEXT_PUBLIC_APP_URL", "http://localhost:3000")
	dbPath := filepath.Join(t.TempDir(), "refresh.db")
	s, err := Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	defer s.DB.Close()

	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	encode := base64.RawURLEncoding.EncodeToString
	sign := func(t *testing.T, claims Result) string {
		t.Helper()
		raw, err := json.Marshal(claims)
		if err != nil {
			t.Fatal(err)
		}
		body := encode([]byte(`{"alg":"RS256","kid":"test"}`)) + "." + encode(raw)
		hash := sha256.Sum256([]byte(body))
		sig, err := rsa.SignPKCS1v15(rand.Reader, key, crypto.SHA256, hash[:])
		if err != nil {
			t.Fatal(err)
		}
		return body + "." + encode(sig)
	}

	var (
		mu              sync.Mutex
		expectedRefresh = "refresh-1"
		generation      = 1
		refreshCalls    = 0
		refreshStatus   = http.StatusOK
		refreshDelay    time.Duration
		pendingNonce    string
	)
	const picture = "https://auth.rxlab.app/api/avatar/alice"

	mux := http.NewServeMux()
	issuer := httptest.NewServer(mux)
	defer issuer.Close()
	t.Setenv("FLOWCY_ISSUER", issuer.URL)

	mux.HandleFunc("/keys", func(w http.ResponseWriter, r *http.Request) {
		write(w, Result{"keys": []Result{{
			"kty": "RSA", "kid": "test", "alg": "RS256", "n": encode(key.N.Bytes()), "e": "AQAB",
		}}})
	})
	mux.HandleFunc("/.well-known/openid-configuration", func(w http.ResponseWriter, r *http.Request) {
		write(w, Result{
			"issuer": issuer.URL, "authorization_endpoint": issuer.URL + "/authorize",
			"token_endpoint": issuer.URL + "/token", "jwks_uri": issuer.URL + "/keys",
		})
	})
	mux.HandleFunc("/token", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "" || r.PostFormValue("client_secret") != "" ||
			r.PostFormValue("client_id") != publicClientID {
			t.Errorf("unexpected client auth on /token")
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		switch r.PostFormValue("grant_type") {
		case "authorization_code":
			mu.Lock()
			nonce := pendingNonce
			expectedRefresh = "refresh-1"
			generation = 1
			mu.Unlock()
			idToken := sign(t, Result{
				"iss": issuer.URL, "aud": publicClientID, "sub": "alice",
				"nonce": nonce, "exp": time.Now().Add(time.Hour).Unix(),
				"picture": picture, "name": "Alice Chen",
			})
			write(w, Result{
				"id_token":      idToken,
				"access_token":  "access-1",
				"refresh_token": "refresh-1",
				"expires_in":    3600,
				"token_type":    "Bearer",
			})
		case "refresh_token":
			mu.Lock()
			delay := refreshDelay
			mu.Unlock()
			if delay > 0 {
				time.Sleep(delay)
			}
			mu.Lock()
			defer mu.Unlock()
			refreshCalls++
			if refreshStatus != http.StatusOK {
				w.WriteHeader(refreshStatus)
				write(w, Result{"error": "invalid_grant"})
				return
			}
			got := r.PostFormValue("refresh_token")
			if got != expectedRefresh {
				t.Errorf("refresh token mismatch: got %q, want %q", got, expectedRefresh)
				w.WriteHeader(http.StatusBadRequest)
				write(w, Result{"error": "invalid_grant"})
				return
			}
			generation++
			access := fmt.Sprintf("access-%d", generation)
			nextRefresh := fmt.Sprintf("refresh-%d", generation)
			expectedRefresh = nextRefresh
			write(w, Result{
				"access_token":  access,
				"refresh_token": nextRefresh,
				"expires_in":    3600,
				"token_type":    "Bearer",
			})
		default:
			w.WriteHeader(http.StatusBadRequest)
		}
	})

	signIn := func() *http.Cookie {
		t.Helper()
		login := httptest.NewRecorder()
		s.ServeHTTP(login, httptest.NewRequest("GET", "/api/login?next=/room", nil))
		redirect, err := login.Result().Location()
		if err != nil {
			t.Fatal(err)
		}
		query := redirect.Query()
		mu.Lock()
		pendingNonce = query.Get("nonce")
		mu.Unlock()
		cb := httptest.NewRequest("GET", "/api/callback?code=code&state="+url.QueryEscape(query.Get("state")), nil)
		cb.AddCookie(login.Result().Cookies()[0])
		res := httptest.NewRecorder()
		s.ServeHTTP(res, cb)
		if res.Code != 302 {
			t.Fatalf("callback failed: %d %s", res.Code, res.Body)
		}
		for _, c := range res.Result().Cookies() {
			if c.Name == "flowcydraw" {
				return c
			}
		}
		t.Fatal("missing flowcydraw cookie")
		return nil
	}

	cookieFrom := func(w *httptest.ResponseRecorder) *http.Cookie {
		for _, c := range w.Result().Cookies() {
			if c.Name == "flowcydraw" {
				return c
			}
		}
		return nil
	}

	decodeCookie := func(c *http.Cookie) Session {
		t.Helper()
		req := httptest.NewRequest("GET", "/api/me", nil)
		req.AddCookie(c)
		session, err := s.decodeRaw(req, "flowcydraw")
		if err != nil {
			t.Fatal(err)
		}
		return session
	}

	// Helper to shift both cookie and DB access expiry to test expiry/proactive refresh.
	setExpiry := func(c *http.Cookie, exp, refreshAt int64) *http.Cookie {
		t.Helper()
		session := decodeCookie(c)
		session.Exp = exp
		session.RefreshAt = refreshAt
		v, err := s.vault()
		if err != nil {
			t.Fatal(err)
		}
		var body string
		if err := s.DB.QueryRow("SELECT body FROM sessions WHERE id=?", session.ID).Scan(&body); err != nil {
			t.Fatal(err)
		}
		raw, err := base64.RawURLEncoding.DecodeString(body)
		if err != nil {
			t.Fatal(err)
		}
		clear, err := v.Open(nil, nil, raw, []byte("session:"+session.ID))
		if err != nil {
			t.Fatal(err)
		}
		var stored storedSession
		if err := json.Unmarshal(clear, &stored); err != nil {
			t.Fatal(err)
		}
		stored.Exp = exp
		stored.RefreshAt = refreshAt
		enc, _ := json.Marshal(stored)
		sealedBody := base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, enc, []byte("session:"+session.ID)))
		if _, err := s.DB.Exec("UPDATE sessions SET body=? WHERE id=?", sealedBody, session.ID); err != nil {
			t.Fatal(err)
		}
		b, _ := json.Marshal(session)
		return &http.Cookie{
			Name:  "flowcydraw",
			Value: base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, b, []byte("flowcydraw"))),
		}
	}

	cookie := signIn()
	if cookie.MaxAge != sessionMaxAge {
		t.Fatalf("expected long-lived cookie MaxAge %d, got %d", sessionMaxAge, cookie.MaxAge)
	}
	if strings.Contains(cookie.Value, "refresh-1") {
		t.Fatal("cookie leaked refresh token")
	}
	session := decodeCookie(cookie)
	if session.ID == "" || session.Access != "access-1" {
		t.Fatalf("unexpected initial session: %+v", session)
	}
	var dbBody string
	if err := s.DB.QueryRow("SELECT body FROM sessions WHERE id=?", session.ID).Scan(&dbBody); err != nil {
		t.Fatalf("missing session row: %v", err)
	}
	if strings.Contains(dbBody, "refresh-1") || strings.Contains(dbBody, "access-1") {
		t.Fatal("database session was not encrypted")
	}

	// Fresh session must not trigger refresh.
	w := httptest.NewRecorder()
	req := httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(cookie)
	s.ServeHTTP(w, req)
	if w.Code != 200 || refreshCalls != 0 {
		t.Fatalf("fresh /api/me failed: code=%d refreshes=%d", w.Code, refreshCalls)
	}

	// Expired access token automatically refreshes and rotates the cookie.
	expiredCookie := setExpiry(cookie, time.Now().Unix()-10, time.Now().Unix()-70)
	w = httptest.NewRecorder()
	req = httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(expiredCookie)
	s.ServeHTTP(w, req)
	if w.Code != 200 || refreshCalls != 1 {
		t.Fatalf("expired /api/me failed: code=%d refreshes=%d body=%s", w.Code, refreshCalls, w.Body)
	}
	refreshedCookie := cookieFrom(w)
	if refreshedCookie == nil || refreshedCookie.MaxAge != sessionMaxAge {
		t.Fatalf("missing refreshed cookie: %+v", refreshedCookie)
	}
	if got := decodeCookie(refreshedCookie); got.Access != "access-2" || got.Picture != picture || got.Name != "Alice Chen" {
		t.Fatalf("unexpected refreshed session: %+v", got)
	}

	// A stale cookie from another tab/request must reuse the DB refresh without calling /token again.
	w = httptest.NewRecorder()
	req = httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(expiredCookie)
	s.ServeHTTP(w, req)
	if w.Code != 200 || refreshCalls != 1 {
		t.Fatalf("stale cookie triggered duplicate refresh: code=%d refreshes=%d", w.Code, refreshCalls)
	}
	if got := decodeCookie(cookieFrom(w)); got.Access != "access-2" {
		t.Fatalf("stale cookie did not receive access-2: %+v", got)
	}

	// Second expiry must use the rotated refresh-2 token.
	expiredCookie2 := setExpiry(refreshedCookie, time.Now().Unix()-10, time.Now().Unix()-70)
	w = httptest.NewRecorder()
	req = httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(expiredCookie2)
	s.ServeHTTP(w, req)
	if w.Code != 200 || refreshCalls != 2 || decodeCookie(cookieFrom(w)).Access != "access-3" {
		t.Fatalf("second refresh failed: code=%d refreshes=%d", w.Code, refreshCalls)
	}
	cookie = cookieFrom(w)

	// Concurrent in-process requests must coalesce into a single refresh call.
	expiredConcurrent := setExpiry(cookie, time.Now().Unix()-10, time.Now().Unix()-70)
	mu.Lock()
	refreshDelay = 50 * time.Millisecond
	mu.Unlock()
	var wg sync.WaitGroup
	results := make([]*httptest.ResponseRecorder, 8)
	for i := range results {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			rec := httptest.NewRecorder()
			r := httptest.NewRequest("GET", "/api/me", nil)
			r.AddCookie(expiredConcurrent)
			s.ServeHTTP(rec, r)
			results[idx] = rec
		}(i)
	}
	wg.Wait()
	mu.Lock()
	refreshDelay = 0
	callsAfterConcurrent := refreshCalls
	mu.Unlock()
	if callsAfterConcurrent != 3 {
		t.Fatalf("expected 1 coalesced refresh (total 3), got %d", callsAfterConcurrent)
	}
	for i, rec := range results {
		if rec.Code != 200 || decodeCookie(cookieFrom(rec)).Access != "access-4" {
			t.Fatalf("concurrent request %d failed: code=%d", i, rec.Code)
		}
	}
	cookie = cookieFrom(results[0])

	// Multi-instance race: two separate Server instances sharing the same DB must refresh once.
	s2, err := Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	defer s2.DB.Close()
	expiredCross := setExpiry(cookie, time.Now().Unix()-10, time.Now().Unix()-70)
	mu.Lock()
	refreshDelay = 80 * time.Millisecond
	mu.Unlock()
	r1, r2 := httptest.NewRecorder(), httptest.NewRecorder()
	wg.Add(2)
	go func() {
		defer wg.Done()
		req := httptest.NewRequest("GET", "/api/me", nil)
		req.AddCookie(expiredCross)
		s.ServeHTTP(r1, req)
	}()
	go func() {
		defer wg.Done()
		req := httptest.NewRequest("GET", "/api/me", nil)
		req.AddCookie(expiredCross)
		s2.ServeHTTP(r2, req)
	}()
	wg.Wait()
	mu.Lock()
	refreshDelay = 0
	callsAfterCross := refreshCalls
	mu.Unlock()
	if callsAfterCross != 4 || r1.Code != 200 || r2.Code != 200 ||
		decodeCookie(cookieFrom(r1)).Access != "access-5" || decodeCookie(cookieFrom(r2)).Access != "access-5" {
		t.Fatalf("cross-instance refresh failed: calls=%d codes=(%d,%d)", callsAfterCross, r1.Code, r2.Code)
	}
	cookie = cookieFrom(r1)

	// Proactive refresh hitting a transient 503 must keep serving the still-valid token.
	proactiveCookie := setExpiry(cookie, time.Now().Unix()+30, time.Now().Unix()-5)
	mu.Lock()
	refreshStatus = http.StatusServiceUnavailable
	mu.Unlock()
	w = httptest.NewRecorder()
	req = httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(proactiveCookie)
	s.ServeHTTP(w, req)
	if w.Code != 200 || cookieFrom(w) != nil {
		t.Fatalf("proactive transient error should still succeed without clearing cookie: code=%d", w.Code)
	}

	// Expired token hitting a transient 503 or 429 must return 503 and preserve the session.
	for _, status := range []int{http.StatusServiceUnavailable, http.StatusTooManyRequests} {
		mu.Lock()
		refreshStatus = status
		mu.Unlock()
		expiredTransient := setExpiry(cookie, time.Now().Unix()-10, time.Now().Unix()-70)
		w = httptest.NewRecorder()
		req = httptest.NewRequest("GET", "/api/me", nil)
		req.AddCookie(expiredTransient)
		s.ServeHTTP(w, req)
		if w.Code != http.StatusServiceUnavailable || cookieFrom(w) != nil {
			t.Fatalf("transient %d should return 503 without clearing cookie: code=%d", status, w.Code)
		}
	}

	// Recovery after transient outage refreshes cleanly.
	mu.Lock()
	refreshStatus = http.StatusOK
	mu.Unlock()
	expiredRecovered := setExpiry(cookie, time.Now().Unix()-10, time.Now().Unix()-70)
	w = httptest.NewRecorder()
	req = httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(expiredRecovered)
	s.ServeHTTP(w, req)
	if w.Code != 200 || decodeCookie(cookieFrom(w)).Access != "access-6" {
		t.Fatalf("recovery after transient error failed: code=%d", w.Code)
	}
	cookie = cookieFrom(w)

	// Agent proxy receiving 401 from Flowcy must force-refresh, update the cookie, and retry once with the original POST body.
	origTransport := agentClient.Transport
	t.Cleanup(func() { agentClient.Transport = origTransport })
	const chatBody = `{"model":"test","stream":false,"messages":[{"role":"user","content":"Hi"}]}`
	var agentAttempts int
	agentClient.Transport = agentTransport(func(r *http.Request) (*http.Response, error) {
		agentAttempts++
		body, err := io.ReadAll(r.Body)
		if err != nil || string(body) != chatBody {
			t.Fatalf("chat body altered on attempt %d: %q", agentAttempts, string(body))
		}
		if r.Header.Get("Authorization") == "Bearer access-6" {
			return &http.Response{StatusCode: http.StatusUnauthorized, Body: io.NopCloser(strings.NewReader(`{"error":"expired"}`))}, nil
		}
		if r.Header.Get("Authorization") == "Bearer access-7" {
			return &http.Response{StatusCode: http.StatusOK, Body: io.NopCloser(strings.NewReader(`{"choices":[]}`))}, nil
		}
		t.Fatalf("unexpected authorization %q", r.Header.Get("Authorization"))
		return nil, nil
	})
	w = httptest.NewRecorder()
	req = httptest.NewRequest("POST", "/api/agent/chat", strings.NewReader(chatBody))
	req.Header.Set("Content-Type", "application/json")
	req.AddCookie(cookie)
	s.ServeHTTP(w, req)
	if w.Code != 200 || agentAttempts != 2 || decodeCookie(cookieFrom(w)).Access != "access-7" {
		t.Fatalf("agent 401 refresh retry failed: code=%d attempts=%d body=%s", w.Code, agentAttempts, w.Body)
	}
	cookie = cookieFrom(w)

	// Permanent rejection (400 invalid_grant) must sign out and delete the DB session.
	mu.Lock()
	refreshStatus = http.StatusBadRequest
	mu.Unlock()
	expiredRejected := setExpiry(cookie, time.Now().Unix()-10, time.Now().Unix()-70)
	w = httptest.NewRecorder()
	req = httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(expiredRejected)
	s.ServeHTTP(w, req)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on invalid_grant, got %d", w.Code)
	}
	if cleared := cookieFrom(w); cleared == nil || cleared.MaxAge >= 0 {
		t.Fatalf("expected cleared cookie on rejection, got %+v", cleared)
	}
	var remaining int
	if err := s.DB.QueryRow("SELECT COUNT(*) FROM sessions WHERE id=?", decodeCookie(cookie).ID).Scan(&remaining); err != nil || remaining != 0 {
		t.Fatalf("rejected session still in DB: count=%d err=%v", remaining, err)
	}

	// Logout must delete the DB session even if the cookie's access token already expired.
	mu.Lock()
	refreshStatus = http.StatusOK
	mu.Unlock()
	cookie = signIn()
	expiredLoggedOut := setExpiry(cookie, time.Now().Unix()-10, time.Now().Unix()-70)
	w = httptest.NewRecorder()
	req = httptest.NewRequest("POST", "/api/logout", nil)
	req.AddCookie(expiredLoggedOut)
	s.ServeHTTP(w, req)
	if w.Code != 200 {
		t.Fatalf("logout failed: %d", w.Code)
	}
	if cleared := cookieFrom(w); cleared == nil || cleared.MaxAge >= 0 {
		t.Fatalf("logout did not clear cookie: %+v", cleared)
	}
	w = httptest.NewRecorder()
	req = httptest.NewRequest("GET", "/api/me", nil)
	req.AddCookie(expiredLoggedOut)
	s.ServeHTTP(w, req)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("replayed logged-out cookie returned %d", w.Code)
	}
}
