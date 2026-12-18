package api

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type agentTransport func(*http.Request) (*http.Response, error)

func (f agentTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestAgentProxy(t *testing.T) {
	t.Setenv("SESSION_SECRET", Token())
	t.Setenv("FLOWCY_BASE_URL", "https://ignored.invalid")
	s := &Server{Root: "http://localhost:3000"}
	aead, err := s.vault()
	if err != nil {
		t.Fatal(err)
	}
	request := func(method, path, body string) *http.Request {
		session, _ := json.Marshal(Session{User: "alice", Access: "test-token", Exp: time.Now().Add(time.Hour).Unix()})
		value := aead.Seal(nil, nil, session, []byte("flowcydraw"))
		r := httptest.NewRequest(method, "/api/agent/"+path, strings.NewReader(body))
		r.AddCookie(&http.Cookie{Name: "flowcydraw", Value: base64.RawURLEncoding.EncodeToString(value)})
		r.Header.Set("Content-Type", "application/json; charset=UTF-8")
		return r
	}
	original := agentClient.Transport
	t.Cleanup(func() { agentClient.Transport = original })

	const chat = `{"model":"test","stream":false,"messages":[{"role":"user","content":"Draw"}],"tools":[{"type":"function","function":{"name":"create_elements","parameters":{"type":"object"}}}],"tool_choice":"required"}`
	const calls = `{"choices":[{"finish_reason":"tool_calls","message":{"role":"assistant","content":null,"tool_calls":[{"id":"call_1","type":"function","function":{"name":"create_elements","arguments":"{\"labels\":[\"A\",\"B\"]}"}}]}}]}`
	for _, tc := range []struct {
		method, path, upstream, body, reply string
		status                              int
	}{
		{"GET", "models?label=all", "agent/models?label=chat", "", `{"models":[{"modelId":"test"}]}`, 200},
		{"GET", "usage", "agent/usage", "", `{"meters":[]}`, 200},
		{"POST", "chat", "chat/completions", chat, calls, 200},
		{"POST", "chat", "chat/completions", chat, `{"error":{"code":"rate_limited"}}`, 429},
		{"POST", "chat", "chat/completions", chat, `{"error":{"code":"model_not_allowed"}}`, 403},
		{"GET", "usage", "agent/usage", "", `{"error":"expired"}`, 401},
	} {
		t.Run(tc.path, func(t *testing.T) {
			agentClient.Transport = agentTransport(func(r *http.Request) (*http.Response, error) {
				if r.Method != tc.method || r.URL.String() != "https://www.flowcy.dev/api/v1/"+tc.upstream {
					t.Fatalf("unexpected destination %s %s", r.Method, r.URL)
				}
				if r.Header.Get("Authorization") != "Bearer test-token" || r.Header.Get("Cookie") != "" {
					t.Fatal("expected only the access token")
				}
				if tc.method == "POST" {
					body, err := io.ReadAll(r.Body)
					if err != nil || string(body) != tc.body || r.Header.Get("Content-Type") != "application/json" {
						t.Fatal("chat request changed")
					}
				} else if r.Body != nil {
					t.Fatal("GET unexpectedly included a body")
				}
				headers := http.Header{}
				if tc.status == 429 {
					headers.Set("Retry-After", "2")
				}
				return &http.Response{StatusCode: tc.status, Header: headers, Body: io.NopCloser(strings.NewReader(tc.reply))}, nil
			})
			w := httptest.NewRecorder()
			s.ServeHTTP(w, request(tc.method, tc.path, tc.body))
			if w.Code != tc.status || w.Body.String() != tc.reply || w.Header().Get("Cache-Control") != "no-store" ||
				(tc.status == 429 && w.Header().Get("Retry-After") != "2") {
				t.Fatalf("unexpected result %d %s %v", w.Code, w.Body, w.Header())
			}
		})
	}

	agentClient.Transport = agentTransport(func(*http.Request) (*http.Response, error) {
		t.Fatal("invalid request reached Flowcy")
		return nil, nil
	})
	badType := request("POST", "chat", chat)
	badType.Header.Set("Content-Type", "application/jsonp")
	for _, tc := range []struct {
		r    *http.Request
		want int
	}{
		{httptest.NewRequest("GET", "/api/agent/models", nil), 401},
		{request("GET", "other", ""), 404},
		{request("GET", "chat", ""), 405},
		{request("POST", "models", chat), 405},
		{badType, 415},
		{request("POST", "chat", "{"), 400},
		{request("POST", "chat", `{"stream":true}`), 400},
		{request("POST", "chat", strings.Repeat(" ", 1<<20)+chat), 413},
	} {
		w := httptest.NewRecorder()
		s.ServeHTTP(w, tc.r)
		if w.Code != tc.want {
			t.Errorf("%s %s: got %d, want %d", tc.r.Method, tc.r.URL, w.Code, tc.want)
		}
	}

	t.Run("no redirects", func(t *testing.T) {
		agentClient.Transport = agentTransport(func(r *http.Request) (*http.Response, error) {
			if r.URL.Host != "www.flowcy.dev" {
				t.Fatal("followed a redirect")
			}
			return &http.Response{StatusCode: 302, Header: http.Header{"Location": {"https://other.invalid"}}, Body: http.NoBody}, nil
		})
		w := httptest.NewRecorder()
		s.ServeHTTP(w, request("GET", "usage", ""))
		if w.Code != 502 || w.Header().Get("Location") != "" {
			t.Fatal("redirect was not rejected")
		}
	})
	t.Run("cancel", func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		agentClient.Transport = agentTransport(func(r *http.Request) (*http.Response, error) {
			cancel()
			if r.Context().Err() != context.Canceled {
				t.Fatal("upstream request was not cancelled")
			}
			return nil, context.Canceled
		})
		w := httptest.NewRecorder()
		s.ServeHTTP(w, request("POST", "chat", chat).WithContext(ctx))
		if w.Code != 503 {
			t.Fatalf("got %d", w.Code)
		}
	})
}
