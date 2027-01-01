package studio

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func addLoopback(t *testing.T, o *Office, id string, h http.HandlerFunc) {
	t.Helper()
	srv := httptest.NewServer(h)
	t.Cleanup(srv.Close)
	act(t, o, Action{Action: "profile", Profile: &Profile{ID: id, Name: id, Model: id, BaseURL: srv.URL + "/v1", Provider: "compatible"}})
}
func answer(w http.ResponseWriter, text string) {
	b, _ := json.Marshal(payload{"choices": []payload{{"delta": payload{"content": text}, "finish_reason": "stop"}}, "usage": payload{"prompt_tokens": 14, "completion_tokens": 8}})
	fmt.Fprintf(w, "data: %s\n\ndata: [DONE]\n\n", b)
}
func TestInterruptSwitchAndContinue(t *testing.T) {
	o := office(t)
	started := make(chan struct{}, 1)
	resume := make(chan struct{})
	var once sync.Once
	end := func() { once.Do(func() { close(resume) }) }
	defer end()
	addLoopback(t, o, "old", func(w http.ResponseWriter, r *http.Request) {
		started <- struct{}{}
		<-resume
		answer(w, "STALE")
	})
	addLoopback(t, o, "new", func(w http.ResponseWriter, r *http.Request) { answer(w, "Current work") })
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Preset: "director", Brief: "Test interruption", Model: "old"}).ID
	select {
	case <-started:
	case <-time.After(10 * time.Second):
		t.Fatal("model did not start")
	}
	act(t, o, Action{Action: "pause", Job: id})
	act(t, o, Action{Action: "reassign", Job: id, Actor: leader, Target: "maker.builder", Text: "Need an implementer."})
	act(t, o, Action{Action: "switch", Job: id, Model: "new"})
	act(t, o, Action{Action: "resume", Job: id})
	end()
	got := waitJob(t, o, id, "done")
	if got.Result != "Current work" || got.Spent != 22 || got.Model != "new" {
		t.Fatal(got)
	}
	o.mu.RLock()
	defer o.mu.RUnlock()
	worker := o.d.Runs[id].people()[0]
	if worker.ID != "maker.builder" || worker.Memory != "job" || slices.Contains(worker.Tools, "write") || slices.Contains(worker.Tools, "request") {
		t.Fatalf("privilege inheritance %+v", worker)
	}
	if !slices.Contains(o.d.agent("maker.builder").Tools, "write") {
		t.Fatal("persistent bot damaged")
	}
	for _, e := range o.history {
		if strings.Contains(e.Text, "STALE") {
			t.Fatal("late model answer appeared")
		}
	}
}
func TestPatternsAndPrivateExport(t *testing.T) {
	o := office(t)
	var calls atomic.Int32
	addLoopback(t, o, "writer", func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		answer(w, "Generated draft")
	})
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	var last string
	for i := 0; i < 2; i++ {
		last = act(t, o, Action{Action: "run", Brief: "PRIVATE-CANARY", Preset: "research", Model: "writer"}).ID
		waitJob(t, o, last, "done")
		if got := len(o.patterns(ownerDevice)); got != i {
			t.Fatal("pattern detection", got)
		}
	}
	if calls.Load() != 6 {
		t.Fatal(calls.Load())
	}
	if len(o.patterns(Device{ID: "guest", Rooms: []string{"desk"}})) != 0 {
		t.Fatal("private pattern leaked")
	}
	trace, err := o.publicTrace(last)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := json.Marshal(trace)
	if strings.Contains(string(b), "PRIVATE-CANARY") || strings.Contains(string(b), last) || strings.Contains(string(b), "Generated draft") {
		t.Error("replay retained sensitive text")
	}
	decorated := act(t, o, Action{Action: "createTeam", Name: "PRIVATE-CANARY", Text: "private-canary: hide this, secret: second half"})
	o.mu.RLock()
	safe := sanitized(*o.d.preset(decorated.ID))
	o.mu.RUnlock()
	b, _ = json.Marshal(safe)
	if strings.Contains(strings.ToLower(string(b)), "private-canary") || strings.Contains(string(b), "secret") {
		t.Fatal("legacy names in export")
	}
}
func TestPrivateDataAndBadProfile(t *testing.T) {
	o := office(t)
	p := Profile{ID: "hosted", Provider: "responses", BaseURL: "https://example.org", Model: "unit"}
	act(t, o, Action{Action: "profile", Profile: &p})
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "run", Model: "hosted", Brief: "test"}, ""); err == nil {
		t.Fatal("local-only failure")
	}
	if _, err := o.profileFor("hosted"); err == nil {
		t.Fatal("local-only read failure")
	}
	for _, addr := range []string{"http://host.invalid", "https://user:pass@example.invalid", "http://localhost/path?token=bad", "file:///etc/hosts"} {
		p.BaseURL = addr
		if _, err := normalizeProfile(p); err == nil {
			t.Fatal(addr)
		}
	}
	p.Provider = "ollama"
	p.BaseURL = "http://127.0.0.1:11434"
	p.Model = "remote:cloud"
	if normalized, err := normalizeProfile(p); err != nil || normalized.Local {
		t.Fatal("cloud model passed local-only policy")
	}
	if _, err := o.Action(context.Background(), Device{ID: "revoked", Owner: true}, Action{Action: "revoke"}, ""); !errors.Is(err, denied) {
		t.Fatal("revoked access")
	}
}
func TestRoleRebindAndImport(t *testing.T) {
	o := office(t)
	id := act(t, o, Action{Action: "run", Brief: "Build", Preset: "pair"}).ID
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "reassign", Job: id, Actor: "maker.builder", Target: "scout.curator"}, ""); err == nil {
		t.Fatal("reader received build rights")
	}
	p := sanitized(*o.d.preset("launch"))
	p.Name = "Another team"
	p.Roles[0].Partners[0].Model = "hosted"
	p.Roles[0].Partners[0].MCP = []string{"private"}
	saved := act(t, o, Action{Action: "preset", Definition: &p})
	imported := o.d.preset(saved.ID)
	if imported == nil || len(imported.Roles) != 6 || len(imported.Edges) != 9 {
		t.Fatal("lost launch team")
	}
	for _, a := range imported.people() {
		if a.Model != "" || len(a.MCP) != 0 {
			t.Fatal("embedded credential or tool authority")
		}
	}
}
func TestIdempotentPairingAndCredentials(t *testing.T) {
	o := office(t)
	id := o.Bootstrap()
	if _, ok := o.authorize(id, false); ok {
		t.Fatal("one-use sign-in accepted as bearer")
	}
	if _, ok := o.authorize(id, true); !ok {
		t.Fatal("cannot bootstrap")
	}
	if _, ok := o.authorize(id, true); ok {
		t.Fatal("bootstrap reused")
	}
	r, e := o.Action(context.Background(), ownerDevice, Action{Action: "pair", Name: "guest"}, "k")
	if e != nil {
		t.Fatal(e)
	}
	duplicate, e := o.Action(context.Background(), ownerDevice, Action{Action: "pair", Name: "guest"}, "k")
	if e != nil || duplicate.Token != "" || duplicate.ID != r.ID || len(o.d.Devices) != 1 {
		t.Fatal("pairing replay")
	}
	b, _ := json.Marshal(o.d)
	if strings.Contains(string(b), r.Token) {
		t.Error("raw credentials persisted")
	}
}
