package api

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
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
	rxAuthIssuer   = "https://auth.rxlab.app"
	publicClientID = "client_1253bc874fa448c29090dfee3c5b6a9e"
	flowcyAPI      = "https://www.flowcy.dev/api/v1/"
)

type Session struct {
	User, Access, Verifier, Next, Native string
	Name                                 string `json:",omitempty"`
	Picture                              string `json:",omitempty"`
	Exp                                  int64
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
func (s *Server) decode(r *http.Request, name string) (Session, error) {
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
	if json.Unmarshal(clear, &out) != nil || out.Exp <= time.Now().Unix() {
		return out, denied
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

func (s *Server) identity(r *http.Request) (Session, error) {
	// Legacy sealed sessions are unpadded base64url and cannot contain dots.
	if raw, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer "); ok && strings.Contains(raw, ".") {
		token, err := s.accessVerifier.Verify(r.Context(), raw)
		if err != nil || token.Subject == "" || token.Subject == s.clientID {
			return Session{}, denied
		}
		var claims struct {
			roomProfile
			ClientID string `json:"client_id"`
			Scope    string `json:"scope"`
		}
		if token.Claims(&claims) != nil || claims.ClientID != s.clientID ||
			!slices.Contains(strings.Fields(claims.Scope), "openid") ||
			(len(token.Audience) > 0 && !slices.Contains(token.Audience, s.clientID)) {
			return Session{}, denied
		}
		return Session{User: token.Subject, Access: raw, Name: claims.displayName(token.Subject)}, nil
	}
	return s.decode(r, "flowcydraw")
}
func (s *Server) auth(w http.ResponseWriter, r *http.Request, route string) {
	secure := strings.HasPrefix(s.Root, "https://")
	set := func(name, value string, age int) {
		http.SetCookie(w, &http.Cookie{Name: name, Value: value, Path: "/", Secure: secure, HttpOnly: true, MaxAge: age, SameSite: http.SameSiteLaxMode})
	}
	if route == "logout" && r.Method == "POST" {
		set("flowcydraw", "", -1)
		write(w, Result{"ok": true})
		return
	}
	v, e := s.vault()
	issuer := os.Getenv("FLOWCY_ISSUER")
	if issuer == "" {
		issuer = rxAuthIssuer
	}
	if e != nil {
		http.Error(w, "Configure the session secret", 503)
		return
	}
	seal := func(name string, x Session, age int) {
		x.Exp = time.Now().Unix() + int64(age)
		b, _ := json.Marshal(x)
		set(name, base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, b, []byte(name))), age)
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	provider, e := oidc.NewProvider(ctx, issuer)
	if e != nil {
		http.Error(w, "Account provider unavailable", 503)
		return
	}
	conf := oauth2.Config{ClientID: s.clientID, Endpoint: provider.Endpoint(), RedirectURL: s.Root + "/api/callback", Scopes: []string{"openid", "read:profile", "read:email"}}
	// This is a public PKCE client. Send client_id in the form without Basic auth.
	conf.Endpoint.AuthStyle = oauth2.AuthStyleInParams
	if route == "login" {
		next := r.URL.Query().Get("next")
		if !strings.HasPrefix(next, "/") || strings.HasPrefix(next, "//") || strings.Contains(next, "\\") {
			next = "/"
		}
		state := Token()
		verifier := oauth2.GenerateVerifier()
		seal("challenge", Session{User: state, Verifier: verifier, Next: next, Native: r.URL.Query().Get("native")}, 600)
		http.Redirect(w, r, conf.AuthCodeURL(state, oauth2.S256ChallengeOption(verifier), oidc.Nonce(state)), 302)
		return
	}
	temp, e := s.decode(r, "challenge")
	set("challenge", "", -1)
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
	session := Session{User: claims.Subject, Access: token.AccessToken, Name: profile.displayName(claims.Subject)}
	if temp.Native != "" {
		h, e := base64.RawURLEncoding.DecodeString(temp.Native)
		if e != nil || len(h) != 32 {
			http.Error(w, "Invalid proof", 400)
			return
		}
		code := Token()
		session.Exp = time.Now().Unix() + int64(age)
		encoded, _ := json.Marshal(session)
		body := base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, encoded, []byte("flowcydraw")))
		_, e = s.DB.Exec("INSERT INTO exchanges VALUES (?,?,?,?)", code, temp.Native, body, time.Now().Unix()+60)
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
	seal("flowcydraw", session, age)
	http.Redirect(w, r, s.Root+temp.Next, 302)
}

// A signed-in user's bearer token must only reach Flowcy, even in local builds.
var agentClient = http.Client{
	Timeout:       70 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

func (s *Server) agent(w http.ResponseWriter, r *http.Request, route, token string) {
	if token == "" {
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
	var body io.Reader
	if r.Method == "POST" {
		if media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type")); err != nil || media != "application/json" {
			http.Error(w, "JSON required", 415)
			return
		}
		const limit = 1 << 20
		data, err := io.ReadAll(io.LimitReader(r.Body, limit+1))
		if len(data) > limit {
			http.Error(w, "Request too large", 413)
			return
		}
		// Check the response mode without rewriting tool definitions or messages.
		var chat *struct{ Stream bool }
		if err != nil || json.Unmarshal(data, &chat) != nil || chat == nil || chat.Stream {
			http.Error(w, "Expected a non-streaming chat request", 400)
			return
		}
		body = bytes.NewReader(data)
	}
	req, err := http.NewRequestWithContext(r.Context(), r.Method, flowcyAPI+dest, body)
	if err != nil {
		http.Error(w, "Flowcy unavailable", 503)
		return
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	res, err := agentClient.Do(req)
	if err != nil {
		http.Error(w, "Flowcy unavailable", 503)
		return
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
