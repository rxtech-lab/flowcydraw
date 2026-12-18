package api

import (
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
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
