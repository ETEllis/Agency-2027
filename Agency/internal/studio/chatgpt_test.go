package studio

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

type chatTransport func(*http.Request) (*http.Response, error)

func (f chatTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
func chatResponse(body string) *http.Response {
	return &http.Response{StatusCode: 200, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(body))}
}
func encryptedOffice(t *testing.T) *Office {
	t.Helper()
	o, err := OpenDevice(filepath.Join(t.TempDir(), "device"), base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{5}, 32)))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { o.Close() })
	return o
}
func setupRequest(t *testing.T, o *Office, host http.Handler, path, body string) *httptest.ResponseRecorder {
	t.Helper()
	method := "GET"
	if body != "" {
		method = "POST"
	}
	r := httptest.NewRequest(method, "http://127.0.0.1:7463/api/"+path, strings.NewReader(body))
	r.RemoteAddr = "127.0.0.1:57721"
	secret, e := os.ReadFile(filepath.Join(o.dir, "owner.token"))
	if e != nil {
		t.Fatal(e)
	}
	r.Header.Set("Authorization", "Bearer "+strings.TrimSpace(string(secret)))
	r.Header.Set("Content-Type", "application/json")
	rep := httptest.NewRecorder()
	host.ServeHTTP(rep, r)
	return rep
}
func TestBrowserChatGPTFromCleanDevice(t *testing.T) {
	o := encryptedOffice(t)
	host := o.Handler(nil)
	request := func(path, body string) *httptest.ResponseRecorder { return setupRequest(t, o, host, path, body) }
	var public struct{ Codex accountInfo }
	answer := request("setup", "")
	if json.Unmarshal(answer.Body.Bytes(), &public) != nil || !public.Codex.Browser || public.Codex.SignedIn {
		t.Fatal("missing browser option")
	}
	if request("setup/login", `{"action":"start"}`).Code != 403 {
		t.Fatal("bypassed local-only")
	}
	allow := false
	act(t, o, Action{Action: "localOnly", Enabled: &allow})
	signing, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	var authorize url.Values
	var exchanges, revoked, usage, refresh atomic.Int32
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		switch r.URL.String() {
		case chatIssuer + "/.well-known/jwks.json":
			b, _ := json.Marshal(payload{"keys": []payload{{"kid": "fixture", "kty": "RSA", "use": "sig", "alg": "RS256", "e": "AQAB", "n": base64.RawURLEncoding.EncodeToString(signing.N.Bytes())}}})
			return chatResponse(string(b)), nil
		case chatIssuer + "/api/accounts/oauth/token":
			if r.ParseForm() != nil || r.PostForm.Get("resource") != chatAPI || r.PostForm.Get("client_id") != "oaiapp_test" {
				t.Error("token exchange shape")
			}
			if r.PostForm.Get("grant_type") == "refresh_token" {
				refresh.Add(1)
				if r.PostForm.Get("refresh_token") != "opaque-renew" {
					t.Error("wrong refresh")
				}
				return chatResponse(`{"access_token":"rotated-token","refresh_token":"rotated-renew","expires_in":1800,"token_type":"Bearer"}`), nil
			}
			exchanges.Add(1)
			v := sha256.Sum256([]byte(r.PostForm.Get("code_verifier")))
			if base64.RawURLEncoding.EncodeToString(v[:]) != authorize.Get("code_challenge") || r.PostForm.Get("redirect_uri") != authorize.Get("redirect_uri") {
				t.Error("bad PKCE transaction")
			}
			claims := jwt.MapClaims{"iss": chatIssuer, "aud": "oaiapp_test", "nonce": authorize.Get("nonce"), "sub": "test-owner", "exp": time.Now().Add(time.Minute).Unix()}
			token := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
			token.Header["kid"] = "fixture"
			identity, e := token.SignedString(signing)
			if e != nil {
				t.Error(e)
			}
			b, _ := json.Marshal(payload{"access_token": "opaque-token", "id_token": identity, "token_type": "Bearer", "refresh_token": "opaque-renew", "expires_in": 45, "scope": chatScope})
			return chatResponse(string(b)), nil
		case chatAPI + "/models":
			if r.Header.Get("Authorization") != "Bearer rotated-token" {
				t.Error("unrefreshed token")
			}
			return chatResponse(`{"models":[{"slug":"permitted","display_name":"My plan","supported_reasoning_levels":[{"effort":"medium"},{"effort":"high"}],"default_reasoning_level":"medium","visibility":"list"},{"slug":"excluded","visibility":"hide"}]}`), nil
		case chatAPI + "/responses":
			usage.Add(1)
			var b payload
			if json.NewDecoder(r.Body).Decode(&b) != nil || b["store"] != false || b["stream"] != true || b["max_output_tokens"] != nil || b["model"] != "permitted" {
				t.Error("unsupported inference body")
			}
			if _, ok := b["input"].([]any); !ok {
				t.Error("wrong input format")
			}
			return chatResponse("data: {\"type\":\"response.output_text.delta\",\"delta\":\"Connected\"}\n\ndata: {\"type\":\"response.completed\",\"response\":{\"usage\":{\"input_tokens\":2,\"output_tokens\":1}}}\n\n"), nil
		case chatIssuer + "/api/accounts/oauth/revoke":
			if r.ParseForm() != nil || r.PostForm.Get("token") != "rotated-renew" {
				t.Error("revocation token")
			}
			revoked.Add(1)
			return chatResponse(""), nil
		default:
			t.Errorf("unexpected origin %s", r.URL.Host)
			return chatResponse("{}"), nil
		}
	})}
	start := request("setup/login", `{"action":"start"}`)
	if start.Code != 200 || json.Unmarshal(start.Body.Bytes(), &public) != nil || public.Codex.State != "pending" || !public.Codex.Browser {
		t.Fatal("no sign-in")
	}
	u, e := url.Parse(public.Codex.URI)
	if e != nil {
		t.Fatal(e)
	}
	authorize = u.Query()
	if u.Scheme != "https" || u.Host != "auth.openai.com" || authorize.Get("client_id") != "dynamic_agent_client" || authorize.Get("agent_name_hint") != "Agency" || authorize.Get("code_verifier") != "" {
		t.Fatal("sign-in parameters")
	}
	redirect := authorize.Get("redirect_uri")
	cb, err := url.Parse(redirect)
	if err != nil || cb.Hostname() != "127.0.0.1" || cb.Path != "/auth/callback" {
		t.Fatal("callback origin")
	}
	call := func(state string) int {
		resp, err := http.Get(redirect + "?" + url.Values{"code": {"grant"}, "state": {state}, "client_id": {"oaiapp_test"}}.Encode())
		if err != nil {
			t.Fatal("could not reach local sign-in callback")
		}
		defer resp.Body.Close()
		_, _ = io.Copy(io.Discard, resp.Body)
		return resp.StatusCode
	}
	if call("wrong") != 400 || exchanges.Load() != 0 {
		t.Fatal("accepted invalid state")
	}
	if call(authorize.Get("state")) != 200 || exchanges.Load() != 1 {
		t.Fatal("valid callback failed")
	}
	answer = request("setup", "")
	if json.Unmarshal(answer.Body.Bytes(), &public) != nil || !public.Codex.SignedIn || strings.Contains(answer.Body.String(), "opaque-") {
		t.Fatal("sign-in state")
	}
	model := request("setup/catalog", `{"provider":"codex"}`)
	if model.Code != 200 || !strings.Contains(model.Body.String(), "permitted") || strings.Contains(model.Body.String(), "excluded") || refresh.Load() != 1 || usage.Load() != 0 {
		t.Fatal("catalog or grant boundary")
	}
	act(t, o, Action{Action: "profile", Profile: &Profile{ID: "chat", Provider: "codex", Model: "permitted", Effort: "high"}})
	act(t, o, Action{Action: "test", Model: "chat"})
	if usage.Load() != 1 || refresh.Load() != 1 {
		t.Fatal("extra inference or token refresh")
	}
	raw, err := os.ReadFile(o.vault.path(chatVault))
	if err != nil || bytes.Contains(raw, []byte("rotated-token")) {
		t.Fatal("credential storage")
	}
	if request("setup/login", `{"action":"logout"}`).Code != 200 || revoked.Load() != 1 || o.account().ready() || o.account().Client != "oaiapp_test" {
		t.Fatal("logout boundary")
	}
	if _, err = o.chatToken(context.Background()); err == nil {
		t.Fatal("logged-out session usable")
	}
}

func chatOffice(t *testing.T) *Office {
	t.Helper()
	o := encryptedOffice(t)
	allow := false
	act(t, o, Action{Action: "localOnly", Enabled: &allow})
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		t.Errorf("unexpected ChatGPT transport request to %s", r.URL.Path)
		return nil, context.Canceled
	})}
	return o
}

func fixtureChatSession() chatSession {
	return chatSession{
		Client: "oaiapp_fixture", Subject: "private-subject", Access: "private-access", Refresh: "private-refresh",
		IDToken: "private-identity", Scope: chatScope, Expires: time.Now().UTC().Add(time.Hour),
		RefreshExpires: time.Now().UTC().Add(chatRefreshLifetime),
	}
}

func startChatFixture(t *testing.T, o *Office, host http.Handler) url.Values {
	t.Helper()
	w := setupRequest(t, o, host, "setup/login", `{"action":"start"}`)
	var reply struct{ Codex accountInfo }
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &reply) != nil || reply.Codex.State != "pending" || !reply.Codex.Browser || reply.Codex.SignedIn || strings.Contains(w.Body.String(), "private-") {
		t.Fatal("could not start a private host sign-in")
	}
	u, err := url.Parse(reply.Codex.URI)
	if err != nil || u.Scheme != "https" || u.Host != "auth.openai.com" || u.Path != "/api/accounts/authorize" {
		t.Fatal("incorrect authorization URL")
	}
	q := u.Query()
	redirect, err := url.Parse(q.Get("redirect_uri"))
	if err != nil || redirect.Scheme != "http" || redirect.Hostname() != "127.0.0.1" || redirect.Path != "/auth/callback" ||
		q.Get("scope") != chatScope || q.Get("state") == "" || q.Get("nonce") == "" || q.Has("id_token_hint") {
		t.Fatal("incorrect callback, scopes or identity leak")
	}
	return q
}

func chatCallback(q, params url.Values) int {
	params.Set("state", q.Get("state"))
	dst, err := url.Parse(q.Get("redirect_uri"))
	if err != nil || dst.Scheme != "http" || dst.Hostname() != "127.0.0.1" {
		return 0
	}
	dst.RawQuery = params.Encode()
	client := &http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	rep, err := client.Get(dst.String())
	if err != nil {
		return 0
	}
	defer rep.Body.Close()
	return rep.StatusCode
}

func TestChatGPTUnreadableCredentialStore(t *testing.T) {
	o := chatOffice(t)
	host := o.Handler(nil)
	path := o.vault.path(chatVault)
	p := fixtureChatSession()
	for _, damage := range []string{"missing", "corrupt ciphertext", "bad JSON", "null", "no subject"} {
		t.Run(damage, func(t *testing.T) {
			if err := o.saveAccount(p); err != nil || o.secret(chatVault) == "" {
				t.Fatal("could not warm a valid encrypted record")
			}
			var err error
			switch damage {
			case "missing":
				err = os.Remove(path)
			case "corrupt ciphertext":
				err = os.WriteFile(path, []byte("damaged"), 0600)
			case "bad JSON":
				err = o.vault.set(chatVault, "{")
			case "null":
				err = o.vault.set(chatVault, "null")
			case "no subject":
				err = o.vault.set(chatVault, `{"Client":"oaiapp_fixture","Refresh":"private-refresh"}`)
			}
			if err != nil {
				t.Fatal(err)
			}
			before, _ := os.ReadFile(path)
			if _, err := o.readAccount(); err != chatStoreError || o.account().ready() || !o.hasChatRegistration() {
				t.Fatal("unreadable storage treated as an empty or cached session")
			}
			for _, local := range []bool{true, false} {
				state := o.chatStatus(context.Background(), local)
				if !state.Browser || state.SignedIn || state.State != "failed" || state.URI != "" || strings.Contains(state.Message, "private-") {
					t.Fatal("storage error surfaced another identity or leaked credentials")
				}
			}
			for _, action := range []string{"start", "logout"} {
				w := setupRequest(t, o, host, "setup/login", "{\"action\":\""+action+"\"}")
				if w.Code != 503 || strings.Contains(w.Body.String(), "private-") || strings.Contains(w.Body.String(), "Signed out") {
					t.Fatalf("%s hid an inaccessible credential store (%d)", action, w.Code)
				}
			}
			after, _ := os.ReadFile(path)
			if !bytes.Equal(before, after) || !o.hasChatRegistration() {
				t.Fatal("failed sign-out modified the protected registration")
			}
		})
	}
}

func TestChatGPTFailedInitialSaveDoesNotLeaveMarker(t *testing.T) {
	o := chatOffice(t)
	if err := os.WriteFile(o.vault.dir, []byte("not a directory"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := o.saveAccount(fixtureChatSession()); err != chatStoreError || o.hasChatRegistration() {
		t.Fatal("an unsuccessful first write left an unreadable registration")
	}
}

func TestChatGPTRefreshRecovery(t *testing.T) {
	o := chatOffice(t)
	p := fixtureChatSession()
	p.Expires = time.Now().UTC().Add(-time.Minute)
	for _, tc := range []struct {
		name     string
		status   int
		body     string
		terminal bool
	}{
		{"invalid grant", 400, `{"error":"invalid_grant"}`, true},
		{"invalid refresh", 401, `{"error":{"code":"invalid_refresh_token"}}`, true},
		{"token expired", 400, `{"code":"token_expired"}`, true},
		{"refresh expired", 400, `{"error":"refresh_token_expired"}`, true},
		{"invalidated", 401, `{"error":"refresh_token_invalidated"}`, true},
		{"reused", 403, `{"error":"refresh_token_reused"}`, true},
		{"bad client", 400, `{"error":"invalid_client","error_description":"private-refresh"}`, false},
		{"network", 0, "", false},
		{"text", 400, `{"detail":"invalid_grant: private-refresh"}`, false},
		{"oversized", 400, `{"error":"invalid_grant"}` + strings.Repeat(" ", 8192), false},
		{"broken JSON", 400, "{\"error\":\"invalid_grant\"} trailing", false},
		{"busy", 429, `{"error":"invalid_grant"}`, false},
		{"service", 503, `{"error":"token_expired"}`, false},
		{"bad success", 200, `{"error":"invalid_grant"}`, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			if err := o.saveAccount(p); err != nil {
				t.Fatal(err)
			}
			o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
				if r.URL.String() != chatIssuer+"/api/accounts/oauth/token" || r.ParseForm() != nil || r.PostForm.Get("grant_type") != "refresh_token" ||
					r.PostForm.Get("client_id") != p.Client || r.PostForm.Get("refresh_token") != p.Refresh || r.PostForm.Has("scope") {
					t.Error("incorrect renewal request")
				}
				if tc.status == 0 {
					return nil, io.ErrUnexpectedEOF
				}
				rep := chatResponse(tc.body)
				rep.StatusCode = tc.status
				return rep, nil
			})}
			if key, err := o.chatToken(context.Background()); key != "" || err == nil || (err == chatExpired) != tc.terminal || strings.Contains(err.Error(), "private-") {
				t.Fatal("wrong recovery or exposed diagnostic")
			}
			record, err := o.readAccount()
			want := p
			if tc.terminal {
				want = p.registration()
			}
			if err != nil || record != want {
				t.Fatal("lost credentials or retained an unusable token")
			}
			for _, local := range []bool{true, false} {
				info := o.chatStatus(context.Background(), local)
				if !info.Browser || info.SignedIn == tc.terminal {
					t.Fatal("account status no longer matches the protected record")
				}
			}
		})
	}
	p.RefreshExpires = time.Now().UTC().Add(-time.Minute)
	if err := o.saveAccount(p); err != nil {
		t.Fatal(err)
	}
	if o.account().ready() {
		t.Fatal("an expired refresh token blocked reauthorization")
	}
	if _, err := o.chatToken(context.Background()); err != chatExpired || o.account() != p.registration() {
		t.Fatal("known expiry did not clear the token set")
	}
	q := startChatFixture(t, o, o.Handler(nil))
	if q.Get("client_id") != p.Client || q.Has("agent_name_hint") || q.Has("prompt") {
		t.Fatal("ordinary reauthorization did not reuse the registration")
	}
	o.chat.cancel(o.owner)
}

func TestChatGPTNarrowedRefreshScope(t *testing.T) {
	o := chatOffice(t)
	p := fixtureChatSession()
	p.Expires = time.Now().UTC().Add(-time.Minute)
	if err := o.saveAccount(p); err != nil {
		t.Fatal(err)
	}
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.String() != chatIssuer+"/api/accounts/oauth/token" {
			t.Error("attempted inference after plan access was removed")
		}
		return chatResponse(`{"access_token":"private-rotated","refresh_token":"private-renew","expires_in":3600,"token_type":"Bearer","scope":""}`), nil
	})}
	if _, err := o.chatCatalog(context.Background(), ""); err != chatDisabled {
		t.Fatal("empty granted scope inherited old permissions")
	}
	got := o.account()
	if got.ready() || got.registration() != p.registration() || got.Refresh != "private-renew" || got.IDToken != p.IDToken {
		t.Fatal("scope reduction lost identity or kept plan use enabled")
	}
	q := startChatFixture(t, o, o.Handler(nil))
	if q.Get("prompt") != "consent" || q.Get("client_id") != p.Client || q.Has("agent_name_hint") {
		t.Fatal("missing explicit reconsent")
	}
	o.chat.cancel(o.owner)
}

func TestChatGPTGrantIdentityAndConsent(t *testing.T) {
	o := chatOffice(t)
	host := o.Handler(nil)
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	var exchanged atomic.Int32
	var delayed atomic.Bool
	verifyStarted, release := make(chan struct{}), make(chan struct{})
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		switch r.URL.String() {
		case chatIssuer + "/api/accounts/oauth/token":
			exchanged.Add(1)
			if r.ParseForm() != nil || r.PostForm.Get("client_id") != "oaiapp_fixture" {
				t.Error("wrong registration")
			}
			pending, _ := o.chat.observe(o.owner, true)
			u, _ := url.Parse(pending.URI)
			subject, nonce, scope := "private-subject", u.Query().Get("nonce"), chatScope
			switch r.PostForm.Get("code") {
			case "without-plan":
				scope = "openid profile offline_access"
			case "different-person":
				subject = "private-other"
			case "bad-nonce":
				nonce = "another"
			case "late":
				delayed.Store(true)
			}
			claims := jwt.MapClaims{"iss": chatIssuer, "aud": "oaiapp_fixture", "nonce": nonce, "sub": subject, "exp": time.Now().Add(time.Minute).Unix()}
			tok := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
			tok.Header["kid"] = "fixture"
			signed, err := tok.SignedString(key)
			if err != nil {
				return nil, err
			}
			b, _ := json.Marshal(payload{"access_token": "private-access", "refresh_token": "private-refresh", "id_token": signed, "scope": scope, "expires_in": 3600, "token_type": "Bearer"})
			return chatResponse(string(b)), nil
		case chatIssuer + "/.well-known/jwks.json":
			if delayed.Swap(false) {
				close(verifyStarted)
				select {
				case <-release:
				case <-time.After(4 * time.Second):
					return nil, context.DeadlineExceeded
				}
			}
			b, _ := json.Marshal(payload{"keys": []payload{{"kid": "fixture", "kty": "RSA", "use": "sig", "alg": "RS256", "e": "AQAB", "n": base64.RawURLEncoding.EncodeToString(key.N.Bytes())}}})
			return chatResponse(string(b)), nil
		default:
			t.Error("plan request issued without direct scope")
			return nil, context.Canceled
		}
	})}
	first := startChatFixture(t, o, host)
	if status := chatCallback(first, url.Values{"code": {"without-plan"}, "client_id": {"oaiapp_fixture"}, "scope": {chatScope}}); status != 200 {
		t.Fatalf("valid identity refused (%d)", status)
	}
	p := o.account()
	if p.ready() || p.Client != "oaiapp_fixture" || p.Subject != "private-subject" || p.IDToken == "" || p.Refresh == "" {
		t.Fatal("lost the registration or trusted the callback scope")
	}
	if _, err := o.chatCatalog(context.Background(), ""); err != chatDisabled {
		t.Fatal("accepted plan use after declining consent")
	}
	status := setupRequest(t, o, host, "setup", "")
	var reply struct{ Codex accountInfo }
	if json.Unmarshal(status.Body.Bytes(), &reply) != nil || !reply.Codex.Available || reply.Codex.SignedIn || !strings.Contains(reply.Codex.Message, "plan access") || strings.Contains(status.Body.String(), p.IDToken) {
		t.Fatal("wrong declined-consent status")
	}
	retry := func() url.Values {
		t.Helper()
		q := startChatFixture(t, o, host)
		if q.Get("client_id") != p.Client || q.Has("agent_name_hint") || q.Get("prompt") != "consent" || q.Get("ext_agent_host_id") != first.Get("ext_agent_host_id") ||
			q.Get("state") == first.Get("state") || q.Get("nonce") == first.Get("nonce") || q.Get("code_challenge") == first.Get("code_challenge") {
			t.Fatal("reconsent failed to preserve host binding or renew proof values")
		}
		return q
	}
	for _, params := range []url.Values{
		{"code": {"valid"}, "client_id": {"oaiapp_other"}},
		{"code": {"valid"}, "client_id": {""}},
		{"code": {"valid", "other"}},
		{"code": {"valid"}, "error": {"access_denied"}},
		{"code": {"different-person"}},
		{"code": {"bad-nonce"}},
	} {
		if chatCallback(retry(), params) != 400 || o.account() != p {
			t.Fatal("untrusted callback changed the registration")
		}
	}
	if exchanged.Load() != 3 {
		t.Fatal("invalid callback exchanged a code")
	}
	late := retry()
	finished := make(chan int, 1)
	go func() { finished <- chatCallback(late, url.Values{"code": {"late"}}) }()
	select {
	case <-verifyStarted:
	case <-time.After(5 * time.Second):
		t.Fatal("no pending verification")
	}
	if !o.chat.cancel(o.owner) {
		t.Fatal("owner could not cancel")
	}
	current := retry()
	close(release)
	if code := <-finished; code != 409 || o.account() != p {
		t.Fatalf("cancelled attempt committed or returned success (%d)", code)
	}
	if chatCallback(current, url.Values{"code": {"valid"}}) != 200 || !o.account().ready() {
		t.Fatal("valid returning sign-in failed without a callback client ID")
	}
}

func TestChatGPTGrantOwnerIsolation(t *testing.T) {
	o := chatOffice(t)
	host := o.Handler(nil)
	start := startChatFixture(t, o, host)
	key, err := os.ReadFile(filepath.Join(o.dir, "owner.token"))
	if err != nil {
		t.Fatal(err)
	}
	owner := strings.TrimSpace(string(key))
	paired := act(t, o, Action{Action: "pair", Name: "Second owner", Owner: true})
	call := func(key, action, header string) *httptest.ResponseRecorder {
		t.Helper()
		method, path, body := "GET", "setup", ""
		if action != "" {
			method, path, body = "POST", "setup/login", "{\"action\":\""+action+"\"}"
		}
		r := httptest.NewRequest(method, "http://127.0.0.1:7463/api/"+path, strings.NewReader(body))
		r.RemoteAddr = "127.0.0.1:33271"
		r.Header.Set("Authorization", "Bearer "+key)
		r.Header.Set("Content-Type", "application/json")
		if header == "remote" {
			r.RemoteAddr = "192.0.2.4:5050"
		} else if header != "" {
			r.Header.Set(header, "private-proxy")
		}
		out := httptest.NewRecorder()
		host.ServeHTTP(out, r)
		return out
	}
	for _, source := range []string{"remote", "Forwarded", "X-Forwarded-For", "X-Forwarded-Proto", "X-Forwarded-Host", "X-Real-IP", "paired"} {
		identity, header := owner, source
		if source == "paired" {
			identity, header = paired.Token, ""
		}
		for _, action := range []string{"", "start", "cancel", "logout"} {
			result := call(identity, action, header)
			if action != "" && result.Code < 400 || strings.Contains(result.Body.String(), start.Get("state")) || strings.Contains(result.Body.String(), "auth.openai.com") {
				t.Fatalf("grant ownership bypass by %s (%s)", source, action)
			}
		}
	}
	if result := call(owner, "", ""); !strings.Contains(result.Body.String(), start.Get("state")) {
		t.Fatal("owner lost the pending grant")
	}
	if !o.chat.cancel(o.owner) {
		t.Fatal("unable to cancel")
	}
	temporary := token()
	id := digest([]byte(temporary))
	o.sessionMu.Lock()
	o.sessions[id] = browserSession{Device: "owner", Until: time.Now().Add(time.Minute)}
	o.sessionMu.Unlock()
	result := call(temporary, "start", "")
	var state struct{ Codex accountInfo }
	if result.Code != 200 || json.Unmarshal(result.Body.Bytes(), &state) != nil || state.Codex.URI == "" {
		t.Fatal("failed to initiate a valid cookie session")
	}
	address, err := url.Parse(state.Codex.URI)
	if err != nil {
		t.Fatal(err)
	}
	o.sessionMu.Lock()
	delete(o.sessions, id)
	o.sessionMu.Unlock()
	if chatCallback(address.Query(), url.Values{"code": {"test"}, "client_id": {"oaiapp_fixture"}}) != 409 || o.hasChatRegistration() {
		t.Fatal("lost session authorized a callback")
	}
}

func TestChatGPTLogoutStopsPlanRequestsAndAgentJobs(t *testing.T) {
	o := chatOffice(t)
	p := fixtureChatSession()
	if err := o.saveAccount(p); err != nil {
		t.Fatal(err)
	}
	if err := o.change(func(tx *txn) error {
		tx.Profiles = append(tx.Profiles, Profile{ID: "plan", Provider: "codex", Model: "fixture", BrowserLogin: true, Ready: true}, Profile{ID: "standalone", Provider: "codex", Ready: true})
		tx.DefaultModel = "plan"
		for _, j := range []Job{
			{ID: "whole", Model: "plan", Status: "queued"},
			{ID: "single", Model: "local", Status: "running"},
			{ID: "unaffected", Model: "local", Status: "queued"},
			{ID: "cli", Model: "standalone", Status: "running"},
			{ID: "finished", Model: "plan", Status: "completed"},
		} {
			j.Home = tx.Node
			tx.Jobs = append(tx.Jobs, j)
		}
		tx.Runs["single"] = Preset{Roles: []Role{{Partners: []Agent{{ID: "one", Model: "plan"}}}}}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	planCache := choiceKey(Profile{Provider: "codex", Model: "fixture"})
	localCache := choiceKey(Profile{Provider: "ollama", Model: "local"})
	o.catalogs.Store(planCache, modelChoice{ID: "fixture"})
	o.catalogs.Store(localCache, modelChoice{ID: "local"})
	jobCtx, stopJob := context.WithCancel(context.Background())
	defer stopJob()
	o.mu.Lock()
	o.running["single"] = stopJob
	o.mu.Unlock()
	started := make(chan struct{}, 2)
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		switch r.URL.String() {
		case chatAPI + "/models", chatAPI + "/responses":
			started <- struct{}{}
			// A provider can deliver a complete response after cancellation.
			select {
			case <-r.Context().Done():
			case <-ctx.Done():
				return nil, ctx.Err()
			}
			if r.URL.Path == "/v1/models" {
				return chatResponse(`{"models":[{"slug":"stale","visibility":"list"}]}`), nil
			}
			return chatResponse("data: {\"type\":\"response.output_text.delta\",\"delta\":\"stale\"}\n\ndata: {\"type\":\"response.completed\"}\n\n"), nil
		case chatIssuer + "/api/accounts/oauth/revoke":
			if jobCtx.Err() == nil || o.account().ready() {
				t.Error("late revocation let jobs keep running")
			}
			if _, err := o.chatCatalog(ctx, ""); err == nil {
				t.Error("new requests accepted while signing out")
			}
			return chatResponse(""), nil
		default:
			return nil, context.Canceled
		}
	})}
	results := make(chan bool, 2)
	go func() {
		items, err := o.chatCatalog(ctx, "")
		results <- err != nil && len(items) == 0
	}()
	go func() {
		stream := &streamAdapter{p: Profile{Model: "fixture"}, emit: func(string) error { t.Error("delivered stale output"); return nil }}
		err := o.chatReply(ctx, stream, "", "")
		results <- err != nil && stream.stats.Text == ""
	}()
	for range 2 {
		select {
		case <-started:
		case <-ctx.Done():
			t.Fatal("plan requests did not start")
		}
	}
	confirmed, err := o.endChat(ctx)
	if err != nil || !confirmed || o.account() != p.registration() {
		t.Fatal("logout did not preserve only the registration")
	}
	for range 2 {
		select {
		case clean := <-results:
			if !clean {
				t.Fatal("returned results from a signed-out account")
			}
		case <-ctx.Done():
			t.Fatal("live request not cancelled")
		}
	}
	_, planCached := o.catalogs.Load(planCache)
	_, localCached := o.catalogs.Load(localCache)
	if planCached || !localCached {
		t.Fatal("logout cleared the wrong model catalog")
	}
	s := o.Snapshot(ownerDevice)
	if s.DefaultModel != "" || o.d.profile("plan").Ready || !o.d.profile("standalone").Ready {
		t.Fatal("incorrect default or profile after logout")
	}
	for id, want := range map[string]string{"whole": "paused", "single": "paused", "unaffected": "queued", "cli": "running", "finished": "completed"} {
		if j := o.d.job(id); j == nil || j.Status != want {
			t.Fatalf("unexpected job status for %s", id)
		}
	}
}

func TestChatGPTLogoutWhileRotating(t *testing.T) {
	o := chatOffice(t)
	p := fixtureChatSession()
	p.Expires = time.Now().UTC().Add(-time.Minute)
	if err := o.saveAccount(p); err != nil {
		t.Fatal(err)
	}
	started := make(chan struct{})
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	var refreshes, revocations atomic.Int32
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		switch r.URL.String() {
		case chatIssuer + "/api/accounts/oauth/token":
			if refreshes.Add(1) != 1 {
				t.Error("rotation raced another renewal")
				return nil, context.Canceled
			}
			close(started)
			select {
			case <-r.Context().Done():
			case <-ctx.Done():
				return nil, ctx.Err()
			}
			return chatResponse(`{"access_token":"private-new","refresh_token":"private-replacement","expires_in":3600,"token_type":"Bearer"}`), nil
		case chatIssuer + "/api/accounts/oauth/revoke":
			revocations.Add(1)
			if r.ParseForm() != nil || r.PostForm.Get("token") != "private-replacement" || r.PostForm.Get("client_id") != p.Client {
				t.Error("revocation did not use the completed token rotation")
			}
			return chatResponse(""), nil
		default:
			t.Error("request issued during logout")
			return nil, context.Canceled
		}
	})}
	done := make(chan error, 2)
	for range 2 {
		go func() { _, err := o.chatCatalog(ctx, ""); done <- err }()
	}
	select {
	case <-started:
	case <-ctx.Done():
		t.Fatal("refresh did not start")
	}
	confirmed, err := o.endChat(ctx)
	if !confirmed || err != nil || o.account() != p.registration() || refreshes.Load() != 1 || revocations.Load() != 1 {
		t.Fatal("logout lost or resurrected a rotating grant")
	}
	for range 2 {
		select {
		case err := <-done:
			if err == nil {
				t.Fatal("successful response escaped logout")
			}
		case <-ctx.Done():
			t.Fatal("sign-out left a request pending")
		}
	}
}

func TestChatGPTUnconfirmedRevocation(t *testing.T) {
	o := chatOffice(t)
	p := fixtureChatSession()
	host := o.Handler(nil)
	var calls atomic.Int32
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.String() != chatIssuer+"/api/accounts/oauth/revoke" {
			t.Error("unexpected network request")
		}
		if calls.Add(1) == 1 {
			return nil, io.ErrUnexpectedEOF
		}
		response := chatResponse("private-error")
		response.StatusCode = 503
		return response, nil
	})}
	for _, local := range []bool{false, true} {
		if err := o.saveAccount(p); err != nil {
			t.Fatal(err)
		}
		if local {
			act(t, o, Action{Action: "localOnly", Enabled: &local})
		}
		w := setupRequest(t, o, host, "setup/login", `{"action":"logout"}`)
		var status struct{ Codex accountInfo }
		if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &status) != nil || status.Codex.SignedIn || !status.Codex.Browser ||
			!strings.Contains(status.Codex.Message, "remote revocation") || strings.Contains(w.Body.String(), "private-") ||
			o.account() != p.registration() || calls.Load() != 3 {
			t.Fatal("unconfirmed remote revocation or local-only policy was mishandled")
		}
	}
}

func TestChatGPTDesktopVaultCapacityAndMigration(t *testing.T) {
	for _, legacy := range []bool{false, true} {
		name := "new"
		if legacy {
			name = "legacy"
		}
		t.Run(name, func(t *testing.T) {
			o := office(t)
			record := fixtureChatSession()
			var key string
			var locked bool
			o.chat.ring = &chatKeyring{
				read: func() (string, error) {
					if locked {
						return "", os.ErrPermission
					}
					return key, nil
				},
				write: func(v string) error {
					if locked || len(v) > 2560 {
						return os.ErrPermission
					}
					key = v
					return nil
				},
			}
			if legacy {
				data, _ := json.Marshal(record)
				key = string(data)
				if err := os.WriteFile(filepath.Join(o.dir, "chatgpt.connected"), []byte("1\n"), 0600); err != nil {
					t.Fatal(err)
				}
				if o.account() != record {
					t.Fatal("legacy account lost")
				}
			}
			record.Access = strings.Repeat("private-access", 600)
			record.IDToken = strings.Repeat("private-identity", 350)
			if err := o.saveAccount(record); err != nil || o.account() != record || !strings.HasPrefix(key, chatKeyPrefix) || strings.Contains(key, "private-") {
				t.Fatal("large desktop record was not protected")
			}
			store, err := o.desktopChatStore(key)
			if err != nil {
				t.Fatal(err)
			}
			file := store.path(chatRecord)
			data, err := os.ReadFile(file)
			if err != nil || bytes.Contains(data, []byte("private-")) || bytes.Contains(data, []byte(key)) {
				t.Fatal("plaintext desktop credentials")
			}
			locked = true
			if confirmed, err := o.endChat(context.Background()); err != chatStoreError || confirmed || o.account().ready() {
				t.Fatal("locked desktop keyring yielded a false logout")
			}
			locked = false
			if o.account() != record {
				t.Fatal("failed sign-out changed desktop credentials")
			}
			if confirmed, err := o.endChat(context.Background()); err != nil || confirmed || o.account() != record.registration() {
				t.Fatal("local-only logout did not erase credentials")
			}
			if err := os.WriteFile(file, []byte("tampered"), 0600); err != nil {
				t.Fatal(err)
			}
			if _, err := o.readAccount(); err != chatStoreError {
				t.Fatal("corrupt desktop record accepted")
			}
		})
	}
}

func TestChatGPTExpiredRequestDoesNotReplayInference(t *testing.T) {
	o := chatOffice(t)
	p := fixtureChatSession()
	if err := o.saveAccount(p); err != nil {
		t.Fatal(err)
	}
	var billed, renewed, listed atomic.Int32
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		switch r.URL.String() {
		case chatAPI + "/responses":
			billed.Add(1)
			rep := chatResponse(`{"error":{"code":"token_expired","message":"private-access"}}`)
			rep.StatusCode = 401
			return rep, nil
		case chatIssuer + "/api/accounts/oauth/token":
			renewed.Add(1)
			return chatResponse(`{"access_token":"private-new","refresh_token":"private-replacement","expires_in":3600,"token_type":"Bearer"}`), nil
		case chatAPI + "/models":
			listed.Add(1)
			if r.Header.Get("Authorization") != "Bearer private-new" {
				t.Error("used a rejected access token")
			}
			return chatResponse(`{"models":[{"slug":"live","visibility":"list"}]}`), nil
		}
		return nil, context.Canceled
	})}
	expired, cancel := context.WithDeadline(context.Background(), time.Now().Add(-time.Second))
	defer cancel()
	if _, err := o.chatCatalog(expired, ""); err != context.DeadlineExceeded || listed.Load() != 0 {
		t.Fatal("expired request reached the model API")
	}
	stream := &streamAdapter{p: Profile{Model: "fixture"}}
	if err := o.chatReply(context.Background(), stream, "", ""); err == nil || strings.Contains(err.Error(), "private-") || billed.Load() != 1 || renewed.Load() != 0 {
		t.Fatal("expired request was replayed or leaked credentials")
	}
	if list, err := o.chatCatalog(context.Background(), ""); err != nil || len(list) != 1 || renewed.Load() != 1 || billed.Load() != 1 {
		t.Fatal("explicit retry did not renew exactly once")
	}
	updated := o.account()
	stale := chatResponse(`{"error":"token_expired"}`)
	stale.StatusCode = 401
	defer stale.Body.Close()
	if err := o.chatRequestFailure(context.Background(), p.Access, stale); err == nil || o.account() != updated {
		t.Fatal("old 401 invalidated a new grant")
	}
	for _, code := range []int{401, 403, 429, 503} {
		rep := chatResponse(`{"detail":"token_expired private-access"}`)
		rep.StatusCode = code
		if err := o.chatRequestFailure(context.Background(), updated.Access, rep); err == nil || strings.Contains(err.Error(), "private-") || o.account() != updated {
			t.Fatalf("unstructured failure %d damaged the grant or exposed the response", code)
		}
		rep.Body.Close()
	}
}

func TestChatGPTHostedPermissionDuringKeychainUnlock(t *testing.T) {
	o := office(t)
	allow := false
	act(t, o, Action{Action: "localOnly", Enabled: &allow})
	if err := os.WriteFile(filepath.Join(o.dir, "chatgpt.connected"), []byte("1\n"), 0600); err != nil {
		t.Fatal(err)
	}
	p := fixtureChatSession()
	p.Expires = time.Now().UTC().Add(-time.Second)
	raw, _ := json.Marshal(p)
	waiting, release := make(chan struct{}), make(chan struct{})
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	o.chat.ring = &chatKeyring{read: func() (string, error) {
		close(waiting)
		select {
		case <-release:
			return string(raw), nil
		case <-ctx.Done():
			return "", ctx.Err()
		}
	}}
	o.chat.network = &http.Client{Transport: chatTransport(func(*http.Request) (*http.Response, error) {
		t.Error("a stale permission reached the token or model endpoint")
		return nil, context.Canceled
	})}
	done := make(chan error, 1)
	go func() { _, err := o.chatCatalog(ctx, ""); done <- err }()
	select {
	case <-waiting:
	case <-ctx.Done():
		t.Fatal("missing credential read")
	}
	block := true
	act(t, o, Action{Action: "localOnly", Enabled: &block})
	close(release)
	if err := <-done; err != denied {
		t.Fatal("ignored a routing policy change during credential lookup")
	}
}

func TestChatGPTConcurrentRefreshIsSerialized(t *testing.T) {
	o := chatOffice(t)
	p := fixtureChatSession()
	p.Expires = time.Now().UTC().Add(-time.Minute)
	if err := o.saveAccount(p); err != nil {
		t.Fatal(err)
	}
	var calls atomic.Int32
	o.chat.network = &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		calls.Add(1)
		if r.URL.String() != chatIssuer+"/api/accounts/oauth/token" || r.ParseForm() != nil || r.PostForm.Get("refresh_token") != p.Refresh {
			t.Error("unexpected concurrent token grant")
		}
		return chatResponse("{\"access_token\":\"private-new\",\"refresh_token\":\"private-replacement\",\"expires_in\":3600,\"token_type\":\"Bearer\"}"), nil
	})}
	start, results := make(chan struct{}), make(chan bool, 8)
	for range cap(results) {
		go func() {
			<-start
			value, err := o.chatToken(context.Background())
			results <- value == "private-new" && err == nil
		}()
	}
	close(start)
	for range cap(results) {
		if !<-results {
			t.Fatal("renewal did not return the latest token")
		}
	}
	if calls.Load() != 1 || o.account().Refresh != "private-replacement" {
		t.Fatal("reused a rotating refresh grant")
	}
}
