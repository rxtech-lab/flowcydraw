package api

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/credentials"
	"github.com/aws/aws-sdk-go-v2/service/s3"
	"github.com/coreos/go-oidc/v3/oidc"
	"golang.org/x/oauth2"
	"io"
	"mime"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strings"
	"time"
)

const (
	rxAuthIssuer     = "https://auth.rxlab.app"
	publicClientID   = "client_1253bc874fa448c29090dfee3c5b6a9e"
	flowcyAPI        = "https://www.flowcy.dev/api/v1/"
	sessionMaxAge    = 30 * 24 * 3600
	refreshLeaseMS   = 15000
	refreshWaitLimit = 6 * time.Second
)

var (
	errSessionRejected  = errors.New("session rejected")
	errRefreshTransient = errors.New("token refresh unavailable")
	authClient          = http.Client{
		Timeout:       15 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	discoveryClient = http.Client{Timeout: 15 * time.Second}
)

type Session struct {
	ID                                   string `json:",omitempty"`
	User, Access, Verifier, Next, Native string
	Name                                 string `json:",omitempty"`
	Picture                              string `json:",omitempty"`
	Exp                                  int64
	RefreshAt                            int64 `json:",omitempty"`
}

type storedSession struct {
	User, Access, Refresh string
	Name                  string `json:",omitempty"`
	Picture               string `json:",omitempty"`
	Exp                   int64
	RefreshAt             int64 `json:",omitempty"`
}

type refreshCall struct {
	done    chan struct{}
	session Session
	err     error
}

func (session Session) refreshDue(now int64) bool {
	if session.Exp <= now {
		return true
	}
	if session.RefreshAt > 0 {
		return now >= session.RefreshAt
	}
	return now >= session.Exp-60
}

func refreshSchedule(now, age int64) int64 {
	if age <= 1 {
		return now
	}
	leeway := min(int64(60), age/5)
	if leeway < 1 {
		leeway = 1
	}
	return now + age - leeway
}

func jwtClaims(raw string) (sub string, exp int64, ok bool) {
	parts := strings.Split(raw, ".")
	if len(parts) != 3 {
		return "", 0, false
	}
	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return "", 0, false
	}
	var claims struct {
		Sub string `json:"sub"`
		Exp int64  `json:"exp"`
	}
	if json.Unmarshal(payload, &claims) != nil {
		return "", 0, false
	}
	return claims.Sub, claims.Exp, true
}

func (s *Server) issuerURL() string {
	if issuer := os.Getenv("FLOWCY_ISSUER"); issuer != "" {
		return issuer
	}
	return rxAuthIssuer
}

func (s *Server) oauthClientID() string {
	if s.clientID != "" {
		return s.clientID
	}
	return publicClientID
}

func (s *Server) setCookie(w http.ResponseWriter, name, value string, age int) {
	http.SetCookie(w, &http.Cookie{
		Name:     name,
		Value:    value,
		Path:     "/",
		Secure:   strings.HasPrefix(s.Root, "https://"),
		HttpOnly: true,
		MaxAge:   age,
		SameSite: http.SameSiteLaxMode,
	})
}

func (s *Server) sealCookie(w http.ResponseWriter, name string, x Session, cookieAge int) error {
	v, err := s.vault()
	if err != nil {
		return err
	}
	b, err := json.Marshal(x)
	if err != nil {
		return err
	}
	s.setCookie(w, name, base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, b, []byte(name))), cookieAge)
	return nil
}

func (s *Server) vault() (cipher.AEAD, error) {
	secret := os.Getenv("SESSION_SECRET")
	if len(secret) < 32 {
		return nil, denied
	}
	key := sha256.Sum256([]byte(secret))
	b, _ := aes.NewCipher(key[:])
	return cipher.NewGCMWithRandomNonce(b)
}
func (s *Server) decodeRaw(r *http.Request, name string) (Session, error) {
	var out Session
	v, e := s.vault()
	if e != nil {
		return out, e
	}
	if name == "flowcydraw" && strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") {
		r = r.Clone(r.Context())
		r.Header.Del("Cookie")
		r.AddCookie(&http.Cookie{Name: name, Value: strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")})
	}
	c, e := r.Cookie(name)
	if e != nil {
		return out, e
	}
	b, e := base64.RawURLEncoding.DecodeString(c.Value)
	if e != nil {
		return out, e
	}
	clear, e := v.Open(nil, nil, b, []byte(name))
	if e != nil {
		return out, e
	}
	if json.Unmarshal(clear, &out) != nil {
		return out, denied
	}
	return out, nil
}
func (s *Server) decode(r *http.Request, name string) (Session, error) {
	out, e := s.decodeRaw(r, name)
	if e != nil || out.Exp <= time.Now().Unix() {
		return Session{}, denied
	}
	return out, nil
}
func newAccessVerifier(jwksURL string) *oidc.IDTokenVerifier {
	// Share the key cache across room polls and live event checks.
	ctx := oidc.ClientContext(context.Background(), &http.Client{Timeout: 10 * time.Second})
	keys := oidc.NewRemoteKeySet(ctx, jwksURL)
	return oidc.NewVerifier(rxAuthIssuer, keys, &oidc.Config{
		SupportedSigningAlgs: []string{oidc.RS256},
		// RxAuth access tokens bind the client via client_id instead of aud.
		// Check that claim after verifying the signature, issuer and expiry.
		SkipClientIDCheck: true,
	})
}

type roomProfile struct {
	Name     string
	Username string `json:"preferred_username"`
}

func (p roomProfile) displayName(user string) string {
	for _, value := range []string{p.Name, p.Username} {
		name := strings.Join(strings.Fields(value), " ")
		if name != "" && name != user && len(name) <= 256 {
			return name
		}
	}
	return ""
}

// Older cookies and native access tokens may lack profile claims.
// Only consult RxAuth at registration, outside the database transaction.
func (session Session) roomName(ctx context.Context) string {
	if session.Name != "" || session.Access == "" {
		return session.Name
	}
	ctx, cancel := context.WithTimeout(ctx, 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, "GET", rxAuthIssuer+"/api/oauth/userinfo", nil)
	if err != nil {
		return ""
	}
	req.Header.Set("Authorization", "Bearer "+session.Access)
	res, err := agentClient.Do(req)
	if err != nil {
		return ""
	}
	defer res.Body.Close()
	var profile struct {
		roomProfile
		Sub, ID string
	}
	if res.StatusCode != http.StatusOK || json.NewDecoder(io.LimitReader(res.Body, 65536)).Decode(&profile) != nil {
		return ""
	}
	if profile.Sub == "" {
		profile.Sub = profile.ID
	}
	if profile.Sub != session.User {
		return ""
	}
	return profile.displayName(session.User)
}

func (s *Server) verifyBearer(ctx context.Context, raw string) (Session, error) {
	token, err := s.accessVerifier.Verify(ctx, raw)
	clientID := s.oauthClientID()
	if err != nil || token.Subject == "" || token.Subject == clientID {
		return Session{}, denied
	}
	var claims struct {
		roomProfile
		ClientID string `json:"client_id"`
		Scope    string `json:"scope"`
	}
	if token.Claims(&claims) != nil || claims.ClientID != clientID ||
		!slices.Contains(strings.Fields(claims.Scope), "openid") ||
		(len(token.Audience) > 0 && !slices.Contains(token.Audience, clientID)) {
		return Session{}, denied
	}
	return Session{User: token.Subject, Access: raw, Name: claims.displayName(token.Subject)}, nil
}

func (s *Server) identity(r *http.Request) (Session, error) {
	// Legacy sealed sessions are unpadded base64url and cannot contain dots.
	if raw, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer "); ok && strings.Contains(raw, ".") {
		return s.verifyBearer(r.Context(), raw)
	}
	return s.decode(r, "flowcydraw")
}

func (s *Server) authenticate(w http.ResponseWriter, r *http.Request) (Session, error) {
	if raw, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer "); ok {
		if strings.Contains(raw, ".") {
			return s.verifyBearer(r.Context(), raw)
		}
		return s.decode(r, "flowcydraw")
	}
	session, err := s.decodeRaw(r, "flowcydraw")
	if err != nil {
		return Session{}, denied
	}
	now := time.Now().Unix()
	if session.ID == "" {
		if session.Exp <= now {
			return Session{}, denied
		}
		return session, nil
	}
	if !session.refreshDue(now) {
		return session, nil
	}
	if s.DB == nil {
		if session.Exp > now {
			return session, nil
		}
		return Session{}, denied
	}
	refreshed, err := s.refreshSession(r.Context(), session, false)
	if err == nil {
		_ = s.sealCookie(w, "flowcydraw", refreshed, sessionMaxAge)
		return refreshed, nil
	}
	if errors.Is(err, errSessionRejected) {
		s.setCookie(w, "flowcydraw", "", -1)
		return Session{}, denied
	}
	if session.Exp > now {
		// Proactive refresh hit a transient failure while the access token is
		// still valid. Keep serving and retry on a later request.
		return session, nil
	}
	return Session{}, errRefreshTransient
}

func (s *Server) verifyLiveSession(r *http.Request, session Session) (Session, error) {
	if session.ID == "" {
		return s.identity(r)
	}
	now := time.Now().Unix()
	if s.DB == nil {
		if session.Exp <= now {
			return Session{}, denied
		}
		return session, nil
	}
	if !session.refreshDue(now) {
		var exists int
		if err := s.DB.QueryRowContext(r.Context(), "SELECT 1 FROM sessions WHERE id=? AND expires>?", session.ID, now).Scan(&exists); err != nil {
			return Session{}, denied
		}
		return session, nil
	}
	refreshed, err := s.refreshSession(r.Context(), session, false)
	if err == nil {
		return refreshed, nil
	}
	if errors.Is(err, errRefreshTransient) && session.Exp > now {
		return session, nil
	}
	return Session{}, err
}

func (s *Server) tokenEndpoint(ctx context.Context) (string, error) {
	issuer := s.issuerURL()
	s.refreshMu.Lock()
	endpoint := s.endpoints[issuer]
	s.refreshMu.Unlock()
	if endpoint != "" {
		return endpoint, nil
	}
	provider, err := oidc.NewProvider(oidc.ClientContext(ctx, &discoveryClient), issuer)
	if err != nil {
		return "", errRefreshTransient
	}
	endpoint = provider.Endpoint().TokenURL
	if endpoint == "" {
		return "", errRefreshTransient
	}
	s.refreshMu.Lock()
	if s.endpoints == nil {
		s.endpoints = map[string]string{}
	}
	s.endpoints[issuer] = endpoint
	s.refreshMu.Unlock()
	return endpoint, nil
}

func (s *Server) exchangeRefreshToken(ctx context.Context, refreshToken, expectedUser string) (string, string, int64, error) {
	tokenURL, err := s.tokenEndpoint(ctx)
	if err != nil {
		return "", "", 0, err
	}
	form := url.Values{
		"grant_type":    {"refresh_token"},
		"refresh_token": {refreshToken},
		"client_id":     {s.oauthClientID()},
	}
	req, err := http.NewRequestWithContext(ctx, "POST", tokenURL, strings.NewReader(form.Encode()))
	if err != nil {
		return "", "", 0, errRefreshTransient
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json")
	res, err := authClient.Do(req)
	if err != nil {
		return "", "", 0, errRefreshTransient
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 1<<20))
	if err != nil {
		return "", "", 0, errRefreshTransient
	}
	if res.StatusCode != http.StatusOK {
		if res.StatusCode >= 400 && res.StatusCode < 500 && res.StatusCode != http.StatusRequestTimeout && res.StatusCode != http.StatusTooManyRequests {
			return "", "", 0, errSessionRejected
		}
		return "", "", 0, errRefreshTransient
	}
	var reply struct {
		AccessToken  string `json:"access_token"`
		RefreshToken string `json:"refresh_token"`
		ExpiresIn    int64  `json:"expires_in"`
	}
	if json.Unmarshal(data, &reply) != nil || reply.AccessToken == "" {
		return "", "", 0, errRefreshTransient
	}
	now := time.Now().Unix()
	sub, jwtExp, isJWT := jwtClaims(reply.AccessToken)
	if isJWT && sub != "" && sub != expectedUser {
		return "", "", 0, errSessionRejected
	}
	age := reply.ExpiresIn
	if age <= 0 && isJWT && jwtExp > now {
		age = jwtExp - now
	}
	if age <= 0 {
		age = 3600
	}
	nextRefresh := reply.RefreshToken
	if nextRefresh == "" {
		nextRefresh = refreshToken
	}
	return reply.AccessToken, nextRefresh, age, nil
}

func (s *Server) refreshSession(ctx context.Context, current Session, force bool) (Session, error) {
	if current.ID == "" || s.DB == nil {
		return Session{}, errSessionRejected
	}
	for {
		s.refreshMu.Lock()
		if s.refreshing == nil {
			s.refreshing = map[string]*refreshCall{}
		}
		if call := s.refreshing[current.ID]; call != nil {
			s.refreshMu.Unlock()
			select {
			case <-call.done:
				if call.err != nil {
					return Session{}, call.err
				}
				if !force || call.session.Access != current.Access {
					return call.session, nil
				}
				continue
			case <-ctx.Done():
				return Session{}, errRefreshTransient
			}
		}
		call := &refreshCall{done: make(chan struct{})}
		s.refreshing[current.ID] = call
		s.refreshMu.Unlock()

		// RxAuth rotates refresh tokens on use. Keep the exchange and DB write
		// alive even if the triggering browser request disconnects mid-flight.
		refreshCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), 15*time.Second)
		session, err := s.refreshSessionLocked(refreshCtx, current, force)
		cancel()

		call.session = session
		call.err = err
		close(call.done)

		s.refreshMu.Lock()
		delete(s.refreshing, current.ID)
		s.refreshMu.Unlock()

		return session, err
	}
}

func (s *Server) refreshSessionLocked(ctx context.Context, current Session, force bool) (Session, error) {
	v, err := s.vault()
	if err != nil {
		return Session{}, errSessionRejected
	}
	aad := []byte("session:" + current.ID)
	deadline := time.Now().Add(refreshWaitLimit)
	for {
		var body string
		var updated, expires, refreshingUntil int64
		err := s.DB.QueryRowContext(ctx, "SELECT body,updated,expires,refreshing_until FROM sessions WHERE id=?", current.ID).Scan(&body, &updated, &expires, &refreshingUntil)
		if err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return Session{}, errSessionRejected
			}
			return Session{}, errRefreshTransient
		}
		raw, err := base64.RawURLEncoding.DecodeString(body)
		if err != nil {
			_, _ = s.DB.ExecContext(ctx, "DELETE FROM sessions WHERE id=?", current.ID)
			return Session{}, errSessionRejected
		}
		clear, err := v.Open(nil, nil, raw, aad)
		if err != nil {
			_, _ = s.DB.ExecContext(ctx, "DELETE FROM sessions WHERE id=?", current.ID)
			return Session{}, errSessionRejected
		}
		var stored storedSession
		if json.Unmarshal(clear, &stored) != nil || stored.User == "" || stored.User != current.User {
			_, _ = s.DB.ExecContext(ctx, "DELETE FROM sessions WHERE id=?", current.ID)
			return Session{}, errSessionRejected
		}
		candidate := Session{
			ID:        current.ID,
			User:      stored.User,
			Access:    stored.Access,
			Name:      stored.Name,
			Picture:   stored.Picture,
			Exp:       stored.Exp,
			RefreshAt: stored.RefreshAt,
		}
		now := time.Now().Unix()
		if stored.Access != "" && stored.Exp > now {
			if (!force && !candidate.refreshDue(now)) || (force && stored.Access != current.Access) {
				return candidate, nil
			}
		}
		if expires <= now || stored.Refresh == "" {
			_, _ = s.DB.ExecContext(ctx, "DELETE FROM sessions WHERE id=?", current.ID)
			return Session{}, errSessionRejected
		}

		nowMs := time.Now().UnixMilli()
		leaseUntil := nowMs + refreshLeaseMS
		res, err := s.DB.ExecContext(ctx, "UPDATE sessions SET refreshing_until=? WHERE id=? AND updated=? AND refreshing_until<=?", leaseUntil, current.ID, updated, nowMs)
		if err != nil {
			return Session{}, errRefreshTransient
		}
		if n, _ := res.RowsAffected(); n == 1 {
			access, nextRefresh, age, err := s.exchangeRefreshToken(ctx, stored.Refresh, stored.User)
			if err != nil {
				if errors.Is(err, errSessionRejected) {
					_, _ = s.DB.ExecContext(ctx, "DELETE FROM sessions WHERE id=?", current.ID)
				} else {
					_, _ = s.DB.ExecContext(ctx, "UPDATE sessions SET refreshing_until=0 WHERE id=? AND refreshing_until=?", current.ID, leaseUntil)
				}
				return Session{}, err
			}
			now = time.Now().Unix()
			stored.Access = access
			stored.Refresh = nextRefresh
			stored.Exp = now + age
			stored.RefreshAt = refreshSchedule(now, age)
			encoded, err := json.Marshal(stored)
			if err != nil {
				_, _ = s.DB.ExecContext(ctx, "UPDATE sessions SET refreshing_until=0 WHERE id=? AND refreshing_until=?", current.ID, leaseUntil)
				return Session{}, errRefreshTransient
			}
			sealedBody := base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, encoded, aad))
			nextUpdated := max(updated+1, time.Now().UnixMilli())
			nextExpires := now + sessionMaxAge
			if _, err := s.DB.ExecContext(ctx, "UPDATE sessions SET body=?,updated=?,expires=?,refreshing_until=0 WHERE id=?", sealedBody, nextUpdated, nextExpires, current.ID); err != nil {
				return Session{}, errRefreshTransient
			}
			return Session{
				ID:        current.ID,
				User:      stored.User,
				Access:    stored.Access,
				Name:      stored.Name,
				Picture:   stored.Picture,
				Exp:       stored.Exp,
				RefreshAt: stored.RefreshAt,
			}, nil
		}

		if time.Now().After(deadline) {
			return Session{}, errRefreshTransient
		}
		if refreshingUntil > nowMs {
			select {
			case <-ctx.Done():
				return Session{}, errRefreshTransient
			case <-time.After(100 * time.Millisecond):
			}
		}
	}
}
func (s *Server) auth(w http.ResponseWriter, r *http.Request, route string) {
	if route == "logout" && r.Method == "POST" {
		if session, err := s.decodeRaw(r, "flowcydraw"); err == nil && session.ID != "" && s.DB != nil {
			_, _ = s.DB.ExecContext(r.Context(), "DELETE FROM sessions WHERE id=?", session.ID)
		}
		s.setCookie(w, "flowcydraw", "", -1)
		write(w, Result{"ok": true})
		return
	}
	v, e := s.vault()
	issuer := s.issuerURL()
	if e != nil {
		http.Error(w, "Configure the session secret", 503)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	provider, e := oidc.NewProvider(oidc.ClientContext(ctx, &discoveryClient), issuer)
	if e != nil {
		http.Error(w, "Account provider unavailable", 503)
		return
	}
	conf := oauth2.Config{ClientID: s.oauthClientID(), Endpoint: provider.Endpoint(), RedirectURL: s.Root + "/api/callback", Scopes: []string{"openid", "read:profile", "read:email"}}
	// This is a public PKCE client. Send client_id in the form without Basic auth.
	conf.Endpoint.AuthStyle = oauth2.AuthStyleInParams
	if route == "login" {
		next := r.URL.Query().Get("next")
		if !strings.HasPrefix(next, "/") || strings.HasPrefix(next, "//") || strings.Contains(next, "\\") {
			next = "/"
		}
		state := Token()
		verifier := oauth2.GenerateVerifier()
		_ = s.sealCookie(w, "challenge", Session{User: state, Verifier: verifier, Next: next, Native: r.URL.Query().Get("native"), Exp: time.Now().Unix() + 600}, 600)
		http.Redirect(w, r, conf.AuthCodeURL(state, oauth2.S256ChallengeOption(verifier), oidc.Nonce(state)), 302)
		return
	}
	temp, e := s.decode(r, "challenge")
	s.setCookie(w, "challenge", "", -1)
	if e != nil || temp.User != r.URL.Query().Get("state") {
		http.Error(w, "Login expired", 401)
		return
	}
	token, e := conf.Exchange(ctx, r.URL.Query().Get("code"), oauth2.VerifierOption(temp.Verifier))
	if e != nil {
		http.Error(w, "Login failed", 401)
		return
	}
	raw, _ := token.Extra("id_token").(string)
	claims, e := provider.Verifier(&oidc.Config{ClientID: conf.ClientID}).Verify(ctx, raw)
	if e != nil || claims.Nonce != temp.User || claims.Subject == "" {
		http.Error(w, "Invalid account identity", 401)
		return
	}
	age := min(3600, int(time.Until(claims.Expiry).Seconds()))
	if !token.Expiry.IsZero() {
		age = min(age, int(time.Until(token.Expiry).Seconds()))
	}
	if age <= 0 {
		http.Error(w, "Expired", 401)
		return
	}
	var profile struct {
		roomProfile
		Picture string
	}
	_ = claims.Claims(&profile)
	now := time.Now().Unix()
	session := Session{
		User:      claims.Subject,
		Access:    token.AccessToken,
		Name:      profile.displayName(claims.Subject),
		Exp:       now + int64(age),
		RefreshAt: refreshSchedule(now, int64(age)),
	}
	if temp.Native != "" {
		h, e := base64.RawURLEncoding.DecodeString(temp.Native)
		if e != nil || len(h) != 32 {
			http.Error(w, "Invalid proof", 400)
			return
		}
		code := Token()
		encoded, _ := json.Marshal(session)
		body := base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, encoded, []byte("flowcydraw")))
		_, e = s.DB.Exec("INSERT INTO exchanges VALUES (?,?,?,?)", code, temp.Native, body, now+60)
		if e != nil {
			http.Error(w, "Unavailable", 503)
			return
		}
		http.Redirect(w, r, "flowcydraw://signed-in?code="+code, 302)
		return
	}
	if len(profile.Picture) <= 1024 {
		if u, err := url.Parse(profile.Picture); err == nil && u.Scheme == "https" && u.Hostname() != "" && u.User == nil {
			session.Picture = u.String()
		}
	}
	if old, err := s.decodeRaw(r, "flowcydraw"); err == nil && old.ID != "" && s.DB != nil {
		_, _ = s.DB.ExecContext(ctx, "DELETE FROM sessions WHERE id=?", old.ID)
	}
	cookieAge := age
	if token.RefreshToken != "" && s.DB != nil {
		session.ID = Token()
		stored := storedSession{
			User:      session.User,
			Access:    session.Access,
			Refresh:   token.RefreshToken,
			Name:      session.Name,
			Picture:   session.Picture,
			Exp:       session.Exp,
			RefreshAt: session.RefreshAt,
		}
		encoded, err := json.Marshal(stored)
		if err != nil {
			http.Error(w, "Unavailable", 503)
			return
		}
		sealedBody := base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, encoded, []byte("session:"+session.ID)))
		_, _ = s.DB.ExecContext(ctx, "DELETE FROM sessions WHERE expires<=?", now)
		if _, err := s.DB.ExecContext(ctx, "INSERT INTO sessions(id,user_id,body,updated,expires,refreshing_until) VALUES(?,?,?,?,?,0)", session.ID, session.User, sealedBody, time.Now().UnixMilli(), now+sessionMaxAge); err != nil {
			http.Error(w, "Unavailable", 503)
			return
		}
		cookieAge = sessionMaxAge
	}
	_ = s.sealCookie(w, "flowcydraw", session, cookieAge)
	http.Redirect(w, r, s.Root+temp.Next, 302)
}

// A signed-in user's bearer token must only reach Flowcy, even in local builds.
var agentClient = http.Client{
	Timeout:       70 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

func (s *Server) agent(w http.ResponseWriter, r *http.Request, route string, session Session) {
	if session.Access == "" {
		http.Error(w, "Sign in required", 401)
		return
	}
	dest := map[string]string{
		"agent/models": "agent/models?label=chat",
		"agent/usage":  "agent/usage",
		"agent/chat":   "chat/completions",
	}[route]
	if dest == "" {
		http.NotFound(w, r)
		return
	}
	if (route == "agent/chat" && r.Method != "POST") || (route != "agent/chat" && r.Method != "GET") {
		http.Error(w, "Invalid request", 405)
		return
	}
	var payload []byte
	if r.Method == "POST" {
		if media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || media != "application/json" {
			http.Error(w, "JSON required", 415)
			return
		}
		const limit = 1 << 20
		var err error
		payload, err = io.ReadAll(io.LimitReader(r.Body, limit+1))
		if len(payload) > limit {
			http.Error(w, "Request too large", 413)
			return
		}
		// Check the response mode without rewriting tool definitions or messages.
		var chat *struct{ Stream bool }
		if err != nil || json.Unmarshal(payload, &chat) != nil || chat == nil || chat.Stream {
			http.Error(w, "Expected a non-streaming chat request", 400)
			return
		}
	}
	send := func(token string) (*http.Response, error) {
		var body io.Reader
		if r.Method == "POST" {
			body = bytes.NewReader(payload)
		}
		req, err := http.NewRequestWithContext(r.Context(), r.Method, flowcyAPI+dest, body)
		if err != nil {
			return nil, err
		}
		req.Header.Set("Authorization", "Bearer "+token)
		req.Header.Set("Accept", "application/json")
		if body != nil {
			req.Header.Set("Content-Type", "application/json")
		}
		return agentClient.Do(req)
	}
	res, err := send(session.Access)
	if err != nil {
		http.Error(w, "Flowcy unavailable", 503)
		return
	}
	if res.StatusCode == http.StatusUnauthorized && session.ID != "" && s.DB != nil && !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") {
		_, _ = io.Copy(io.Discard, io.LimitReader(res.Body, 4096))
		res.Body.Close()
		refreshed, refreshErr := s.refreshSession(r.Context(), session, true)
		if refreshErr != nil {
			if errors.Is(refreshErr, errSessionRejected) {
				s.setCookie(w, "flowcydraw", "", -1)
				http.Error(w, "Sign in required", http.StatusUnauthorized)
			} else {
				http.Error(w, "Account provider unavailable", http.StatusServiceUnavailable)
			}
			return
		}
		_ = s.sealCookie(w, "flowcydraw", refreshed, sessionMaxAge)
		res, err = send(refreshed.Access)
		if err != nil {
			http.Error(w, "Flowcy unavailable", 503)
			return
		}
	}
	defer res.Body.Close()
	const limit = 4 << 20
	data, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil || len(data) > limit || (res.StatusCode >= 300 && res.StatusCode < 400) {
		http.Error(w, "Invalid Flowcy response", 502)
		return
	}
	if retry := res.Header.Get("Retry-After"); retry != "" {
		w.Header().Set("Retry-After", retry)
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(res.StatusCode)
	w.Write(data)
}
func (s *Server) asset(ctx context.Context, p Payload, role string) (any, error) {
	endpoint := os.Getenv("S3_ENDPOINT")
	u, e := url.Parse(endpoint)
	if e != nil || u.Scheme != "https" || p.ID == "" || len(p.ID) > 128 || strings.ContainsAny(p.ID, "/\\.") || strings.ContainsAny(p.Room, "/\\.") {
		return nil, denied
	}
	region := os.Getenv("S3_REGION")
	if region == "" {
		region = "auto"
	}
	signer := s3.NewPresignClient(s3.New(s3.Options{BaseEndpoint: &endpoint, Region: region, Credentials: credentials.NewStaticCredentialsProvider(os.Getenv("S3_ACCESS_KEY_ID"), os.Getenv("S3_SECRET_ACCESS_KEY"), ""), UsePathStyle: true}))
	bucket := os.Getenv("S3_BUCKET")
	key := p.Room + "/" + aws.ToString(aws.String(p.ID))
	ttl := func(opts *s3.PresignOptions) { opts.Expires = 5 * time.Minute }
	if p.Role == "download" {
		x, e := signer.PresignGetObject(ctx, &s3.GetObjectInput{Bucket: &bucket, Key: &key}, ttl)
		if e != nil {
			return nil, e
		}
		return Result{"url": x.URL}, nil
	}
	if role == "viewer" {
		return nil, denied
	}
	x, e := signer.PresignPutObject(ctx, &s3.PutObjectInput{Bucket: &bucket, Key: &key, IfNoneMatch: aws.String("*")}, ttl)
	if e != nil {
		return nil, e
	}
	return Result{"url": x.URL}, nil
}

func (s *Server) exchange(w http.ResponseWriter, r *http.Request) {
	var body struct{ Code, Verifier string }
	if r.Method != "POST" || json.NewDecoder(http.MaxBytesReader(w, r.Body, 2048)).Decode(&body) != nil || len(body.Verifier) < 32 {
		http.Error(w, "Invalid exchange", 400)
		return
	}
	hash := sha256.Sum256([]byte(body.Verifier))
	var token string
	s.DB.Exec("DELETE FROM exchanges WHERE expiry<=?", time.Now().Unix())
	if s.DB.QueryRow("DELETE FROM exchanges WHERE code=? AND proof=? AND expiry>? RETURNING session", body.Code, base64.RawURLEncoding.EncodeToString(hash[:]), time.Now().Unix()).Scan(&token) != nil {
		http.Error(w, "Exchange expired", 401)
		return
	}
	write(w, Result{"token": token})
}
