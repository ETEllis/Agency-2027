package studiovoice

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

type testIdentity struct{}

func access(ctx context.Context, room, job string) (string, error) {
	if ctx.Value(testIdentity{}) != "paired" || room != "office" || job == "private" {
		return "", errors.New("forbidden")
	}
	return "Work remains pending.", nil
}
func handler(s *Service) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.ServeHTTP(w, r.WithContext(context.WithValue(r.Context(), testIdentity{}, "paired")))
	})
}
func newTestService(t *testing.T, cb Callbacks) *Service {
	t.Helper()
	s, err := New(t.TempDir(), cb)
	if err != nil {
		t.Fatal(err)
	}
	return s
}
func call(s *Service, path string, input string) *httptest.ResponseRecorder {
	method := "POST"
	if input == "" {
		method = "GET"
	}
	req := httptest.NewRequest(method, "http://studio/api/voice/"+path, strings.NewReader(input))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	handler(s).ServeHTTP(w, req)
	return w
}
func eventsFrom(t *testing.T, r io.Reader) []Event {
	t.Helper()
	events := []Event{}
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 4096), 2<<20)
	for scanner.Scan() {
		if strings.HasPrefix(scanner.Text(), "data: ") {
			var e Event
			if err := json.Unmarshal(bytes.TrimPrefix(scanner.Bytes(), []byte("data: ")), &e); err != nil {
				t.Fatal(err)
			}
			events = append(events, e)
		}
	}
	if err := scanner.Err(); err != nil {
		t.Fatal(err)
	}
	return events
}
func TestConversationSeparateModelsRevisionAndRecovery(t *testing.T) {
	var history []Event
	var mu sync.Mutex
	var arrived atomic.Int32
	both := make(chan struct{})
	s := newTestService(t, Callbacks{
		Context: access,
		Record: func(ctx context.Context, e Event) error {
			if ctx.Value(testIdentity{}) != "paired" {
				return errors.New("lost identity")
			}
			mu.Lock()
			defer mu.Unlock()
			history = append(history, e)
			return nil
		},
		Stream: func(ctx context.Context, profile, system, prompt string, emit func(string) error) error {
			if !strings.Contains(prompt, "Work remains pending.") || !strings.Contains(system, "cannot perform actions") {
				return errors.New("lost context")
			}
			if arrived.Add(1) == 2 {
				close(both)
			}
			select {
			case <-both:
			case <-time.After(time.Second):
				return errors.New("serial execution")
			}
			if strings.Contains(prompt, "my change") && !strings.Contains(prompt, "First brief") {
				return errors.New("lost preceding brief")
			}
			if err := emit("From "); err != nil {
				return err
			}
			return emit(profile)
		},
	})
	answer := call(s, "turn", `{"room":"office","job":"one","fast":"fast1","deep":"review1","text":"First brief"}`)
	if answer.Code != 200 {
		t.Fatalf("%d %s", answer.Code, answer.Body.String())
	}
	events := eventsFrom(t, answer.Body)
	if len(events) != 8 || events[0].Kind != "transcript" || events[7].Kind != "done" {
		t.Fatal(events)
	}
	final := map[string]string{}
	for _, e := range events {
		if e.Revision != 1 {
			t.Fatal(e)
		}
		if e.Kind == "final" {
			final[e.Lane] = e.Text
		}
	}
	if final["fast"] != "From fast1" || final["deep"] != "From review1" {
		t.Fatal(final)
	}
	if len(history) != 3 {
		t.Fatalf("unexpected durable event count %d", len(history))
	}
	if rec := call(s, "turn", `{"room":"office","revision":0,"text":"obsolete","fast":"fast1"}`); rec.Code != 409 {
		t.Fatal(rec.Code)
	}
	// Reopen storage as a different device after a cold restart.
	restored, err := New(s.dir, s.cb)
	if err != nil {
		t.Fatal(err)
	}
	turn := call(restored, "turn", `{"room":"office","revision":1,"text":"my change","fast":"newModel","deep":""}`)
	if turn.Code != 200 || !strings.Contains(turn.Body.String(), "From newModel") {
		t.Fatalf("handoff %s", turn.Body.String())
	}
	rec := call(restored, "transcript?room=office&after=1", "")
	if rec.Code != 200 || strings.Contains(rec.Body.String(), "First brief") || !strings.Contains(rec.Body.String(), "my change") {
		t.Fatal(rec.Body.String())
	}
	items, err := os.ReadDir(filepath.Join(s.dir, "transcripts"))
	if err != nil || len(items) != 1 {
		t.Fatalf("transcripts: %v %v", items, err)
	}
	info, err := items[0].Info()
	if err != nil || info.Mode().Perm()&0077 != 0 {
		t.Fatalf("permissions: %v, %v", info, err)
	}
	for _, path := range []string{"transcript?room=other", "transcript?room=office&session=..%2Fsecret", "transcript?room="} {
		if rec := call(restored, path, ""); rec.Code != 403 || strings.Contains(rec.Body.String(), "my change") {
			t.Fatalf("room leak %s", path)
		}
	}
}
func TestAlreadyPlayingTurnInterruptedByNewInstruction(t *testing.T) {
	first := make(chan struct{})
	canceled := make(chan struct{})
	s := newTestService(t, Callbacks{Context: access, Stream: func(ctx context.Context, profile, sys, prompt string, emit func(string) error) error {
		if strings.Contains(prompt, "Latest caller request:\nchange") {
			if strings.Contains(prompt, "obsolete!") {
				t.Error("partial response reused")
			}
			return emit("new answer")
		}
		if err := emit("obsolete!"); err != nil {
			return err
		}
		close(first)
		<-ctx.Done()
		if emit("should never arrive") == nil {
			t.Error("allowed stale response")
		}
		close(canceled)
		return ctx.Err()
	}})
	done := make(chan *httptest.ResponseRecorder)
	go func() { done <- call(s, "turn", `{"room":"office","text":"initial","fast":"a"}`) }()
	select {
	case <-first:
	case <-time.After(time.Second * 3):
		t.Fatal("no stream")
	}
	start := time.Now()
	next := call(s, "turn", `{"room":"office","text":"change","fast":"b","revision":1}`)
	if next.Code != 200 || !strings.Contains(next.Body.String(), "new answer") {
		t.Fatal(next.Body.String())
	}
	select {
	case <-canceled:
	case <-time.After(time.Second * 2):
		t.Fatal("first model still running")
	}
	select {
	case prev := <-done:
		body := prev.Body.String()
		if !strings.Contains(body, `"kind":"stale"`) || strings.Contains(body, "should never arrive") {
			t.Fatal(body)
		}
	case <-time.After(time.Second):
		t.Fatal("response still open")
	}
	t.Logf("fixture interruption to revised answer and cancelled predecessor %s", time.Since(start))
	if rec := call(s, "interrupt", `{"room":"office","revision":1}`); rec.Code != 409 {
		t.Fatalf("stale interrupt: %d", rec.Code)
	}
	if rec := call(s, "speak", `{"room":"office","revision":1,"text":"stale"}`); rec.Code != 409 {
		t.Fatalf("stale playback: %d", rec.Code)
	}
	if rec := call(s, "interrupt", `{"room":"office","revision":2}`); rec.Code != 200 {
		t.Fatal(rec.Code)
	}
	if rec := call(s, "speak", `{"room":"office","revision":2,"text":"stale"}`); rec.Code != 409 {
		t.Fatalf("paused playback: %d", rec.Code)
	}
	tr := call(s, "transcript?room=office", "")
	if !strings.Contains(tr.Body.String(), "stale") || strings.Contains(tr.Body.String(), "obsolete!") {
		t.Fatal(tr.Body.String())
	}
}

func TestClientDisconnectAndPolicyChangeStopStreams(t *testing.T) {
	for _, mode := range []string{"disconnect", "localOnly"} {
		t.Run(mode, func(t *testing.T) {
			var local atomic.Bool
			canceled := make(chan struct{})
			s := newTestService(t, Callbacks{LocalOnly: local.Load, Context: access, Stream: func(ctx context.Context, profile, system, text string, emit func(string) error) error {
				defer close(canceled)
				if err := emit("part"); err != nil {
					return err
				}
				select {
				case <-ctx.Done():
					return ctx.Err()
				case <-time.After(4 * time.Second):
					return errors.New("timeout")
				}
			}})
			srv := httptest.NewServer(handler(s))
			defer srv.Close()
			resp, err := srv.Client().Post(srv.URL+"/api/voice/turn", "application/json", strings.NewReader(`{"room":"office","text":"check","fast":"one"}`))
			if err != nil {
				t.Fatal(err)
			}
			defer resp.Body.Close()
			if resp.StatusCode != 200 {
				t.Fatal(resp.StatusCode)
			}
			scanner := bufio.NewScanner(resp.Body)
			if !scanner.Scan() || !strings.Contains(scanner.Text(), "transcript") {
				t.Fatal("no transcript")
			}
			if mode == "disconnect" {
				_ = resp.Body.Close()
			} else {
				local.Store(true)
			}
			select {
			case <-canceled:
			case <-time.After(2 * time.Second):
				t.Fatal("stream not cancelled")
			}
		})
	}
}

func TestPrivacyAndBoundedInput(t *testing.T) {
	s := newTestService(t, Callbacks{Context: access, Stream: func(ctx context.Context, profile, system, text string, emit func(string) error) error {
		return fmt.Errorf("provider rejected internal secret")
	}})
	for path, input := range map[string]string{
		"turn":      `{"room":"forbidden","text":"x","fast":"a"}`,
		"interrupt": `{"room":"office","job":"private","revision":1}`,
	} {
		if got := call(s, path, input).Code; got != 403 {
			t.Fatal(got)
		}
	}
	for _, malformed := range []string{`{"model":"x"}`, `{"text":"x"}{}`, strings.Repeat("a", 70000)} {
		if got := call(s, "turn", malformed).Code; got != 400 {
			t.Fatalf("malformed input: %d", got)
		}
	}
	errResult := call(s, "turn", `{"room":"office","text":"brief","fast":"trusted"}`)
	if strings.Contains(errResult.Body.String(), "internal secret") || !strings.Contains(errResult.Body.String(), `"kind":"error"`) {
		t.Fatal("redaction failed")
	}
	r := httptest.NewRequest("POST", "http://studio/api/voice/key", nil)
	r.Header.Set("Origin", "https://unknown.example")
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatal(w.Code)
	}
}

func TestHandsFreeRequiresLocalStreamForBothLanes(t *testing.T) {
	const input = `{"room":"office","text":"check","fast":"first","deep":"second","localOnly":true}`
	var ordinary, local atomic.Int32
	cb := Callbacks{
		Context: access,
		Stream: func(_ context.Context, _, _, _ string, emit func(string) error) error {
			ordinary.Add(1)
			return emit("manual")
		},
	}
	if w := call(newTestService(t, cb), "turn", input); w.Code != http.StatusForbidden || ordinary.Load() != 0 {
		t.Fatal("local turn failed open", w.Code)
	}
	cb.LocalStream = func(_ context.Context, id, _, _ string, emit func(string) error) error {
		local.Add(1)
		if id == "second" {
			return errors.New("profile no longer local")
		}
		return emit("here")
	}
	s := newTestService(t, cb)
	w := call(s, "turn", input)
	if w.Code != http.StatusOK || local.Load() != 2 || ordinary.Load() != 0 ||
		!strings.Contains(w.Body.String(), `"kind":"error"`) || !strings.Contains(w.Body.String(), `"text":"here"`) {
		t.Fatal("expected a local answer and a rejected review without a hosted retry", w.Code, w.Body.String())
	}
	manual := call(s, "turn", `{"room":"office","text":"ask","fast":"first","deep":""}`)
	if manual.Code != http.StatusOK || ordinary.Load() != 1 {
		t.Fatal("ordinary explicit requests still use their own route", manual.Code)
	}
}
