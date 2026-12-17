package service

import (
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
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

type Session struct {
	User, Access, Verifier, Next, Native string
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
func (s *Server) identity(r *http.Request) (string, string, error) {
	session, e := s.decode(r, "flowcydraw")
	return session.User, session.Access, e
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
		issuer = "https://auth.rxlab.app"
	}
	if e != nil || os.Getenv("FLOWCY_CLIENT_ID") == "" || os.Getenv("FLOWCY_CLIENT_ID") == "replace_me" {
		http.Error(w, "Configure Flowcy OAuth and session secret", 503)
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
	conf := oauth2.Config{ClientID: os.Getenv("FLOWCY_CLIENT_ID"), ClientSecret: os.Getenv("FLOWCY_CLIENT_SECRET"), Endpoint: provider.Endpoint(), RedirectURL: s.Root + "/api/callback", Scopes: []string{"openid", "read:profile", "read:email"}}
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
	if temp.Native != "" {
		h, e := base64.RawURLEncoding.DecodeString(temp.Native)
		if e != nil || len(h) != 32 {
			http.Error(w, "Invalid proof", 400)
			return
		}
		code := Token()
		session, _ := json.Marshal(Session{User: claims.Subject, Access: token.AccessToken, Exp: time.Now().Unix() + int64(age)})
		body := base64.RawURLEncoding.EncodeToString(v.Seal(nil, nil, session, []byte("flowcydraw")))
		_, e = s.DB.Exec("INSERT INTO exchanges VALUES (?,?,?,?)", code, temp.Native, body, time.Now().Unix()+60)
		if e != nil {
			http.Error(w, "Unavailable", 503)
			return
		}
		http.Redirect(w, r, "flowcydraw://signed-in?code="+code, 302)
		return
	}
	seal("flowcydraw", Session{User: claims.Subject, Access: token.AccessToken}, age)
	http.Redirect(w, r, s.Root+temp.Next, 302)
}
func (s *Server) agent(w http.ResponseWriter, r *http.Request, route, token string) {
	dest := map[string]string{"agent/models": "agent/models", "agent/usage": "agent/usage", "agent/chat": "chat/completions"}[route]
	base := strings.TrimRight(os.Getenv("FLOWCY_BASE_URL"), "/")
	if token == "" || dest == "" || !strings.HasPrefix(base, "https://") || base == "https://your-flowcy-domain" {
		http.Error(w, "Flowcy unavailable", 503)
		return
	}
	if (route == "agent/chat" && (r.Method != "POST" || !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json"))) || (route != "agent/chat" && r.Method != "GET") {
		http.Error(w, "Invalid request", 405)
		return
	}
	req, err := http.NewRequestWithContext(r.Context(), r.Method, base+"/api/v1/"+dest, http.MaxBytesReader(w, r.Body, 1<<20))
	if err != nil {
		http.Error(w, "Flowcy unavailable", 503)
		return
	}
	req.Header.Set("Authorization", "Bearer "+token)
	req.Header.Set("Content-Type", "application/json")
	client := http.Client{Timeout: 70 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	res, err := client.Do(req)
	if err != nil {
		http.Error(w, "Flowcy unavailable", 503)
		return
	}
	defer res.Body.Close()
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(res.StatusCode)
	io.Copy(w, io.LimitReader(res.Body, 4<<20))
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
