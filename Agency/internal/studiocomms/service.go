// Package studiocomms handles Agency's optional email, SMS and call adapters.
// A draft is an inert, private record. Only an explicit, locally approved
// delivery with authority for this host can invoke a provider.
package studiocomms

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/google/uuid"
)

type Callbacks struct {
	LocalOnly func() bool
	Key       func(provider string) string
	StoreKey  func(provider, key string) error
	Record    func(ctx context.Context, e Event) error
	Validate  func(ctx context.Context, room, actor string) error
	CanSend   func(ctx context.Context, room string) bool
}

type Event struct {
	MessageID string `json:"messageID,omitempty"`
	Sandbox   bool   `json:"sandbox,omitempty"`
	Verified  bool   `json:"verified,omitempty"`
	ID        string `json:"id"`
	Room      string `json:"room"`
	Actor     string `json:"actor"`
	Kind      string `json:"kind"`
	Text      string `json:"text"`
	Channel   string `json:"channel"`
	At        string `json:"at"`
}

type Identity struct {
	ID      string `json:"id"`
	Name    string `json:"name"`
	Room    string `json:"room"`
	Actor   string `json:"actor"`
	Channel string `json:"channel"`
	Address string `json:"address"`
	Shared  bool   `json:"shared"`
}

type Grant struct {
	ID        string `json:"id"`
	Identity  string `json:"identity"`
	Actor     string `json:"actor"`
	Recipient string `json:"recipient"`
	Remaining int    `json:"remaining"`
	Revoked   bool   `json:"revoked"`
	Sandbox   bool   `json:"sandbox"`
}

type Message struct {
	ID         string `json:"id"`
	Identity   string `json:"identity"`
	Room       string `json:"room"`
	Actor      string `json:"actor"`
	Channel    string `json:"channel"`
	Direction  string `json:"direction"`
	From       string `json:"from"`
	To         string `json:"to"`
	Subject    string `json:"subject"`
	Text       string `json:"text"`
	Status     string `json:"status"`
	Created    string `json:"created"`
	Grant      string `json:"grant"`
	Sandbox    bool   `json:"sandbox"`
	ProviderID string `json:"providerId"`
	ReplyTo    string `json:"replyTo"`
}

type State struct {
	Live         bool       `json:"live"`
	PublicOrigin string     `json:"publicOrigin"`
	VoiceCapture bool       `json:"voiceCapture"`
	Rate         int        `json:"rate"`
	Identities   []Identity `json:"identities"`
	Grants       []Grant    `json:"grants"`
	Messages     []Message  `json:"messages"`
	Audit        []Event    `json:"audit"`
}
type provider struct {
	ID         string `json:"id"`
	Configured bool   `json:"configured"`
}
type receipt struct {
	Digest string `json:"digest"`
	ID     string `json:"id"`
}
type disk struct {
	State
	Receipts    map[string]receipt `json:"receipts"`
	Blocked     map[string]bool    `json:"blocked"`
	Inbound     map[string]string  `json:"inbound"`
	Attempts    []int64            `json:"attempts"`
	Arrivals    []int64            `json:"arrivals"`
	Suggestions []int64            `json:"suggestions,omitempty"`
}

func (d disk) clone() disk {
	d.Identities = slices.Clone(d.Identities)
	d.Grants = slices.Clone(d.Grants)
	d.Messages = slices.Clone(d.Messages)
	d.Audit = slices.Clone(d.Audit)
	d.Attempts = slices.Clone(d.Attempts)
	d.Arrivals = slices.Clone(d.Arrivals)
	d.Suggestions = slices.Clone(d.Suggestions)
	d.Receipts = maps.Clone(d.Receipts)
	d.Blocked = maps.Clone(d.Blocked)
	d.Inbound = maps.Clone(d.Inbound)
	return d
}

type Service struct {
	cb     Callbacks
	client *http.Client
	mux    *http.ServeMux
	dir    string
	mu     sync.Mutex
	store  disk
}

var providers = []string{"resend", "resendWebhook", "twilioSid", "twilio", "inbound"}
var envNames = map[string]string{"resend": "RESEND_API_KEY", "resendWebhook": "RESEND_WEBHOOK_SECRET", "twilioSid": "TWILIO_ACCOUNT_SID", "twilio": "TWILIO_AUTH_TOKEN", "inbound": "AGENCY_CONTACT_INBOUND_TOKEN"}

// New requires a host-private directory with a single writer. The enclosing
// office must allow /state and /action only for fully authenticated owners.
func New(dir string, cb Callbacks) (*Service, error) {
	if strings.TrimSpace(dir) == "" {
		return nil, errors.New("private contact directory required")
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	s := &Service{cb: cb, dir: dir, mux: http.NewServeMux(), client: &http.Client{Timeout: 15 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
	d := disk{State: State{Rate: 5, Identities: []Identity{}, Grants: []Grant{}, Messages: []Message{}, Audit: []Event{}},
		Receipts: map[string]receipt{}, Blocked: map[string]bool{}, Inbound: map[string]string{}}
	raw, err := os.ReadFile(filepath.Join(dir, "contact.json"))
	if err == nil {
		if err = json.Unmarshal(raw, &d); err != nil {
			return nil, fmt.Errorf("contact store: %w", err)
		}
		if d.Receipts == nil || d.Blocked == nil || d.Inbound == nil || d.Rate < 1 || d.Rate > 60 {
			return nil, errors.New("invalid contact store")
		}
	} else if !os.IsNotExist(err) {
		return nil, err
	}
	// The durable reservation preceded the provider write. A lost receipt must
	// stay unresolved. It is never permission to deliver twice.
	recovered := false
	for i := range d.Messages {
		m := &d.Messages[i]
		if m.Status == "sending" {
			m.Status = "uncertain"
			d.note(*m, "uncertain", "No provider receipt after restart. Verify externally before creating any replacement.")
			recovered = true
		}
	}
	s.store = d
	if recovered {
		if err = s.save(d); err != nil {
			return nil, err
		}
	}
	s.mux.HandleFunc("GET /api/contact/state", s.state)
	s.mux.HandleFunc("POST /api/contact/action", s.action)
	s.mux.HandleFunc("POST /api/contact/inbound", s.relay)
	s.mux.HandleFunc("POST /api/contact/twilio", s.twilio)
	s.mux.HandleFunc("POST /api/contact/resend", s.resend)
	return s, nil
}

func (s *Service) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	s.mux.ServeHTTP(w, r)
}

func (s *Service) local() bool { return s.cb.LocalOnly == nil || s.cb.LocalOnly() }
func (s *Service) key(name string) string {
	if s.cb.Key != nil {
		if value := strings.TrimSpace(s.cb.Key(name)); value != "" {
			return value
		}
	}
	return strings.TrimSpace(os.Getenv(envNames[name]))
}
func (s *Service) allowed(ctx context.Context, room, actor string) bool {
	return room != "" && actor != "" && s.cb.Validate != nil && s.cb.Validate(ctx, room, actor) == nil
}
func (s *Service) state(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	value := s.store.State
	s.mu.Unlock()
	configured := []provider{}
	for _, p := range providers {
		configured = append(configured, provider{p, s.key(p) != ""})
	}
	write(w, 200, struct {
		State
		LocalOnly bool       `json:"localOnly"`
		Providers []provider `json:"providers"`
	}{value, s.local(), configured})
}
func write(w http.ResponseWriter, code int, data any) {
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(data)
}
func fail(w http.ResponseWriter, code int, text string) {
	write(w, code, map[string]string{"error": text})
}
func success(w http.ResponseWriter, id string) { write(w, 200, map[string]string{"id": id}) }

func jsonIn(w http.ResponseWriter, r *http.Request, v any) bool {
	typ, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if typ != "application/json" {
		fail(w, 415, "send application/json")
		return false
	}
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 128<<10))
	d.DisallowUnknownFields()
	if d.Decode(v) != nil || d.Decode(new(any)) != io.EOF {
		fail(w, 400, "invalid contact request")
		return false
	}
	return true
}

func digest(msg string) string {
	sum := sha256.Sum256([]byte(msg))
	return hex.EncodeToString(sum[:])
}
func now() string { return time.Now().UTC().Format(time.RFC3339Nano) }

func (s *Service) save(next disk) error {
	file, err := os.CreateTemp(s.dir, ".contact-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	err = json.NewEncoder(file).Encode(next)
	if err == nil {
		err = file.Sync()
	}
	closeErr := file.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	if err = os.Rename(file.Name(), filepath.Join(s.dir, "contact.json")); err != nil {
		return err
	}
	s.store = next
	// Sync the rename before executing a non-idempotent provider operation.
	f, err := os.Open(s.dir)
	if err != nil {
		return err
	}
	defer f.Close()
	return f.Sync()
}
func (d *disk) note(m Message, kind, text string) Event {
	event := Event{ID: uuid.NewString(), Room: m.Room, Actor: m.Actor, Kind: kind, Text: text, Channel: m.Channel, At: now(), MessageID: m.ID, Sandbox: m.Sandbox}
	// Only receive(), following an authenticated provider/relay request, can
	// record a nonsandbox arrival. Verification never authenticates the sender.
	event.Verified = kind == "received" && m.Direction == "inbound" && !m.Sandbox && m.Status == "received" && m.ProviderID != ""
	d.Audit = append(d.Audit, event)
	return event
}
func (s *Service) record(ctx context.Context, e Event) error {
	if e.Room == "" || s.cb.Record == nil {
		return nil
	}
	// Never project a subject, destination, raw body or caller ID into the
	// model-facing room timeline. Store the full record only on this owner host.
	task, cancel := context.WithTimeout(context.WithoutCancel(ctx), 3*time.Second)
	defer cancel()
	return s.cb.Record(task, e)
}
func (d *disk) identity(id string) *Identity {
	for i := range d.Identities {
		if d.Identities[i].ID == id {
			return &d.Identities[i]
		}
	}
	return nil
}
func (d *disk) grant(id string) *Grant {
	for i := range d.Grants {
		if d.Grants[i].ID == id {
			return &d.Grants[i]
		}
	}
	return nil
}
func (d *disk) message(id string) *Message {
	for i := range d.Messages {
		if d.Messages[i].ID == id {
			return &d.Messages[i]
		}
	}
	return nil
}
func (d *disk) address(channel, to string) *Identity {
	for i := range d.Identities {
		identity := &d.Identities[i]
		if identity.Channel == channel && identity.Address == to {
			return identity
		}
	}
	return nil
}

// Independent sliding windows prevent inbound traffic from consuming an
// outbound approval. Provider retries already present in the store are free.
func permit(times *[]int64, limit int) bool {
	stamp := time.Now().UnixMilli()
	recent := slices.DeleteFunc(*times, func(n int64) bool { return n <= stamp-60000 })
	*times = recent
	if len(recent) >= limit {
		return false
	}
	*times = append(recent, stamp)
	return true
}

// DraftScope authorizes one exact excerpt, never the entire inbox. It returns
// only the audit reference so the office cannot fetch unselected content.
// The caller reserves an attempt before inference, then rechecks access before
// releasing the result. Neither step consumes or creates a delivery grant.
func (s *Service) DraftScope(ctx context.Context, message, grant, excerpt string, reserve bool) (Event, int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	d := &s.store
	m := d.message(message)
	if m == nil || !d.Live || m.Direction != "inbound" || m.Status != "received" || m.Sandbox ||
		m.ProviderID == "" || len(excerpt) > 4096 || strings.TrimSpace(excerpt) == "" ||
		!strings.Contains(strings.ReplaceAll(m.Text, "\r\n", "\n"), excerpt) {
		return Event{}, http.StatusForbidden
	}
	identity, g, err := s.route(ctx, d, grant)
	if err != nil || g.Sandbox || g.Recipient != m.From || g.Actor != m.Actor || identity.ID != m.Identity ||
		identity.Actor != m.Actor || identity.Room != m.Room || identity.Channel != m.Channel ||
		s.cb.CanSend == nil || !s.cb.CanSend(ctx, m.Room) {
		return Event{}, http.StatusForbidden
	}
	for _, e := range d.Audit {
		if e.Kind != "received" || !e.Verified || e.Sandbox || e.MessageID != message ||
			e.Actor != m.Actor || e.Channel != m.Channel || e.Room != m.Room || e.ID == "" {
			continue
		}
		if reserve {
			next := d.clone()
			if !permit(&next.Suggestions, d.Rate) {
				return Event{}, http.StatusTooManyRequests
			}
			next.note(*m, "suggest", "The owner approved a selected excerpt for a private local draft.")
			if err := s.save(next); err != nil {
				return Event{}, http.StatusServiceUnavailable
			}
		}
		return e, http.StatusOK
	}
	return Event{}, http.StatusForbidden
}
