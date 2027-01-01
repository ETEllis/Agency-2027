package studio

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

func office(t *testing.T) *Office {
	t.Helper()
	o, err := Open(filepath.Join(t.TempDir(), "spec"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { o.Close() })
	return o
}
func act(t *testing.T, o *Office, a Action) Reply {
	t.Helper()
	r, err := o.Action(context.Background(), ownerDevice, a, "")
	if err != nil {
		t.Fatalf("%s: %v", a.Action, err)
	}
	return r
}
func TestStudioPreset(t *testing.T) {
	for _, p := range presets() {
		if err := validatePreset(p); err != nil {
			t.Fatal(p.Name, err)
		}
		if p.ID == "studio" {
			if len(p.Roles) != 10 || len(p.people()) != 20 || len(p.Edges) != 22 {
				t.Fatalf("wrong topology %d, %d, %d", len(p.Roles), len(p.people()), len(p.Edges))
			}
			for _, r := range p.Roles {
				if len(r.Partners) != 2 || r.Partners[0].Prompt == r.Partners[1].Prompt {
					t.Error(r.ID)
				}
			}
		}
	}
}
func TestOfficeTransactionAndGoal(t *testing.T) {
	o := office(t)
	ctx := context.Background()
	a := Action{Action: "run", Brief: "Check the rules", Preset: "studio"}
	r, err := o.Action(ctx, ownerDevice, a, "request-1")
	if err != nil {
		t.Fatal(err)
	}
	r2, err := o.Action(ctx, ownerDevice, a, "request-1")
	if err != nil || r2.ID != r.ID || len(o.d.Jobs) != 1 {
		t.Fatal(r2, err)
	}
	a.Brief = "different"
	if _, err = o.Action(ctx, ownerDevice, a, "request-1"); err != conflict {
		t.Fatal(err)
	}
	d := act(t, o, Action{Action: "challenge", Job: r.ID, Text: "No discount legally available", Brief: "Display an explanation"})
	if o.d.job(r.ID).Brief != "Check the rules" {
		t.Fatal("silent goal change")
	}
	yes := true
	act(t, o, Action{Action: "decide", ID: d.ID, Approve: &yes})
	if o.d.job(r.ID).Brief != "Display an explanation" {
		t.Fatal("approved revision lost")
	}
	if _, err = o.Action(ctx, ownerDevice, Action{Action: "decide", ID: d.ID, Approve: &yes}, ""); err != conflict {
		t.Fatal("double approval")
	}
	act(t, o, Action{Action: "pause", Job: r.ID})
	before := o.d.Rev
	if err = o.Close(); err != nil {
		t.Fatal(err)
	}
	restarted, err := Open(o.dir)
	if err != nil {
		t.Fatal(err)
	}
	defer restarted.Close()
	if restarted.d.Rev <= before || restarted.d.job(r.ID).Status != "paused" || len(restarted.history) != len(o.history) {
		t.Fatal("recovery mismatch")
	}
}
func TestOfficeRoomIsolation(t *testing.T) {
	o := office(t)
	j := act(t, o, Action{Action: "run", Brief: "PRIVATE-CANARY", Preset: "solo"})
	a := act(t, o, Action{Action: "pair", Name: "Guest", Rooms: []string{"desk"}})
	guest, ok := o.authorize(a.Token, false)
	if !ok {
		t.Fatal("not authorized")
	}
	if _, err := o.Action(context.Background(), guest, Action{Action: "pause", Job: j.ID}, ""); err != denied {
		t.Fatal(err)
	}
	if _, err := o.Action(context.Background(), guest, Action{Action: "run", Room: "desk", Brief: "test"}, ""); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(o.Handler(nil))
	defer server.Close()
	req, _ := http.NewRequest("GET", server.URL+"/api/state", nil)
	req.Header.Set("Authorization", "Bearer "+a.Token)
	resp, err := server.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 200 || strings.Contains(string(body), "PRIVATE-CANARY") || strings.Contains(string(body), a.Token) {
		t.Fatal("room leaked or access denied")
	}
	act(t, o, Action{Action: "revoke", ID: a.ID})
	resp, err = server.Client().Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != 401 {
		t.Fatal("revoked token accepted")
	}
}
func TestOfficeTiming(t *testing.T) {
	o := office(t)
	when := time.Date(2026, 3, 7, 12, 0, 0, 0, time.UTC)
	s := Schedule{Name: "Morning", Model: "local", Preset: "director", Zone: "America/Detroit", At: when.Format(time.RFC3339), Brief: "hello", Interval: 86400, QuietStart: "21:00", QuietEnd: "07:00"}
	id := act(t, o, Action{Action: "schedule", Schedule: &s}).ID
	if !quiet(s, when.Add(-time.Hour)) {
		t.Fatal("woke at six")
	}
	o.tick(when)
	o.tick(when)
	if len(o.d.Jobs) != 1 || o.d.schedule(id).At != "2026-03-08T11:00:00Z" {
		t.Fatal(o.d.schedule(id), len(o.d.Jobs))
	}
}
func TestProviderStreams(t *testing.T) {
	for _, pair := range [][2]string{
		{"ollama", "{\"message\":{\"content\":\"hello\"},\"done\":true}"},
		{"responses", "data: {\"type\":\"response.output_text.delta\",\"delta\":\"hello\"}\n\ndata: {\"type\":\"response.completed\"}"},
		{"anthropic", "data: {\"type\":\"content_block_delta\",\"delta\":{\"text\":\"hello\"}}\n\ndata: {\"type\":\"message_stop\"}"},
		{"gemini", "data: {\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"hello\"}]},\"finishReason\":\"STOP\"}]}"},
		{"compatible", "data: {\"choices\":[{\"delta\":{\"content\":\"hello\"}}]}\ndata: [DONE]"},
	} {
		s := streamAdapter{p: Profile{Provider: pair[0]}}
		if err := s.parse(strings.NewReader(pair[1])); err != nil || s.stats.Text != "hello" {
			t.Fatal(pair[0], s.stats, err)
		}
	}
	s := streamAdapter{p: Profile{Provider: "ollama"}}
	if s.parse(strings.NewReader("{\"message\":{\"content\":\"oops\"}}")) == nil {
		t.Error("truncated stream accepted")
	}
}
func TestLocalModel(t *testing.T) {
	if os.Getenv("AGENCY_TEST_LOCAL") != "1" {
		t.Skip("opt in to using installed Ollama")
	}
	o := office(t)
	p, err := o.profileFor("local")
	if err != nil {
		t.Fatal(err)
	}
	models, err := discover(context.Background(), p, "")
	if err != nil || !slices.Contains(models, p.Model) {
		t.Fatal(models, err)
	}
	for _, m := range models {
		if isCloudModel(m) {
			t.Error(m)
		}
	}
	x, err := o.complete(context.Background(), p, "Answer directly.", "Give me one reason to delegate work.", 180, nil)
	if err != nil || x.Tokens < 1 || x.Text == "" {
		t.Fatal(x, err)
	}
	fmt.Printf("model=%s tokens=%d latency=%d ms result=%s\n", p.Model, x.Tokens, x.Latency, x.Text)
}

func waitJob(t *testing.T, o *Office, id string, status ...string) Job {
	t.Helper()
	deadline := time.After(120 * time.Second)
	for {
		o.mu.RLock()
		j := *o.d.job(id)
		changed := o.changed
		o.mu.RUnlock()
		if slices.Contains(status, j.Status) {
			return j
		}
		if j.Status == "failed" {
			t.Fatal(j.Result)
		}
		select {
		case <-deadline:
			t.Fatalf("stalled %s at step %d", j.Status, j.Step)
		case <-changed:
		}
	}
}
func TestCheckoutRecovery(t *testing.T) {
	o := office(t)
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Preset: "checkout", Brief: "Buy a hat with a single tap."}).ID
	j := waitJob(t, o, id, "done")
	state := o.Snapshot(ownerDevice)
	var broke, returned bool
	for _, e := range state.Events {
		if e.Job != id {
			continue
		}
		t.Logf("%d%% %s %s %s", e.Progress, e.Actor, e.Kind, e.Text)
		if e.Kind == "failed" && e.Progress == 27 {
			b, err := o.content(e.Artifact)
			if err != nil || !strings.Contains(string(b), "paid 700, want 800") {
				t.Fatal("missing original failure")
			}
			broke = true
		}
		if broke && e.Kind == "return" && e.Target == "architect.planner" {
			returned = true
		}
	}
	if !returned || j.Progress != 100 || j.Ticket == "" || len(j.Artifacts) < 5 {
		t.Fatal(j)
	}
	entries, err := o.ledger.Replay(context.Background())
	if err != nil || len(entries) == 0 {
		t.Fatal("no Director wake signal", err)
	}
}

func TestOfficeStartsWithVoice(t *testing.T) {
	o := office(t)
	voice, err := o.Voice()
	if err != nil {
		t.Fatal(err)
	}
	s := httptest.NewServer(o.Handler(voice))
	defer s.Close()
	resp, err := s.Client().Get(s.URL + "/api/voice/settings")
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != 401 {
		t.Fatal(resp.Status)
	}
}
