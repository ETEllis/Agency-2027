package studio

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

func TestSetupScanOwnerBoundaryAndLibrary(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "scan")
	o, err := OpenDevice(dir, base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{3}, 32)))
	if err != nil {
		t.Fatal(err)
	}
	defer o.Close()
	for _, provider := range providerDirectory {
		if provider.env != "" {
			t.Setenv(provider.env, "")
		}
	}
	for _, k := range []string{"ELEVENLABS_API_KEY", "FISH_API_KEY", "FISH_AUDIO_API_KEY", "GOOGLE_API_KEY"} {
		t.Setenv(k, "")
	}
	voice, err := o.Voice()
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "voice", "catalog")
	if err = os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
	if err = os.WriteFile(filepath.Join(path, "elevenlabs.json"), []byte(`{"voices":[{"id":"elevenlabs:school","name":"Studio test","preview":true},{"id":"fish:other","name":"Wrong service"},{"id":"elevenlabs:school","name":"Duplicate"}]}`), 0600); err != nil {
		t.Fatal(err)
	}
	serve := o.Handler(voice)
	owner, _ := os.ReadFile(filepath.Join(dir, "owner.token"))
	guest := act(t, o, Action{Action: "pair", Name: "Reader"})
	do := func(token string) *httptest.ResponseRecorder {
		w := httptest.NewRecorder()
		req := httptest.NewRequest("GET", "http://127.0.0.1/api/setup/scan", nil)
		req.Header.Set("Authorization", "Bearer "+token)
		serve.ServeHTTP(w, req)
		return w
	}
	for _, key := range []string{"", guest.Token} {
		w := do(key)
		if w.Code < 400 || strings.Contains(w.Body.String(), "school") {
			t.Fatal("non-owner saw inventory")
		}
	}
	w := do(strings.TrimSpace(string(owner)))
	var a scanResult
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &a) != nil || !a.LocalOnly || !a.OnDevice {
		t.Fatal("bad device scan", w.Code)
	}
	if !strings.Contains(w.Header().Get("Cache-Control"), "no-store") {
		t.Fatal("cacheable inventory")
	}
	found := false
	for _, row := range a.Voices {
		if row.ID == "elevenlabs" {
			found = true
			if row.Ready || row.Source != "library" || len(row.Voices) != 1 || row.Voices[0].Preview {
				t.Fatal("metadata must not claim live playback")
			}
		}
	}
	if !found || len(a.Providers) < 10 {
		t.Fatal("missing provider menu")
	}
	for _, q := range a.Providers {
		if q.Method != "api" || !strings.HasPrefix(q.BaseURL, "https://") {
			t.Fatal("desktop route on mobile", q.ID)
		}
	}
}

func TestScanScopedKeysAndNoGeneration(t *testing.T) {
	key := "private-test-value"
	t.Setenv("GROQ_API_KEY", key)
	if directoryKey(Profile{Provider: "compatible", BaseURL: "https://api.groq.com/openai/v1"}) != key {
		t.Fatal("known service unavailable")
	}
	if directoryKey(Profile{Provider: "compatible", BaseURL: "https://api.groq.com.example.net/openai/v1"}) != "" {
		t.Fatal("credential origin mismatch")
	}
	var reads atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.URL.Path != "/models" || r.Header.Get("Authorization") != "Bearer "+key {
			t.Error("unexpected request")
			w.WriteHeader(400)
			return
		}
		reads.Add(1)
		io.WriteString(w, `{"data":[{"id":"first"},{"id":"second","reasoning_efforts":["low","high"]}]}`)
	}))
	defer srv.Close()
	o, err := OpenDevice(filepath.Join(t.TempDir(), "keys"), base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{5}, 32)))
	if err != nil {
		t.Fatal(err)
	}
	defer o.Close()
	p := Profile{ID: "profile1", Provider: "compatible", BaseURL: srv.URL, Model: "first"}
	act(t, o, Action{Action: "profile", Profile: &p, Key: key})
	entries := o.scanProviders(context.Background(), o.Snapshot(ownerDevice).Profiles, true, false)
	var rows int
	for _, entry := range entries {
		if entry.ProfileID == "profile1" {
			rows = len(entry.Models)
		}
	}
	b, _ := json.Marshal(entries)
	if rows != 2 || reads.Load() != 1 || bytes.Contains(b, []byte(key)) {
		t.Fatal("expected two private choices and one list request")
	}
	p.Model = "second"
	p.ID = "profile2"
	act(t, o, Action{Action: "profile", ID: "profile1", Profile: &p})
	if o.secret(profileKey(p)) != key {
		t.Fatal("no same-destination credential reuse")
	}
	p.ID = "profile3"
	p.BaseURL = "https://another.invalid/v1"
	if _, err = o.Action(context.Background(), ownerDevice, Action{Action: "profile", ID: "profile1", Profile: &p}, ""); err == nil {
		t.Fatal("reused credential at another endpoint")
	}
}
