package studio

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"regexp"
	"strings"
	"sync"
	"time"
)

// A saved Codex sign-in stays with the CLI. Native browser sessions are
// issued directly to Agency and never shared with the calling client.
type accountInfo struct {
	Browser   bool   `json:"browser,omitempty"`
	Available bool   `json:"available"`
	SignedIn  bool   `json:"signedIn"`
	Method    string `json:"method"`
	State     string `json:"state"`
	Message   string `json:"message"`
	URI       string `json:"verificationUri"`
	Code      string `json:"userCode"`
}

type setupLogin struct {
	mu      sync.Mutex
	session string
	runID   string
	current accountInfo
	stop    context.CancelFunc
}

func (s *setupLogin) snapshot(session string) (accountInfo, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stop == nil && s.current.State != "failed" {
		return accountInfo{}, false
	}
	if s.session != session {
		if s.stop == nil {
			return accountInfo{}, false
		}
		return accountInfo{Available: true, State: "idle", Method: "none", Message: "Sign-in is in progress on another device."}, true
	}
	return s.current, true
}

func (s *setupLogin) reset(session string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stop != nil && s.session != session {
		return false
	}
	if s.stop != nil {
		s.stop()
	}
	s.session = ""
	s.runID = ""
	s.current = accountInfo{}
	s.stop = nil
	return true
}

func codexCommand(ctx context.Context, args ...string) *exec.Cmd {
	cmd := exec.CommandContext(ctx, "codex", args...)
	for _, k := range []string{"HOME", "CODEX_HOME", "PATH", "TMPDIR", "USER", "LANG", "SYSTEMROOT", "USERPROFILE", "APPDATA", "LOCALAPPDATA"} {
		if v := os.Getenv(k); v != "" {
			cmd.Env = append(cmd.Env, k+"="+v)
		}
	}
	cmd.WaitDelay = time.Second
	return cmd
}

func loginStatus(ctx context.Context) accountInfo {
	s := accountInfo{State: "idle", Method: "none"}
	if _, err := exec.LookPath("codex"); err != nil {
		s.Message = "Connect to a signed-in office to use ChatGPT, or choose a model API here."
		return s
	}
	s.Available = true
	short, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	out, err := codexCommand(short, "login", "status").CombinedOutput()
	if err == nil {
		status := strings.ToLower(strings.TrimSpace(string(out)))
		switch {
		case strings.Contains(status, "logged in using chatgpt") || strings.HasPrefix(status, "signed in with chatgpt"):
			s.Method = "chatgpt"
			s.SignedIn = true
			s.State = "signedIn"
		case strings.Contains(status, "api key") || strings.Contains(status, "apikey"):
			s.Method = "apikey"
			s.Message = "Codex is using an API key. Use API setup here, or switch to ChatGPT in Codex first."
		default:
			s.Method = "other"
			s.Message = "Codex already has another sign-in method. Switch to ChatGPT in Codex first."
		}
	} else if short.Err() != nil {
		s.State = "failed"
		s.Message = "The sign-in check timed out. Try again."
	}
	return s
}

var deviceCodePattern = regexp.MustCompile(`^[A-Za-z0-9-]{4,32}$`)

func safeLoginURL(text string) bool {
	u, err := url.Parse(text)
	return err == nil && u.Scheme == "https" && u.Host == "auth.openai.com" && u.User == nil && u.Path == "/codex/device" && u.RawPath == "" && u.RawQuery == "" && u.Fragment == "" && !u.ForceQuery
}

type loginMessage struct {
	ID     json.RawMessage `json:"id"`
	Method string          `json:"method"`
	Result struct {
		Type    string `json:"type"`
		LoginID string `json:"loginId"`
		URL     string `json:"verificationUrl"`
		Code    string `json:"userCode"`
	} `json:"result"`
	Params struct {
		LoginID string `json:"loginId"`
		Success bool   `json:"success"`
	} `json:"params"`
	Error json.RawMessage `json:"error"`
}

var loginFailed = errors.New("ChatGPT sign-in didn’t complete. Check device code sign-in in ChatGPT settings or use Codex on this computer.")

// This speaks only the public app-server initialization and device login
// protocol. No tool, thread, execution or key extraction routes are exposed.
func loginProtocol(in io.Writer, out io.Reader, show func(string, string)) error {
	w := json.NewEncoder(in)
	if err := w.Encode(payload{"id": 1, "method": "initialize", "params": payload{"clientInfo": payload{"name": "agency", "title": "Agency", "version": "2.0.0"}}}); err != nil {
		return loginFailed
	}
	sc := bufio.NewScanner(out)
	sc.Buffer(make([]byte, 4096), 1<<20)
	id := ""
	started := false
	for sc.Scan() {
		var msg loginMessage
		if json.Unmarshal(sc.Bytes(), &msg) != nil {
			return loginFailed
		}
		if len(msg.Error) > 0 && string(msg.Error) != "null" {
			return loginFailed
		}
		switch {
		case string(msg.ID) == "1" && !started:
			started = true
			if w.Encode(payload{"method": "initialized", "params": payload{}}) != nil || w.Encode(payload{"method": "account/login/start", "id": 2, "params": payload{"type": "chatgptDeviceCode"}}) != nil {
				return loginFailed
			}
		case string(msg.ID) == "2" && started && id == "":
			info := msg.Result
			if info.Type != "chatgptDeviceCode" || info.LoginID == "" || !safeLoginURL(info.URL) || !deviceCodePattern.MatchString(info.Code) {
				return loginFailed
			}
			id = info.LoginID
			show(info.URL, info.Code)
		case msg.Method == "account/login/completed" && id != "" && msg.Params.LoginID == id:
			if msg.Params.Success {
				return nil
			}
			return loginFailed
		}
	}
	return loginFailed
}

func startDeviceLogin(ctx context.Context, show func(string, string)) error {
	dir, err := os.MkdirTemp("", "agency-signin-")
	if err != nil {
		return loginFailed
	}
	defer os.RemoveAll(dir)
	cmd := codexCommand(ctx, "app-server", "--stdio")
	cmd.Dir = dir
	in, err := cmd.StdinPipe()
	if err != nil {
		return loginFailed
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		return loginFailed
	}
	if err = cmd.Start(); err != nil {
		return loginFailed
	}
	err = loginProtocol(in, out, show)
	_ = in.Close()
	// This server belongs only to this login. Closing it drops pending codes
	// without logging out a pre-existing account or touching other CLI sessions.
	if cmd.Process != nil {
		_ = cmd.Process.Kill()
	}
	_ = cmd.Wait()
	return err
}

func (o *Office) beginLogin(session string, devID string, previous accountInfo) (accountInfo, error) {
	s := &o.login
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stop != nil {
		if session != s.session {
			return accountInfo{}, errors.New("Finish the current sign-in on the other device.")
		}
		return s.current, nil
	}
	if previous.SignedIn || !previous.Available || previous.Method != "none" {
		return previous, nil
	}
	run := newID()
	ctx, cancel := context.WithTimeout(o.ctx, 14*time.Minute)
	s.current = accountInfo{State: "starting", Method: "none", Available: true}
	s.session = session
	s.runID = run
	s.stop = cancel
	go func() {
		defer cancel()
		err := startDeviceLogin(ctx, func(uri, code string) {
			dev, ok := o.access(devID)
			if !ok || !dev.Owner {
				cancel()
				return
			}
			s.mu.Lock()
			defer s.mu.Unlock()
			if s.runID != run {
				return
			}
			s.current.State = "pending"
			s.current.URI = uri
			s.current.Code = code
		})
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.runID != run {
			return
		}
		s.stop = nil
		s.current = accountInfo{}
		if err != nil {
			s.current = accountInfo{State: "failed", Method: "none", Available: true, Message: loginFailed.Error()}
		}
	}()
	return s.current, nil
}

func (o *Office) setupState(w http.ResponseWriter, r *http.Request) {
	if r.Context().Err() != nil {
		fail(w, 408, "This request expired. Try again.")
		return
	}
	session := digest([]byte(bearer(r)))
	dev := requestDevice(r.Context())
	sameHost := directClient(r)
	state, live := o.chat.observe(session, sameHost)
	if !live && !o.hasChatRegistration() {
		state, live = o.login.snapshot(session)
	}
	if r.Method == http.MethodPost {
		var body struct {
			Action string `json:"action"`
		}
		if err := decodeBody(w, r, &body); err != nil {
			fail(w, 400, err.Error())
			return
		}
		switch body.Action {
		case "cancel":
			if (!sameHost && state.Browser) || !o.login.reset(session) || (sameHost && !o.chat.cancel(session)) {
				fail(w, 409, "Sign-in belongs to a different device.")
				return
			}
			live = false
		case "logout":
			if !sameHost || !o.chat.cancel(session) {
				fail(w, 403, "Use the device where you signed in.")
				return
			}
			if !o.hasChatRegistration() {
				fail(w, 409, "There is no saved ChatGPT browser session on this device.")
				return
			}
			confirmed, err := o.endChat(r.Context())
			if errors.Is(err, conflict) {
				fail(w, 409, "Finish the current sign-in or sign-out first.")
				return
			}
			if err != nil {
				fail(w, 503, "Unlock the credential store to finish signing out.")
				return
			}
			state = o.chatStatus(r.Context(), sameHost)
			live = true
			if !confirmed {
				state.Message = "Signed out here. Check the connection in ChatGPT Settings to confirm remote revocation."
			}
		case "start":
			if o.localOnly() {
				fail(w, 403, "Allow hosted services to use ChatGPT.")
				return
			}
			if !sameHost && state.Browser {
				fail(w, 403, "Continue on the device where your office is running.")
				return
			}
			previous := o.chatStatus(r.Context(), sameHost)
			if previous.State == "failed" {
				fail(w, 503, previous.Message)
				return
			}
			if previous.Browser {
				if !sameHost {
					fail(w, 403, "Continue on the device where your office is running.")
					return
				}
				if previous.SignedIn {
					state = previous
					live = true
					break
				}
				login, err := o.startChat(session)
				if err != nil {
					fail(w, 409, err.Error())
					return
				}
				state = login
				live = true
				break
			}
			var err error
			state, err = o.beginLogin(session, dev.ID, previous)
			if err != nil {
				fail(w, 409, err.Error())
				return
			}
			live = true
		default:
			fail(w, 400, "Choose start, cancel or logout.")
			return
		}
	}
	if !live {
		state = o.chatStatus(r.Context(), sameHost)
	}
	if _, ok := o.authorize(bearer(r), false); !ok {
		fail(w, 401, denied.Error())
		return
	}
	o.mu.RLock()
	id := o.d.DefaultModel
	local := o.d.LocalOnly
	profile := o.d.profile(id)
	configured := profile != nil && profile.Ready && (!local || profile.Local) && (!profile.BrowserLogin || state.Browser && state.SignedIn)
	o.mu.RUnlock()
	jsonOut(w, 200, payload{"codex": state, "defaultModel": first(id, "local"), "configured": configured, "localOnly": local})
}

func (o *Office) setupRoutes(m *http.ServeMux, voice http.Handler) {
	owner := func(f http.HandlerFunc) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			if !requestDevice(r.Context()).Owner {
				fail(w, 403, denied.Error())
				return
			}
			w.Header().Set("Cache-Control", "no-store, private")
			f(w, r)
		}
	}
	m.HandleFunc("POST /api/setup/browser", owner(func(w http.ResponseWriter, r *http.Request) {
		var body struct{}
		address, _, err := net.SplitHostPort(r.RemoteAddr)
		if err != nil || !localAddr(address) || r.Header.Get("Origin") != "" || r.Header.Get("Authorization") == "" || decodeBody(w, r, &body) != nil {
			fail(w, 403, denied.Error())
			return
		}
		jsonOut(w, 200, payload{"ticket": o.bootstrapFor(requestDevice(r.Context()).ID)})
	}))
	m.HandleFunc("GET /api/setup/network", owner(o.networkStatus))
	m.HandleFunc("POST /api/setup/host", owner(o.hostGuide))
	m.HandleFunc("POST /api/setup/understand", owner(o.understand))
	m.HandleFunc("GET /api/setup/starter", owner(o.starterHandler(voice)))
	m.HandleFunc("POST /api/setup/starter", owner(o.starterHandler(voice)))
	m.HandleFunc("POST /api/setup/device-model", owner(o.registerDeviceModel(voice)))
	m.HandleFunc("GET /api/setup/scan", owner(o.scanHandler(voice)))
	m.HandleFunc("GET /api/setup", owner(o.setupState))
	m.HandleFunc("POST /api/setup/login", owner(o.setupState))
	m.HandleFunc("POST /api/setup/catalog", owner(o.setupCatalog))
	m.HandleFunc("POST /api/setup/invite", owner(o.setupInvite))
	m.HandleFunc("POST /api/setup/claim", o.claimInvite)
}
