package studio

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/zalando/go-keyring"
)

// Agency is a public open-source client. All secrets stay in the OS keyring
// or the device's encrypted store. Browser clients receive a short-lived
// authorization URL, never an identity, access, refresh or API token.
const chatIssuer = "https://auth.openai.com"
const chatAPI = "https://api.openai.com/v1"
const chatScope = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
const chatVault = "chatgpt.official"

const chatRefreshLifetime = 30 * 24 * time.Hour

var chatClientID = regexp.MustCompile("^oaiapp_[A-Za-z0-9_-]{1,249}$")

const (
	chatStoreError = catalogProblem("Couldn’t read or update ChatGPT credentials. Unlock or repair the credential store and try again.")
	chatExpired    = catalogProblem("This ChatGPT session has expired. Continue with ChatGPT to sign in again.")
	chatDisabled   = catalogProblem("You signed in without sharing your ChatGPT plan. Continue with ChatGPT to allow plan access, or choose another model.")
)

type chatSession struct {
	Client, Subject, IDToken, Access, Refresh, Scope string
	Expires, RefreshExpires                          time.Time
}

func (s chatSession) direct() bool {
	return slices.Contains(strings.Fields(s.Scope), "chatgpt.tokens.use.direct")
}

func (s chatSession) renewable() bool {
	expiry := s.RefreshExpires
	if expiry.IsZero() {
		// Older records only tracked access expiry. Allow for their last
		// access lifetime and let the server confirm borderline cases.
		expiry = s.Expires.Add(chatRefreshLifetime)
	}
	return s.Refresh != "" && expiry.After(time.Now())
}

func (s chatSession) ready() bool {
	return s.Access != "" && s.Client != "" && s.Subject != "" && s.direct() && (s.Expires.After(time.Now()) || s.renewable())
}

func (s chatSession) registration() chatSession {
	return chatSession{Client: s.Client, Subject: s.Subject}
}

type chatGrant struct {
	Access   string  `json:"access_token"`
	Refresh  string  `json:"refresh_token"`
	Identity string  `json:"id_token"`
	Seconds  int     `json:"expires_in"`
	Type     string  `json:"token_type"`
	Scope    *string `json:"scope"`
}
type chatLogin struct {
	mu         sync.Mutex
	session    string
	stop       context.CancelFunc
	status     accountInfo
	network    *http.Client
	ring       *chatKeyring
	signingOut atomic.Bool
	plans      map[context.Context]context.CancelFunc
	// No office locks are acquired while accessing the credential store.
	storeMu sync.Mutex
	// Serializes a rotating refresh token with sign-out and reauthorization.
	tokenMu sync.Mutex
}

func (l *chatLogin) client() *http.Client {
	if l.network != nil {
		return l.network
	}
	return &http.Client{Timeout: 20 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
}

// Full OAuth records exceed the value limits of Windows Credential Manager
// and the macOS keyring adapter. Keep a 32-byte wrapping key in the keyring
// and use the same atomic, authenticated store as the embedded app.
const chatKeyPrefix = "agency-chat-v1:"
const chatRecord = chatVault + ".desktop"

type chatKeyring struct {
	read  func() (string, error)
	write func(string) error
}

func (o *Office) chatKeyring() chatKeyring {
	if o.chat.ring != nil {
		return *o.chat.ring
	}
	name := o.secretName(chatVault)
	return chatKeyring{
		read:  func() (string, error) { return keyring.Get(name, "provider") },
		write: func(value string) error { return keyring.Set(name, "provider", value) },
	}
}

func (o *Office) desktopChatStore(key string) (*deviceStore, error) {
	encoded, ok := strings.CutPrefix(key, chatKeyPrefix)
	raw, err := base64.RawURLEncoding.DecodeString(encoded)
	defer clear(raw)
	if !ok || err != nil || len(raw) != 32 {
		return nil, chatStoreError
	}
	block, err := aes.NewCipher(raw)
	if err != nil {
		return nil, chatStoreError
	}
	aead, err := cipher.NewGCMWithRandomNonce(block)
	if err != nil {
		return nil, chatStoreError
	}
	return &deviceStore{aead: aead, dir: filepath.Join(o.dir, "credentials")}, nil
}

func (o *Office) writeChatRecord(data string, firstWrite bool) error {
	if o.vault != nil {
		return o.vault.set(chatVault, data)
	}
	ring := o.chatKeyring()
	var key string
	if !firstWrite {
		var err error
		key, err = ring.read()
		if err != nil {
			return err
		}
	}
	// Old releases kept a JSON record directly in the keyring. Migrate
	// on the next update, after the ciphertext has been committed.
	install := !strings.HasPrefix(key, chatKeyPrefix)
	if install {
		key = chatKeyPrefix + token()
	}
	store, err := o.desktopChatStore(key)
	if err != nil {
		return err
	}
	if err := store.set(chatRecord, data); err != nil {
		return err
	}
	if install {
		if err := ring.write(key); err != nil {
			_ = store.set(chatRecord, "")
			return err
		}
	}
	return nil
}

// An unreadable marker must never cause a fallback to another account.
func (o *Office) hasChatRegistration() bool {
	_, err := os.Lstat(filepath.Join(o.dir, "chatgpt.connected"))
	return !os.IsNotExist(err)
}

// Callers which only need a readiness check can fail closed. All operations
// that change credentials or report account status must handle read errors.
func (o *Office) account() chatSession {
	if o.chat.signingOut.Load() {
		return chatSession{}
	}
	p, _ := o.readAccount()
	return p
}

func (o *Office) readAccount() (chatSession, error) {
	o.chat.storeMu.Lock()
	defer o.chat.storeMu.Unlock()
	info, err := os.Lstat(filepath.Join(o.dir, "chatgpt.connected"))
	if os.IsNotExist(err) {
		return chatSession{}, nil
	}
	if err != nil || !info.Mode().IsRegular() {
		return chatSession{}, chatStoreError
	}
	// Always read the protected record. A cached provider secret can outlive
	// a locked keyring, a damaged vault or a separately revoked credential.
	var raw string
	if o.vault != nil {
		raw, err = o.vault.get(chatVault)
	} else {
		raw, err = o.chatKeyring().read()
		if err == nil && strings.HasPrefix(raw, chatKeyPrefix) {
			store, e := o.desktopChatStore(raw)
			if e != nil {
				return chatSession{}, chatStoreError
			}
			raw, err = store.get(chatRecord)
		}
	}
	var p chatSession
	if err != nil || json.Unmarshal([]byte(raw), &p) != nil || !chatClientID.MatchString(p.Client) || strings.TrimSpace(p.Subject) == "" {
		return chatSession{}, chatStoreError
	}
	return p, nil
}

func (o *Office) saveAccount(s chatSession) error {
	data, err := json.Marshal(s)
	if err != nil || !chatClientID.MatchString(s.Client) || strings.TrimSpace(s.Subject) == "" {
		return chatStoreError
	}
	o.chat.storeMu.Lock()
	defer o.chat.storeMu.Unlock()
	marker := filepath.Join(o.dir, "chatgpt.connected")
	info, err := os.Lstat(marker)
	created := os.IsNotExist(err)
	if created {
		f, e := os.OpenFile(marker, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if e != nil {
			return chatStoreError
		}
		_, e = f.WriteString("1\n")
		if closeErr := f.Close(); e != nil || closeErr != nil {
			_ = os.Remove(marker)
			return chatStoreError
		}
	} else if err != nil || !info.Mode().IsRegular() {
		return chatStoreError
	}
	if err = o.writeChatRecord(string(data), created); err != nil {
		if created {
			_ = os.Remove(marker)
		}
		return chatStoreError
	}
	o.secrets.Delete(chatVault)
	return nil
}

func directClient(r *http.Request) bool {
	remote, _, err := net.SplitHostPort(r.RemoteAddr)
	host := r.Host
	if h, _, e := net.SplitHostPort(host); e == nil {
		host = h
	}
	dev := requestDevice(r.Context())
	if err != nil || !localAddr(remote) || !localAddr(strings.Trim(host, "[]")) || dev.ID != "owner" || !dev.Owner {
		return false
	}
	for name := range r.Header {
		switch strings.ToLower(name) {
		case "forwarded", "x-forwarded-for", "x-forwarded-host", "x-forwarded-proto", "x-real-ip":
			return false
		}
	}
	return true
}

func (o *Office) chatStatus(ctx context.Context, localClient bool) accountInfo {
	if o.chat.signingOut.Load() {
		return accountInfo{Browser: true, Method: "none", State: "idle", Message: "Signing out of ChatGPT."}
	}
	profile, err := o.readAccount()
	if err != nil {
		return accountInfo{Browser: true, Method: "none", State: "failed", Message: err.Error()}
	}
	if profile.ready() {
		return accountInfo{Browser: true, Available: true, SignedIn: true, Method: "chatgpt", State: "signedIn", Message: "ChatGPT is connected."}
	}
	if profile.Client == "" {
		if !localClient {
			return loginStatus(ctx)
		}
		if o.vault == nil {
			if state := loginStatus(ctx); state.SignedIn {
				return state
			}
		}
	}
	message := "Continue with ChatGPT in your browser."
	switch {
	case !localClient:
		message = "Continue with ChatGPT on the device running this office."
	case profile.Access != "" && !profile.direct():
		message = chatDisabled.Error()
	case profile.Access != "":
		message = chatExpired.Error()
	}
	return accountInfo{Browser: true, Available: true, Method: "none", State: "idle", Message: message}
}

// Interpret only complete, bounded machine-readable errors. Provider
// diagnostics may contain sensitive text and must never reach the UI.
func chatErrorCode(body io.Reader) string {
	const limit = 8 << 10
	raw, err := io.ReadAll(io.LimitReader(body, limit+1))
	var data struct {
		Error json.RawMessage
		Code  string
	}
	if err != nil || len(raw) > limit || json.Unmarshal(raw, &data) != nil {
		return ""
	}
	if len(data.Error) == 0 {
		return data.Code
	}
	var code string
	if json.Unmarshal(data.Error, &code) == nil {
		return code
	}
	var detail struct{ Code string }
	if json.Unmarshal(data.Error, &detail) != nil {
		return ""
	}
	return detail.Code
}

func chatGrantFailure(resp *http.Response, refresh bool) error {
	if !refresh {
		return catalogProblem("ChatGPT couldn’t complete sign-in. Start again.")
	}
	switch resp.StatusCode {
	case http.StatusBadRequest, http.StatusUnauthorized, http.StatusForbidden:
		switch chatErrorCode(resp.Body) {
		case "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused":
			return chatExpired
		case "invalid_client":
			return catalogProblem("OpenAI did not recognize this ChatGPT client. Check the registration on this device.")
		}
	}
	return catalogProblem("Couldn’t renew ChatGPT access. Please try again later.")
}

func (l *chatLogin) grant(ctx context.Context, form url.Values) (chatGrant, error) {
	var g chatGrant
	form.Set("resource", chatAPI)
	r, err := http.NewRequestWithContext(ctx, "POST", chatIssuer+"/api/accounts/oauth/token", strings.NewReader(form.Encode()))
	if err != nil {
		return g, err
	}
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	response, err := l.client().Do(r)
	if err != nil {
		if ctx.Err() != nil {
			return g, ctx.Err()
		}
		return g, catalogProblem("Couldn’t reach OpenAI. Check your connection.")
	}
	defer response.Body.Close()
	refresh := form.Get("grant_type") == "refresh_token"
	if response.StatusCode != http.StatusOK {
		return chatGrant{}, chatGrantFailure(response, refresh)
	}
	const limit = 96 << 10
	raw, err := io.ReadAll(io.LimitReader(response.Body, limit+1))
	if err != nil || len(raw) > limit || json.Unmarshal(raw, &g) != nil ||
		g.Access == "" || strings.ContainsAny(g.Access, " \r\n\t\x00") || g.Seconds <= 0 || g.Seconds > 365*24*3600 || !strings.EqualFold(g.Type, "Bearer") {
		return chatGrant{}, chatGrantFailure(response, refresh)
	}
	return g, nil
}

func (l *chatLogin) verify(ctx context.Context, client, nonce, raw string) (string, error) {
	invalid := errors.New("Couldn’t verify this ChatGPT account. Start again.")
	if raw == "" || nonce == "" || client == "" {
		return "", invalid
	}
	req, err := http.NewRequestWithContext(ctx, "GET", chatIssuer+"/.well-known/jwks.json", nil)
	if err != nil {
		return "", invalid
	}
	resp, err := l.client().Do(req)
	if err != nil {
		return "", invalid
	}
	defer resp.Body.Close()
	var keys struct {
		Keys []struct{ Kid, Kty, N, E, Use, Alg string }
	}
	if resp.StatusCode != 200 || json.NewDecoder(io.LimitReader(resp.Body, 256<<10)).Decode(&keys) != nil {
		return "", invalid
	}
	claims := struct {
		jwt.RegisteredClaims
		Nonce string `json:"nonce"`
	}{}
	parsed, err := jwt.ParseWithClaims(raw, &claims, func(t *jwt.Token) (any, error) {
		id, _ := t.Header["kid"].(string)
		if id == "" {
			return nil, invalid
		}
		for _, j := range keys.Keys {
			if j.Kid != id || j.Kty != "RSA" || j.Use != "" && j.Use != "sig" || j.Alg != "" && j.Alg != "RS256" {
				continue
			}
			n, e1 := base64.RawURLEncoding.DecodeString(j.N)
			exp, e2 := base64.RawURLEncoding.DecodeString(j.E)
			if e1 != nil || e2 != nil || len(n) < 256 || len(n) > 1024 || len(exp) < 1 || len(exp) > 4 {
				return nil, invalid
			}
			var b [4]byte
			copy(b[4-len(exp):], exp)
			return &rsa.PublicKey{N: new(big.Int).SetBytes(n), E: int(binary.BigEndian.Uint32(b[:]))}, nil
		}
		return nil, invalid
	}, jwt.WithValidMethods([]string{"RS256"}), jwt.WithIssuer(chatIssuer), jwt.WithAudience(client), jwt.WithExpirationRequired())
	if err != nil || !parsed.Valid || claims.Subject == "" || !hmac.Equal([]byte(claims.Nonce), []byte(nonce)) {
		return "", invalid
	}
	return claims.Subject, nil
}

// Register before acquiring the token lock, so sign-out can also interrupt
// an in-flight refresh or a request queued behind it.
func (l *chatLogin) planContext(parent context.Context) (context.Context, func()) {
	ctx, cancel := context.WithCancel(parent)
	l.mu.Lock()
	if l.signingOut.Load() {
		cancel()
	} else {
		if l.plans == nil {
			l.plans = make(map[context.Context]context.CancelFunc)
		}
		l.plans[ctx] = cancel
	}
	l.mu.Unlock()
	return ctx, func() {
		cancel()
		l.mu.Lock()
		delete(l.plans, ctx)
		l.mu.Unlock()
	}
}

func (l *chatLogin) stopPlans() {
	l.mu.Lock()
	defer l.mu.Unlock()
	for _, stop := range l.plans {
		stop()
	}
	clear(l.plans)
}

func (o *Office) pauseChat() error {
	o.catalogs.Range(func(key, _ any) bool {
		if name, ok := key.(string); ok && strings.HasPrefix(name, "codex\n") {
			o.catalogs.Delete(key)
		}
		return true
	})
	_ = os.Remove(filepath.Join(o.dir, "chatgpt-models.json"))
	return o.change(func(t *txn) error {
		for i := range t.Profiles {
			p := &t.Profiles[i]
			if p.BrowserLogin {
				p.Ready = false
				if t.DefaultModel == p.ID {
					t.DefaultModel = ""
				}
			}
		}
		usesChat := func(model string) bool {
			p := t.profile(model)
			return p != nil && p.BrowserLogin
		}
		for i := range t.Jobs {
			j := &t.Jobs[i]
			if j.Status != "running" && j.Status != "queued" {
				continue
			}
			if usesChat(j.Model) || slices.ContainsFunc(t.Runs[j.ID].people(), func(a Agent) bool { return usesChat(a.Model) }) {
				t.stop(j, "paused")
				t.emit(Event{Job: j.ID, Kind: "pause", Actor: "system", Text: "ChatGPT disconnected. Review the model connection before resuming."})
			}
		}
		return nil
	})
}

// Called with tokenMu held. Retain the account binding on terminal errors.
// Narrowed scopes keep a validated identity available for reconsent.
func (o *Office) disableChat(p chatSession, reason error) error {
	o.chat.stopPlans()
	saved := o.saveAccount(p)
	if err := o.pauseChat(); err != nil || saved != nil {
		return chatStoreError
	}
	return reason
}

func (o *Office) chatToken(ctx context.Context) (string, error) {
	l := &o.chat
	if err := ctx.Err(); err != nil {
		return "", err
	}
	if l.signingOut.Load() {
		return "", context.Canceled
	}
	l.tokenMu.Lock()
	defer l.tokenMu.Unlock()
	if err := ctx.Err(); err != nil {
		return "", err
	}
	if o.localOnly() || l.signingOut.Load() {
		return "", denied
	}
	p, err := o.readAccount()
	if err != nil {
		return "", err
	}
	// Unlocking a platform keyring can take longer than the request or
	// the owner's hosted-service permission. Recheck before any network I/O.
	if err := ctx.Err(); err != nil {
		return "", err
	}
	if o.localOnly() || l.signingOut.Load() {
		return "", denied
	}
	if p.Access == "" {
		return "", catalogProblem("Continue with ChatGPT and allow plan access to use this account.")
	}
	if !p.direct() {
		return "", chatDisabled
	}
	if !p.ready() {
		return "", o.disableChat(p.registration(), chatExpired)
	}
	if time.Until(p.Expires) > time.Minute || !p.renewable() {
		return p.Access, nil
	}
	renew, finish := l.planContext(ctx)
	defer finish()
	grant, err := l.grant(renew, url.Values{"grant_type": {"refresh_token"}, "refresh_token": {p.Refresh}, "client_id": {p.Client}})
	if errors.Is(err, chatExpired) {
		return "", o.disableChat(p.registration(), chatExpired)
	}
	if err != nil {
		return "", err
	}
	if grant.Refresh != "" {
		p.Refresh = grant.Refresh
		p.RefreshExpires = time.Now().Add(chatRefreshLifetime)
	}
	p.Access = grant.Access
	if grant.Scope != nil {
		p.Scope = *grant.Scope
	}
	p.Expires = time.Now().Add(time.Duration(grant.Seconds) * time.Second)
	if !p.direct() {
		return "", o.disableChat(p, chatDisabled)
	}
	// A completed rotation must be persisted even if cancellation raced
	// the response. The waiting logout will revoke the replacement.
	if err = o.saveAccount(p); err != nil {
		return "", err
	}
	if ctx.Err() != nil || o.localOnly() || l.signingOut.Load() {
		return "", denied
	}
	return p.Access, nil
}

func (o *Office) revokeChat(ctx context.Context, p chatSession) bool {
	if p.Refresh == "" {
		return true
	}
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	form := url.Values{"token": {p.Refresh}, "token_type_hint": {"refresh_token"}, "client_id": {p.Client}}
	for attempt := 0; attempt < 3; attempt++ {
		if ctx.Err() != nil || o.localOnly() {
			return false
		}
		req, _ := http.NewRequestWithContext(ctx, "POST", chatIssuer+"/api/accounts/oauth/revoke", strings.NewReader(form.Encode()))
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		if resp, err := o.chat.client().Do(req); err == nil {
			resp.Body.Close()
			if resp.StatusCode < 500 {
				return resp.StatusCode == http.StatusOK
			}
		}
		if attempt < 2 {
			select {
			case <-ctx.Done():
				return false
			case <-time.After((100 * time.Millisecond) << attempt):
			}
		}
	}
	return false
}

func (o *Office) endChat(ctx context.Context) (bool, error) {
	l := &o.chat
	l.mu.Lock()
	if l.stop != nil || l.signingOut.Swap(true) {
		l.mu.Unlock()
		return false, conflict
	}
	l.mu.Unlock()
	defer l.signingOut.Store(false)
	l.stopPlans()
	// Stop the scheduler before waiting on revocation. Even a locked vault
	// must not leave an active job using previously issued credentials.
	paused := o.pauseChat()
	l.tokenMu.Lock()
	defer l.tokenMu.Unlock()
	p, err := o.readAccount()
	if err != nil {
		return false, err
	}
	remote := o.revokeChat(ctx, p)
	if p.Client == "" {
		return false, chatStoreError
	}
	if err := o.saveAccount(p.registration()); err != nil {
		return false, err
	}
	if saved, err := o.readAccount(); err != nil || saved != p.registration() {
		return false, chatStoreError
	}
	return remote, paused
}

func (l *chatLogin) observe(session string, direct bool) (accountInfo, bool) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.status.State == "" {
		return accountInfo{}, false
	}
	if !direct || l.session != session {
		if l.stop == nil {
			return accountInfo{}, false
		}
		return accountInfo{Available: true, Browser: true, State: "idle", Method: "none", Message: "Finish the pending sign-in on the device that started it."}, true
	}
	return l.status, true
}

func (l *chatLogin) cancel(session string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.stop != nil && session != l.session {
		return false
	}
	if l.stop != nil {
		l.stop()
	}
	l.session = ""
	l.stop = nil
	l.status = accountInfo{}
	return true
}

// Keep only the digest of the initiating credential. A deleted, expired or
// paired-device browser session cannot complete a host-owner grant.
func (o *Office) chatOwner(session string) bool {
	if session != "" && hmac.Equal([]byte(session), []byte(o.owner)) {
		return true
	}
	o.sessionMu.Lock()
	defer o.sessionMu.Unlock()
	s, ok := o.sessions[session]
	return ok && !s.OneUse && s.Device == "owner" && time.Now().Before(s.Until)
}

func (o *Office) startChat(session string) (accountInfo, error) {
	l := &o.chat
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.signingOut.Load() || !o.chatOwner(session) {
		return accountInfo{}, denied
	}
	if l.stop != nil {
		if l.session == session {
			return l.status, nil
		}
		return accountInfo{}, errors.New("Finish the other pending sign-in first.")
	}
	if o.localOnly() {
		return accountInfo{}, errors.New("Allow hosted services before signing in.")
	}
	prior, err := o.readAccount()
	if err != nil {
		return accountInfo{}, err
	}
	if prior.ready() {
		return accountInfo{}, conflict
	}
	reconsent := prior.Access != "" && !prior.direct()
	prior = prior.registration()
	socket, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return accountInfo{}, errors.New("Couldn’t open the local sign-in window.")
	}
	ctx, stop := context.WithTimeout(o.ctx, 8*time.Minute)
	state, nonce, verifier := token(), token(), token()
	challenge := sha256.Sum256([]byte(verifier))
	callback := "http://" + socket.Addr().String() + "/auth/callback"
	cid := first(prior.Client, "dynamic_agent_client")
	o.mu.RLock()
	hostID := "urn:uuid:" + o.d.Node
	o.mu.RUnlock()
	query := url.Values{"client_id": {cid}, "ext_agent_host_id": {hostID}, "response_type": {"code"}, "redirect_uri": {callback}, "scope": {chatScope}, "resource": {chatAPI}, "state": {state}, "nonce": {nonce}, "code_challenge_method": {"S256"}, "code_challenge": {base64.RawURLEncoding.EncodeToString(challenge[:])}}
	if prior.Client == "" {
		query.Set("agent_name_hint", "Agency")
	} else if reconsent {
		query.Set("prompt", "consent")
	}
	authorizeURL := chatIssuer + "/api/accounts/authorize?" + query.Encode()
	l.session = session
	l.stop = stop
	l.status = accountInfo{Available: true, Browser: true, State: "pending", Method: "none", URI: authorizeURL, Message: "Complete sign-in in your browser."}
	done := make(chan struct{}, 1)
	var claim sync.Once
	srv := &http.Server{ReadTimeout: 12 * time.Second, ReadHeaderTimeout: 6 * time.Second, WriteTimeout: 45 * time.Second, MaxHeaderBytes: 16 << 10}
	srv.Handler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
		w.Header().Set("Referrer-Policy", "no-referrer")
		q, err := url.ParseQuery(r.URL.RawQuery)
		if err != nil || r.Method != "GET" || r.Host != socket.Addr().String() || r.URL.EscapedPath() != "/auth/callback" ||
			len(q["state"]) != 1 || !hmac.Equal([]byte(state), []byte(q.Get("state"))) ||
			q.Has("iss") && (len(q["iss"]) != 1 || q.Get("iss") != chatIssuer) {
			http.Error(w, "Invalid sign-in link.", 400)
			return
		}
		firstUse := false
		claim.Do(func() { firstUse = true })
		if !firstUse {
			http.Error(w, "Already used.", 409)
			return
		}
		defer func() { done <- struct{}{} }()
		var account chatSession
		exchange := func() error {
			if ctx.Err() != nil || !o.chatOwner(session) || o.localOnly() {
				return denied
			}
			if q.Has("error") || len(q["code"]) != 1 || q.Get("code") == "" {
				return errors.New("Sign-in was cancelled. Your local office is still available.")
			}
			id := prior.Client
			if q.Has("client_id") {
				id = q.Get("client_id")
			}
			if !chatClientID.MatchString(id) || len(q["client_id"]) > 1 || prior.Client != "" && prior.Client != id {
				return errors.New("OpenAI did not confirm this registration. Start again.")
			}
			grant, e := l.grant(ctx, url.Values{"grant_type": {"authorization_code"}, "client_id": {id}, "code": {q.Get("code")}, "code_verifier": {verifier}, "redirect_uri": {callback}})
			if e != nil {
				return e
			}
			if ctx.Err() != nil || !o.chatOwner(session) || o.localOnly() {
				return denied
			}
			sub, e := l.verify(ctx, id, nonce, grant.Identity)
			if e != nil || prior.Subject != "" && sub != prior.Subject {
				return errors.New("Couldn’t verify this ChatGPT account. Start again.")
			}
			account = chatSession{Client: id, Subject: sub, Access: grant.Access, Refresh: grant.Refresh, IDToken: grant.Identity, Expires: time.Now().Add(time.Duration(grant.Seconds) * time.Second)}
			if grant.Scope != nil {
				account.Scope = *grant.Scope
			}
			if grant.Refresh != "" {
				account.RefreshExpires = time.Now().Add(chatRefreshLifetime)
			}
			return nil
		}()
		// Commit and finish the exact attempt under the same lock as cancel.
		// A delayed callback must not overwrite a later attempt by this owner.
		l.tokenMu.Lock()
		defer l.tokenMu.Unlock()
		l.mu.Lock()
		defer l.mu.Unlock()
		if ctx.Err() != nil || l.session != session || l.status.URI != authorizeURL || l.signingOut.Load() || !o.chatOwner(session) {
			http.Error(w, "This sign-in has expired.", 409)
			return
		}
		if exchange == nil {
			current, err := o.readAccount()
			switch {
			case err != nil:
				exchange = err
			case current.registration() != prior || current.ready() || o.localOnly():
				exchange = denied
			default:
				exchange = o.saveAccount(account)
			}
		}
		l.stop = nil
		l.session = ""
		l.status = accountInfo{}
		if exchange != nil {
			l.session = session
			l.status = accountInfo{Available: true, Browser: true, State: "failed", Method: "none", Message: exchange.Error()}
			http.Error(w, "Return to Agency to review the connection.", 400)
			return
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if !account.direct() {
			io.WriteString(w, "<!doctype html><meta name=viewport content='width=device-width'><title>Agency</title><main><h1>Signed in without plan access.</h1><p>Return to Agency to allow plan access or choose another model.</p></main>")
			return
		}
		io.WriteString(w, "<!doctype html><meta name=viewport content='width=device-width'><title>Agency</title><main><h1>Connected to Agency.</h1><p>Return to the app to choose a model. You can close this tab.</p></main>")
	})
	go func() {
		defer stop()
		select {
		case <-ctx.Done():
		case <-done:
		}
		shutdown, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_ = srv.Shutdown(shutdown)
		l.mu.Lock()
		defer l.mu.Unlock()
		if l.status.URI == authorizeURL {
			l.stop = nil
			l.status = accountInfo{Available: true, Browser: true, State: "failed", Method: "none", Message: "Sign-in expired. Start again."}
		}
	}()
	go func() { _ = srv.Serve(socket) }()
	return l.status, nil
}

// A rejected access token is distinct from a rejected refresh grant. Make
// the next explicit request renew the matching token. Never replay a prompt
// or let an old 401 invalidate a newer rotation.
func (o *Office) chatRequestFailure(ctx context.Context, access string, resp *http.Response) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	switch resp.StatusCode {
	case http.StatusUnauthorized:
		switch chatErrorCode(resp.Body) {
		case "token_expired", "invalid_token":
			o.chat.tokenMu.Lock()
			defer o.chat.tokenMu.Unlock()
			if ctx.Err() != nil || o.chat.signingOut.Load() {
				return context.Canceled
			}
			p, err := o.readAccount()
			if err != nil {
				return err
			}
			if p.Access == access {
				if !p.renewable() {
					return o.disableChat(p.registration(), chatExpired)
				}
				p.Expires = time.Now()
				if err := o.saveAccount(p); err != nil {
					return err
				}
			}
			return catalogProblem("ChatGPT access expired. Try again to renew it.")
		}
		return catalogProblem("ChatGPT could not verify this account. Check plan access and the selected account.")
	case http.StatusForbidden:
		return catalogProblem("ChatGPT did not allow this request. Check plan access and workspace restrictions.")
	case http.StatusTooManyRequests:
		return catalogProblem("ChatGPT usage is limited. Review your app limits at https://chatgpt.com/settings/usage before trying again.")
	}
	if resp.StatusCode >= 500 {
		return catalogProblem("ChatGPT is temporarily unavailable. Please try again later.")
	}
	return catalogProblem("ChatGPT did not accept the request. Check plan access and model availability.")
}

func (o *Office) chatCatalog(ctx context.Context, selected string) ([]modelChoice, error) {
	ctx, done := o.chat.planContext(ctx)
	defer done()
	key, err := o.chatToken(ctx)
	if err != nil {
		return nil, err
	}
	r, err := http.NewRequestWithContext(ctx, "GET", chatAPI+"/models", nil)
	if err != nil {
		return nil, err
	}
	r.Header.Set("Authorization", "Bearer "+key)
	if ctx.Err() != nil || o.localOnly() {
		return nil, context.Canceled
	}
	response, err := o.chat.client().Do(r)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, catalogProblem("Couldn’t reach the ChatGPT model list.")
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, o.chatRequestFailure(ctx, key, response)
	}
	var data struct{ Models []codexModel }
	if json.NewDecoder(io.LimitReader(response.Body, 8<<20)).Decode(&data) != nil {
		return nil, catalogProblem("Couldn’t read the ChatGPT model list. Please try again.")
	}
	items := []modelChoice{}
	for _, m := range data.Models {
		if m.Visibility != "list" || m.Slug == "" || len(m.Slug) > 256 || strings.ContainsAny(m.Slug, "\r\n\x00") || selected != "" && m.Slug != selected {
			continue
		}
		var levels []any
		for _, v := range m.Levels {
			levels = append(levels, v.Effort)
		}
		items = append(items, cleanChoice(modelChoice{ID: m.Slug, Name: m.Display, Efforts: supportedLevels(levels), Default: m.Default, Context: m.Context, Source: "provider"}))
	}
	if ctx.Err() != nil || o.localOnly() {
		return nil, context.Canceled
	}
	return items, nil
}

func (o *Office) chatReply(ctx context.Context, s *streamAdapter, system, user string) error {
	ctx, done := o.chat.planContext(ctx)
	defer done()
	access, err := o.chatToken(ctx)
	if err != nil {
		return err
	}
	// Public plan inference accepts array input, mandatory streaming and
	// store:false. Do not send API-only fields such as max_output_tokens.
	body := payload{"model": s.p.Model, "instructions": system, "input": []payload{{"role": "user", "content": user}}, "store": false, "stream": true}
	if slices.Contains(scale, s.p.EffectiveEffort) {
		body["reasoning"] = payload{"effort": s.p.EffectiveEffort}
	}
	data, err := json.Marshal(body)
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, "POST", chatAPI+"/responses", strings.NewReader(string(data)))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+access)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "text/event-stream")
	client := *o.chat.client()
	client.Timeout = 4 * time.Minute
	if ctx.Err() != nil || o.localOnly() {
		return context.Canceled
	}
	rep, err := client.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return errors.New("ChatGPT is unreachable. Check the connection.")
	}
	defer rep.Body.Close()
	if rep.StatusCode != http.StatusOK {
		return o.chatRequestFailure(ctx, access, rep)
	}
	s.p.Provider = "responses"
	emit := s.emit
	s.emit = func(delta string) error {
		if ctx.Err() != nil || o.localOnly() {
			return context.Canceled
		}
		if emit != nil {
			return emit(delta)
		}
		return nil
	}
	defer func() { s.emit = emit }()
	err = s.parse(rep.Body)
	if ctx.Err() != nil || o.localOnly() {
		s.stats = completion{}
		return context.Canceled
	}
	return err
}
