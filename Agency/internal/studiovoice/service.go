// Package studiovoice provides authenticated, interruptible Director conversations.
// The enclosing Studio server owns authentication, release policy and work actions.
package studiovoice

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

// ModelStream receives one already-authorized inference request.
type ModelStream func(ctx context.Context, profileID, system, text string, emit func(string) error) error

// Callbacks link voice to Studio without granting a transcript permission to act.
// Stream must respect cancellation and deliver only user-facing deltas. Context
// and Record must verify the current device's room and job permissions.
type Callbacks struct {
	HasLocalSpeech func() bool
	LocalSpeech    func(context.Context, string, string) ([]byte, error)
	LocalListen    func(context.Context, []byte) (string, error)
	Authorized     func(context.Context) bool
	// DeviceLocalOnly limits paired clients even while hosted routes are enabled for the owner. Stream must apply the same restriction to model profiles.
	DeviceLocalOnly func(context.Context) bool
	LocalOnly       func() bool
	Stream          ModelStream
	// LocalStream must check the exact profile it passes to the model router.
	// Automatic local speech is never retried through the ordinary stream.
	LocalStream ModelStream
	Context     func(ctx context.Context, room, job string) (string, error)
	Record      func(ctx context.Context, e Event) error
	Key         func(provider string) string
	StoreKey    func(provider, key string) error
}

type Service struct {
	catalogMu sync.Mutex
	catalogs  []modelCatalog
	dir       string
	cb        Callbacks
	mux       *http.ServeMux
	client    *http.Client
	dial      wireDial

	mu       sync.Mutex
	prefs    Preferences
	previews map[string]string
	live     map[conversation]*conversationState
	// Bound expensive operations independently from interrupt and status requests.
	speechSlots chan struct{}
	liveSlots   chan struct{}
	decodeSlots chan struct{}
}

// New stores transcripts and preferences under dir. No microphone files, keys or
// generated audio are retained. A nil LocalOnly callback means local routing only.
func New(dir string, cb Callbacks) (*Service, error) {
	if strings.TrimSpace(dir) == "" {
		return nil, errors.New("voice data directory required")
	}
	if err := os.MkdirAll(filepath.Join(dir, "transcripts"), 0700); err != nil {
		return nil, err
	}
	s := &Service{
		dir: dir, cb: cb, mux: http.NewServeMux(),
		client: &http.Client{Timeout: 100 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }},
		prefs:  defaultPreferences(), previews: map[string]string{}, live: map[conversation]*conversationState{},
		speechSlots: make(chan struct{}, 4), liveSlots: make(chan struct{}, 8), decodeSlots: make(chan struct{}, 2),
	}
	if b, err := os.ReadFile(filepath.Join(dir, "preferences.json")); err == nil {
		if err = json.Unmarshal(b, &s.prefs); err != nil {
			return nil, fmt.Errorf("voice preferences: %w", err)
		}
		if err = s.prefs.validate(); err != nil {
			return nil, fmt.Errorf("voice preferences: %w", err)
		}
	} else if !os.IsNotExist(err) {
		return nil, err
	}

	s.mux.HandleFunc("GET /api/voice/settings", s.getSettings)
	s.mux.HandleFunc("POST /api/voice/settings", s.updateSettings)
	s.mux.HandleFunc("POST /api/voice/catalog", s.previewCatalog)
	s.mux.HandleFunc("POST /api/voice/key", s.putKey)
	s.mux.HandleFunc("GET /api/voice/voices", s.listVoices)
	s.mux.HandleFunc("POST /api/voice/speak", s.speak)
	s.mux.HandleFunc("POST /api/voice/design", s.design)
	s.mux.HandleFunc("POST /api/voice/transcribe", s.transcribe)
	s.mux.HandleFunc("GET /api/voice/listen", s.listen)
	s.mux.HandleFunc("GET /api/voice/live", s.liveSession)
	s.mux.HandleFunc("POST /api/voice/turn", s.turn)
	s.mux.HandleFunc("POST /api/voice/interrupt", s.interrupt)
	s.mux.HandleFunc("GET /api/voice/transcript", s.transcript)
	return s, nil
}

// ServeHTTP must be mounted inside Studio's authenticated router. The enclosing
// router additionally restricts POST settings, key and design to the owner.
func (s *Service) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	if r.Method == http.MethodHead {
		fail(w, 405, "use GET or POST")
		return
	}
	if raw := r.Header.Get("Origin"); raw != "" {
		u, err := url.Parse(raw)
		if err != nil || (u.Scheme != "http" && u.Scheme != "https") || !strings.EqualFold(u.Host, r.Host) || u.User != nil {
			fail(w, 403, "voice requires the Studio origin")
			return
		}
	}
	// A policy switch cancels even a blocked upstream read. Each provider
	// operation also checks at dispatch, so a request born under local-only
	// policy cannot escape to a paid backend.
	if s.cb.Authorized != nil && !s.cb.Authorized(r.Context()) {
		fail(w, 403, "voice device unavailable")
		return
	}
	if s.deviceRestricted(r.Context()) {
		switch r.URL.Path {
		case "/api/voice/catalog", "/api/voice/key", "/api/voice/design", "/api/voice/settings":
			if r.Method != http.MethodGet {
				fail(w, 403, "owner voice settings required")
				return
			}
		}
	}
	localAtOpen := s.localOnly(r.Context())
	if !localAtOpen || s.cb.Authorized != nil {
		ctx, cancel := context.WithCancel(r.Context())
		defer cancel()
		go func() {
			ticker := time.NewTicker(250 * time.Millisecond)
			defer ticker.Stop()
			for {
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
					if localAtOpen != s.localOnly(ctx) || s.cb.Authorized != nil && !s.cb.Authorized(ctx) {
						cancel()
						return
					}
				}
			}
		}()
		r = r.WithContext(ctx)
	}
	s.mux.ServeHTTP(w, r)
}

func write(w http.ResponseWriter, status int, obj any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(obj)
}

func fail(w http.ResponseWriter, status int, msg string) {
	write(w, status, map[string]string{"error": msg})
}

func decode(w http.ResponseWriter, r *http.Request, obj any) bool {
	if !strings.EqualFold(strings.TrimSpace(strings.SplitN(r.Header.Get("Content-Type"), ";", 2)[0]), "application/json") {
		fail(w, 415, "use application/json")
		return false
	}
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10))
	d.DisallowUnknownFields()
	if d.Decode(obj) != nil || d.Decode(&struct{}{}) != io.EOF {
		fail(w, 400, "invalid or oversized voice request")
		return false
	}
	return true
}

func acquire(w http.ResponseWriter, slots chan struct{}) bool {
	select {
	case slots <- struct{}{}:
		return true
	default:
		fail(w, 429, "voice capacity reached")
		return false
	}
}

func (s *Service) deviceRestricted(ctx context.Context) bool {
	return s.cb.DeviceLocalOnly != nil && s.cb.DeviceLocalOnly(ctx)
}
func (s *Service) localOnly(ctx context.Context) bool {
	return s.cb.LocalOnly == nil || s.cb.LocalOnly() || s.deviceRestricted(ctx)
}

func (s *Service) key(provider string) string {
	if s.cb.Key != nil {
		if k := strings.TrimSpace(s.cb.Key(provider)); k != "" {
			return k
		}
	}
	switch provider {
	case "fish":
		if key := strings.TrimSpace(os.Getenv("FISH_API_KEY")); key != "" {
			return key
		}
		return strings.TrimSpace(os.Getenv("FISH_AUDIO_API_KEY"))
	case "elevenlabs":
		return strings.TrimSpace(os.Getenv("ELEVENLABS_API_KEY"))
	case "openai":
		return strings.TrimSpace(os.Getenv("OPENAI_API_KEY"))
	}
	return ""
}

var ident = regexp.MustCompile("^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$")

func saveJSON(dir, name string, v any) error {
	file, err := os.CreateTemp(dir, ".voice-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	err = json.NewEncoder(file).Encode(v)
	if err == nil {
		err = file.Sync()
	}
	cerr := file.Close()
	if err != nil {
		return err
	}
	if cerr != nil {
		return cerr
	}
	return os.Rename(file.Name(), filepath.Join(dir, name))
}
