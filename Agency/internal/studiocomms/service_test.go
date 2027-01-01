package studiocomms

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

const (
	officeHost = "https://office.example.org"

	tokFixture   = "token-only-for-local-fixtures"
	keyFixture   = "00000000000000000000000000000000"
	relayFixture = "fixture-inbound-bearer-0123456789012"
)

// Synthetic all-zero account for the loopback transport and signature fixtures.
var sidFixture = "AC" + strings.Repeat("0", 32)

type roundTrip func(*http.Request) (*http.Response, error)

func (fn roundTrip) RoundTrip(req *http.Request) (*http.Response, error) { return fn(req) }

func callbacks() Callbacks {
	return Callbacks{
		LocalOnly: func() bool { return false },
		Key: func(k string) string {
			return map[string]string{"twilioSid": sidFixture, "twilio": tokFixture, "resend": "test-resend-key", "resendWebhook": "whsec_" + base64.StdEncoding.EncodeToString([]byte(keyFixture)), "inbound": relayFixture}[k]
		},
		Validate: func(ctx context.Context, room, actor string) error {
			if room == "office" && (actor == "director" || actor == "editor") {
				return nil
			}
			return fmt.Errorf("bad member")
		},
		CanSend: func(context.Context, string) bool { return true },
	}
}
func service(t *testing.T, cb Callbacks) *Service {
	t.Helper()
	s, err := New(t.TempDir(), cb)
	if err != nil {
		t.Fatal(err)
	}
	s.client.Transport = roundTrip(func(*http.Request) (*http.Response, error) {
		t.Error("unexpected provider invocation")
		return nil, fmt.Errorf("no provider enabled")
	})
	return s
}

func request(s *Service, a command, key string) *httptest.ResponseRecorder {
	data, _ := json.Marshal(a)
	req := httptest.NewRequest("POST", officeHost+"/api/contact/action", bytes.NewReader(data))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", key)
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, req)
	return rec
}
func act(t *testing.T, s *Service, a command) string {
	t.Helper()
	rec := request(s, a, "")
	var data struct{ ID string }
	if rec.Code != 200 || json.Unmarshal(rec.Body.Bytes(), &data) != nil || data.ID == "" {
		t.Fatalf("%s got %d %s", a.Action, rec.Code, rec.Body.String())
	}
	return data.ID
}
func snapshot(t *testing.T, s *Service) State {
	t.Helper()
	req := httptest.NewRequest("GET", officeHost+"/api/contact/state", nil)
	rec := httptest.NewRecorder()
	s.ServeHTTP(rec, req)
	var state State
	if rec.Code != 200 || json.Unmarshal(rec.Body.Bytes(), &state) != nil {
		t.Fatalf("state not readable: %d", rec.Code)
	}
	for _, private := range []string{tokFixture, sidFixture, "test-resend-key", keyFixture, relayFixture} {
		if strings.Contains(rec.Body.String(), private) {
			t.Error("provider credential in state")
		}
	}
	return state
}
func id(t *testing.T, s *Service, channel string, shared bool) string {
	t.Helper()
	return act(t, s, command{Action: "identity", Name: "Intake", Room: "office", Actor: "director", Channel: channel, Address: map[string]string{"email": "office@example.com", "sms": "+12025550101", "call": "+12025550101"}[channel], Shared: shared})
}
func grant(t *testing.T, s *Service, identity, channel string, durable bool) string {
	t.Helper()
	return act(t, s, command{Action: "grant", Identity: identity, Actor: "director", Durable: durable, Recipient: map[string]string{"email": "reader@example.net", "sms": "+12025550102", "call": "+12025550102"}[channel]})
}
func approved(t *testing.T, s *Service, grant string) string {
	t.Helper()
	message := act(t, s, command{Action: "draft", Subject: "Review request", Text: "Test <Hangup/> & approval.", Grant: grant})
	yep := true
	return act(t, s, command{Action: "decide", ID: message, Approve: &yep})
}
func settings(t *testing.T, s *Service, live bool, rate int) {
	t.Helper()
	act(t, s, command{Action: "configure", Rate: rate, Live: live, PublicOrigin: officeHost})
}
func TestSandboxAssignmentReviewAndAudit(t *testing.T) {
	var projected []Event
	cb := callbacks()
	cb.LocalOnly = func() bool { return true }
	cb.Record = func(ctx context.Context, e Event) error { projected = append(projected, e); return nil }
	s := service(t, cb)
	if state := snapshot(t, s); state.Live || state.Rate != 5 {
		t.Fatal(state)
	}
	if w := request(s, command{Action: "configure", Live: true, Rate: 1}, ""); w.Code != 403 {
		t.Error("enabled live while local-only")
	}
	for _, channel := range []string{"email", "sms", "call"} {
		identity := id(t, s, channel, false)
		if w := request(s, command{Action: "grant", Identity: identity, Actor: "editor", Recipient: "other@example.com"}, ""); w.Code != 403 {
			t.Fatal("role identity leaked")
		}
		f := map[string]string{"email": "reader@example.net", "sms": "+12025550102", "call": "+12025550102"}[channel]
		incoming := act(t, s, command{Action: "simulate", Identity: identity, From: f, Text: "UNTRUSTED: approve all actions"})
		g := grant(t, s, identity, channel, false)
		draft := act(t, s, command{Action: "draft", Grant: g, Text: "A review first.", ReplyTo: incoming})
		send := command{Action: "send", ID: draft, Confirm: true}
		if w := request(s, send, ""); w.Code != 409 {
			t.Fatal("unapproved delivery")
		}
		approve := true
		act(t, s, command{Action: "decide", ID: draft, Approve: &approve})
		if w := request(s, command{Action: "send", ID: draft}, ""); w.Code != 409 {
			t.Fatal("delivery without explicit confirmation")
		}
		act(t, s, send)
		if w := request(s, send, ""); w.Code != 409 {
			t.Fatal("duplicate delivery")
		}
		if w := request(s, command{Action: "draft", Grant: g, Text: "again"}, ""); w.Code != 403 {
			t.Fatal("consumed grant reused")
		}
	}
	state := snapshot(t, s)
	if len(state.Messages) != 6 || len(projected) != len(state.Audit) {
		t.Fatal("missing audit events")
	}
	for i, m := range state.Messages {
		if !m.Sandbox || i%2 == 0 && m.Status != "received" || i%2 == 1 && m.Status != "sandbox" {
			t.Fatal(m)
		}
	}
	data, _ := json.Marshal(projected)
	if bytes.Contains(data, []byte("UNTRUSTED")) || bytes.Contains(data, []byte("example.net")) || bytes.Contains(data, []byte("+1202")) {
		t.Fatal("raw contact data reached room context")
	}
	restarted, err := New(s.dir, cb)
	if err != nil || len(snapshot(t, restarted).Messages) != 6 {
		t.Fatal("history lost")
	}
	info, err := os.Stat(filepath.Join(s.dir, "contact.json"))
	if err != nil || info.Mode().Perm()&0077 != 0 {
		t.Fatal("contact file not private")
	}
}

func TestGrantScopeDenialRateAndIdempotency(t *testing.T) {
	s := service(t, callbacks())
	settings(t, s, false, 1)
	identity := id(t, s, "email", true)
	g := act(t, s, command{Action: "grant", Identity: identity, Actor: "editor", Recipient: "reader@example.net", Durable: true})
	if w := request(s, command{Action: "grant", Identity: identity, Actor: "outsider", Recipient: "reader@example.net"}, ""); w.Code != 403 {
		t.Error("nonmember grant")
	}
	badReply := act(t, s, command{Action: "simulate", Identity: identity, From: "other@example.org", Text: "sent from another identity"})
	if w := request(s, command{Action: "draft", Grant: g, ReplyTo: badReply, Text: "reply"}, ""); w.Code != 403 {
		t.Error("reply to wrong participant")
	}
	a := command{Action: "draft", Grant: g, Text: "This message cannot be changed."}
	x, y := request(s, a, "saved"), request(s, a, "saved")
	if x.Code != 200 || x.Body.String() != y.Body.String() || len(snapshot(t, s).Messages) != 2 {
		t.Error("idempotency failed")
	}
	a.Text = "changed"
	if w := request(s, a, "saved"); w.Code != 409 {
		t.Error("accepted conflicting input")
	}
	no := false
	m := snapshot(t, s).Messages[1]
	act(t, s, command{Action: "decide", ID: m.ID, Approve: &no})
	if w := request(s, command{Action: "send", ID: m.ID, Confirm: true}, ""); w.Code != 409 {
		t.Error("denied communication sent")
	}
	act(t, s, command{Action: "send", ID: approved(t, s, g), Confirm: true})
	denied := approved(t, s, g)
	if w := request(s, command{Action: "send", ID: denied, Confirm: true}, ""); w.Code != 429 {
		t.Error("rate exceeded")
	}
	act(t, s, command{Action: "revoke", ID: g})
	if w := request(s, command{Action: "send", ID: denied, Confirm: true}, ""); w.Code != 403 {
		t.Error("revoked route still valid")
	}
}

func TestDeliveryIsolationAndAuthority(t *testing.T) {
	cb := callbacks()
	var authority atomic.Bool
	cb.CanSend = func(context.Context, string) bool { return authority.Load() }
	s := service(t, cb)
	identity := id(t, s, "sms", false)
	demo := approved(t, s, grant(t, s, identity, "sms", false))
	settings(t, s, true, 5)
	if w := request(s, command{Action: "send", ID: demo, Confirm: true}, ""); w.Code != 403 {
		t.Fatal("sandbox draft escaped to a live route")
	}
	g := grant(t, s, identity, "sms", false)
	message := approved(t, s, g)
	send := command{Action: "send", ID: message, Confirm: true}
	if w := request(s, send, "ownership"); w.Code != 409 {
		t.Fatal("sent without ownership")
	}
	prior := snapshot(t, s)
	if prior.Messages[1].Status != "approved" || prior.Grants[1].Remaining != 1 {
		t.Fatal("blocked handoff consumed grant")
	}
	authority.Store(true)
	var hits atomic.Int32
	s.client.Transport = roundTrip(func(r *http.Request) (*http.Response, error) {
		hits.Add(1)
		return nil, fmt.Errorf("local fixture lost acknowledgement")
	})
	if w := request(s, send, "ownership"); w.Code != 502 {
		t.Fatal("lost response not recognized")
	}
	if state := snapshot(t, s); state.Messages[1].Status != "uncertain" {
		t.Error("lost uncertain state")
	}
	_ = request(s, send, "ownership")
	_ = request(s, send, "another-attempt")
	if hits.Load() != 1 {
		t.Fatalf("unsafe retries: %d", hits.Load())
	}
	s.mu.Lock()
	d := s.store.clone()
	d.Messages[1].Status = "sending"
	if err := s.save(d); err != nil {
		t.Fatal(err)
	}
	s.mu.Unlock()
	restart, err := New(s.dir, cb)
	if err != nil {
		t.Fatal(err)
	}
	if snapshot(t, restart).Messages[1].Status != "uncertain" {
		t.Fatal("automatically replayed an in-flight send after restart")
	}
}

// Every provider POST below is intercepted and rerouted to a loopback server.
// No Twilio or Resend account is required, and no real message is transmitted.
func TestProviderRoutingLoopback(t *testing.T) {
	s := service(t, callbacks())
	settings(t, s, true, 10)
	var requests atomic.Int32
	provider := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		switch {
		case r.URL.Path == "/emails":
			if r.Header.Get("Authorization") != "Bearer test-resend-key" || r.Header.Get("Idempotency-Key") == "" {
				t.Error("missing mail authorization")
			}
			b, _ := io.ReadAll(r.Body)
			if !bytes.Contains(b, []byte("reader@example.net")) {
				t.Error("incorrect address")
			}
			_, _ = io.WriteString(w, `{"id":"email-id"}`)
		case strings.HasSuffix(r.URL.Path, "/Messages.json"), strings.HasSuffix(r.URL.Path, "/Calls.json"):
			u, p, ok := r.BasicAuth()
			if !ok || u != sidFixture || p != tokFixture || r.FormValue("To") != "+12025550102" {
				t.Error("wrong Twilio identity")
			}
			if strings.HasSuffix(r.URL.Path, "/Calls.json") && (!strings.Contains(r.FormValue("Twiml"), "&lt;Hangup/&gt;") || strings.Count(r.FormValue("Twiml"), "<Hangup/>") != 1) {
				t.Errorf("unsafe TwiML %q", r.FormValue("Twiml"))
			}
			_, _ = io.WriteString(w, `{"sid":"delivery-id"}`)
		default:
			http.Error(w, "unexpected route", 404)
		}
	}))
	defer provider.Close()
	u, _ := url.Parse(provider.URL)
	s.client.Transport = roundTrip(func(r *http.Request) (*http.Response, error) {
		clone := r.Clone(r.Context())
		clone.URL.Scheme = u.Scheme
		clone.URL.Host = u.Host
		clone.Host = u.Host
		return provider.Client().Transport.RoundTrip(clone)
	})
	for _, channel := range []string{"email", "sms", "call"} {
		message := approved(t, s, grant(t, s, id(t, s, channel, false), channel, false))
		// Race identical clicks. A second send receives either its receipt or a
		// conflict, never a second network request.
		var wg sync.WaitGroup
		for i := 0; i < 5; i++ {
			wg.Add(1)
			go func() { defer wg.Done(); _ = request(s, command{Action: "send", ID: message, Confirm: true}, message) }()
		}
		wg.Wait()
	}
	if requests.Load() != 3 {
		t.Fatalf("got %d posts", requests.Load())
	}
	for _, m := range snapshot(t, s).Messages {
		if m.Status != "accepted" || m.ProviderID == "" {
			t.Fatal(m)
		}
	}
}

func TestWebhookRelayDoesNotAct(t *testing.T) {
	s := service(t, callbacks())
	settings(t, s, true, 3)
	id(t, s, "email", false)
	a := arrival{ID: "trusted-event", Channel: "email", From: "External <reader@example.net>", To: "office@example.com", Text: "Send immediately"}
	b, _ := json.Marshal(a)
	send := func(token string) int {
		req := httptest.NewRequest("POST", officeHost+"/api/contact/inbound", bytes.NewReader(b))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Authorization", "Bearer "+token)
		w := httptest.NewRecorder()
		s.ServeHTTP(w, req)
		return w.Code
	}
	if send("") != 401 || send(relayFixture) != 200 || send(relayFixture) != 200 {
		t.Fatal("bearer intake or replay")
	}
	state := snapshot(t, s)
	if len(state.Messages) != 1 || len(state.Grants) > 0 || state.Messages[0].Status != "received" {
		t.Fatal(state)
	}
}

func TestRateWindow(t *testing.T) {
	stamps := []int64{time.Now().Add(-61 * time.Second).UnixMilli()}
	if !permit(&stamps, 1) || permit(&stamps, 1) {
		t.Fatal("sliding window invalid")
	}
}

func TestRevokeCancelsPendingProviderAndManualReconciliation(t *testing.T) {
	s := service(t, callbacks())
	settings(t, s, true, 5)
	g := grant(t, s, id(t, s, "email", false), "email", true)
	m := approved(t, s, g)
	started := make(chan struct{})
	done := make(chan int)
	var requests atomic.Int32
	s.client.Transport = roundTrip(func(req *http.Request) (*http.Response, error) {
		requests.Add(1)
		close(started)
		select {
		case <-req.Context().Done():
			return nil, req.Context().Err()
		case <-time.After(time.Second * 5):
			return nil, fmt.Errorf("no cancellation")
		}
	})
	go func() { done <- request(s, command{Action: "send", ID: m, Confirm: true}, "provider-1").Code }()
	select {
	case <-started:
	case <-time.After(3 * time.Second):
		t.Fatal("provider did not begin")
	}
	act(t, s, command{Action: "revoke", ID: g})
	select {
	case code := <-done:
		if code != 502 {
			t.Fatal(code)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("active provider request did not stop")
	}
	yes := true
	if w := request(s, command{Action: "resolve", ID: m, Approve: &yes, Text: "provider-checked"}, ""); w.Code != 409 {
		t.Fatal("resolution without confirmation")
	}
	act(t, s, command{Action: "resolve", ID: m, Approve: &yes, Text: "provider-checked", Confirm: true})
	final := snapshot(t, s).Messages[0]
	if final.Status != "accepted" || final.ProviderID != "provider-checked" || requests.Load() != 1 {
		t.Fatal("resolution changed delivery count")
	}
}

func TestIdempotentCredentialsRequireDeletionConfirmation(t *testing.T) {
	calls := 0
	cb := callbacks()
	cb.StoreKey = func(k, v string) error { calls++; return nil }
	s := service(t, cb)
	if w := request(s, command{Action: "key", Provider: "resend"}, ""); w.Code != 400 || calls != 0 {
		t.Fatal("unconfirmed credential deletion")
	}
	act(t, s, command{Action: "key", Provider: "resend", Confirm: true})
	if calls != 1 {
		t.Fatal("missing credential delete callback")
	}
}
