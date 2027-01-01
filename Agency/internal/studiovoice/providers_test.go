package studiovoice

import (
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

type transportFunc func(*http.Request) (*http.Response, error)

func (f transportFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
func mockResponse(status int, mime, body string) *http.Response {
	h := http.Header{}
	h.Set("Content-Type", mime)
	return &http.Response{StatusCode: status, Header: h, Body: io.NopCloser(strings.NewReader(body))}
}

func cloudCallbacks() Callbacks {
	return Callbacks{Context: access, Key: func(provider string) string { return "test-" + provider + "-not-real" }, LocalOnly: func() bool { return false }}
}

func TestTwoProviderCatalogsPreferencesAndCredentialBoundary(t *testing.T) {
	keys := map[string]string{}
	for _, k := range []string{"FISH_API_KEY", "ELEVENLABS_API_KEY", "OPENAI_API_KEY"} {
		t.Setenv(k, "")
	}
	cb := cloudCallbacks()
	cb.StoreKey = func(k, v string) error { keys[k] = v; return nil }
	cb.Key = func(k string) string { return keys[k] }
	s := newTestService(t, cb)
	for _, p := range []string{"fish", "elevenlabs"} {
		body := fmt.Sprintf(`{"provider":%q,"key":"TEST-SECRET-%s"}`, p, p)
		result := call(s, "key", body)
		if result.Code != 200 || strings.Contains(result.Body.String(), "TEST-SECRET") {
			t.Fatal("credential store invariant")
		}
	}
	if len(keys) != 2 {
		t.Fatal("lost provider key")
	}
	s.client.Transport = transportFunc(func(req *http.Request) (*http.Response, error) {
		q := req.URL.Query()
		switch req.URL.Host {
		case "api.fish.audio":
			if q.Get("self") != "true" || q.Get("title") != "Coast" || q.Get("page") != "2" || req.Header.Get("Authorization") != "Bearer TEST-SECRET-fish" || req.Header.Get("xi-api-key") != "" {
				t.Error("Fish request shape")
			}
			return mockResponse(200, "application/json", `{"total":90,"items":[{"_id":"fish1","title":"Coast","description":"understated","languages":["en"],"samples":[{"audio":"https://platform.r2.fish.audio/task/test.mp3"}]}]}`), nil
		case "api.elevenlabs.io":
			if q.Get("search") != "City" || q.Get("next_page_token") != "next" || req.URL.Path != "/v2/voices" || req.Header.Get("xi-api-key") != "TEST-SECRET-elevenlabs" || req.Header.Get("Authorization") != "" {
				t.Error("ElevenLabs request shape")
			}
			return mockResponse(200, "application/json", `{"has_more":true,"next_page_token":"b","voices":[{"voice_id":"v","name":"City","labels":{"language":"de"},"preview_url":"https://example.org/not-allowed.mp3"}]}`), nil
		case "platform.r2.fish.audio":
			if req.Header.Get("Authorization") != "" || req.Header.Get("xi-api-key") != "" {
				t.Error("credential sent to CDN")
			}
			return mockResponse(200, "audio/mpeg", "fixture-audio"), nil
		default:
			return nil, errors.New("unexpected host")
		}
	})
	var wg sync.WaitGroup
	for _, req := range []struct {
		query, voice, next string
		preview            bool
	}{
		{"provider=fish&q=Coast&cursor=2", "fish:fish1", "3", true},
		{"provider=elevenlabs&q=City&cursor=next", "elevenlabs:v", "b", false},
	} {
		wg.Add(1)
		go func() {
			defer wg.Done()
			w := call(s, "voices?"+req.query, "")
			var data library
			if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &data) != nil || data.Next != req.next || len(data.Voices) != 1 || data.Voices[0].ID != req.voice || data.Voices[0].Preview != req.preview {
				t.Errorf("library mismatch: %d %s", w.Code, w.Body.String())
			}
		}()
	}
	wg.Wait()
	preview := call(s, "speak", `{"voice":"fish:fish1","preview":true}`)
	if preview.Code != 200 || preview.Body.String() != "fixture-audio" {
		t.Fatalf("preview %d %s", preview.Code, preview.Body.String())
	}
	if blocked := call(s, "speak", `{"voice":"elevenlabs:v","preview":true}`); blocked.Code != 404 {
		t.Fatalf("unsafe preview fetched %d", blocked.Code)
	}
	saved := call(s, "settings", `{"voice":"fish:fish1","stt":"elevenlabs","fast":"speech","deep":"check","favorite":"elevenlabs:v","agent":"director.lead","assigned":"fish:fish1","options":{"fish":{"model":"s3-pro-free","speed":1.1,"temperature":0.65,"topP":0.8}}}`)
	if saved.Code != 200 {
		t.Fatal(saved.Body.String())
	}
	b, err := os.ReadFile(filepath.Join(s.dir, "preferences.json"))
	if err != nil || bytes.Contains(b, []byte("TEST-SECRET")) || bytes.Contains(b, []byte("platform.r2")) {
		t.Fatal("secrets or previews in preferences")
	}
	reopened, err := New(s.dir, cb)
	if err != nil {
		t.Fatal(err)
	}
	p := reopened.snapshot()
	if p.Assignments["director.lead"] != "fish:fish1" || p.Favorites[0] != "elevenlabs:v" || p.Deep != "check" || p.STT != "elevenlabs" || p.Options["fish"].Model != "s3-pro-free" {
		t.Fatal(p)
	}
	if off := call(reopened, "settings", `{"favorite":"elevenlabs:v","agent":"director.lead","assigned":""}`); off.Code != 200 || len(reopened.snapshot().Assignments) != 0 || len(reopened.snapshot().Favorites) != 0 {
		t.Fatal("settings not cleared")
	}
}

func TestPaidControlsClosedByDefault(t *testing.T) {
	cb := cloudCallbacks()
	cb.LocalOnly = nil
	s := newTestService(t, cb)
	s.client.Transport = transportFunc(func(*http.Request) (*http.Response, error) {
		t.Fatal("network attempt with local-only enabled")
		return nil, nil
	})
	for _, req := range []struct {
		path, body string
		code       int
	}{
		{"voices?provider=fish", "", 403},
		{"voices?provider=elevenlabs", "", 403},
		{"speak", `{"voice":"fish:a","text":"test"}`, 403},
		{"speak", `{"voice":"elevenlabs:a","text":"test","fallback":"openai:marin"}`, 400},
		{"design", `{"provider":"fish","description":"gentle"}`, 403},
		{"settings", `{"options":{"fish":{"model":"s3-pro-fre"}}}`, 400},
		{"settings", `{"options":{"elevenlabs":{"temperature":1}}}`, 400},
		{"settings", `{"voice":"local:../anything"}`, 400},
		{"listen?provider=fish", "", 403},
		{"live", "", 403},
	} {
		w := call(s, req.path, req.body)
		if w.Code != req.code {
			t.Errorf("%s got %d want %d", req.path, w.Code, req.code)
		}
	}
}

func TestHostedPayloadsAndNoAutomaticRetries(t *testing.T) {
	s := newTestService(t, cloudCallbacks())
	hits := 0
	s.client.Transport = transportFunc(func(req *http.Request) (*http.Response, error) {
		hits++
		var b map[string]any
		if json.NewDecoder(req.Body).Decode(&b) != nil {
			t.Error("bad JSON")
		}
		switch req.URL.Path {
		case "/v1/text-to-voice/design":
			if b["model_id"] != "eleven_ttv_v4" || b["auto_generate_text"] != true {
				t.Error(b)
			}
			return mockResponse(200, "application/json", `{"previews":[{"generated_voice_id":"voice123","audio_base_64":"aGVsbG8="}]}`), nil
		case "/v1/voice-design":
			if req.Header.Get("model") != "voice-design-1" || b["instruction"] != "A warm voice" || b["reference_text"] != "Hello" {
				t.Error(b)
			}
			return mockResponse(200, "application/json", `{"candidates":[{"id":"voice456","audio_base64":"aGVsbG8="}]}`), nil
		case "/v1/tts":
			if req.Header.Get("model") != "s3-pro-free" || b["reference_id"] != "id" || b["temperature"] != 0.6 || b["prosody"].(map[string]any)["speed"] != 0.9 {
				t.Error(b)
			}
			return mockResponse(200, "audio/mpeg", "fish-sample"), nil
		case "/v1/text-to-speech/id/stream":
			if b["model_id"] != "eleven_flash_v2_5" || b["voice_settings"].(map[string]any)["similarity_boost"] != 0.5 {
				t.Error(b)
			}
			return mockResponse(200, "audio/mpeg", "eleven-sample"), nil
		case "/v1/text-to-speech/throttle/stream":
			return mockResponse(429, "text/plain", "NEVER_SHOW_RAW_PROVIDER_TEXT"), nil
		default:
			t.Errorf("unexpected path %s", req.URL.Path)
			return nil, errors.New("bad path")
		}
	})
	for _, tc := range []struct {
		path, input, want string
		code              int
	}{
		{"speak", `{"voice":"fish:id","text":"Hello","options":{"model":"s3-pro-free","temperature":0.6,"speed":0.9}}`, "fish-sample", 200},
		{"speak", `{"voice":"elevenlabs:id","text":"Hello","options":{"stability":0,"similarity":0.5}}`, "eleven-sample", 200},
		{"design", `{"provider":"fish","description":"A warm voice","text":"Hello"}`, "voice456", 200},
		{"design", `{"provider":"elevenlabs","description":"A warm but crisp English voice."}`, "voice123", 200},
		{"speak", `{"voice":"elevenlabs:throttle","text":"No retry"}`, "HTTP 429", 429},
	} {
		w := call(s, tc.path, tc.input)
		if w.Code != tc.code || !strings.Contains(w.Body.String(), tc.want) || strings.Contains(w.Body.String(), "NEVER_SHOW") {
			t.Errorf("got %d %s", w.Code, w.Body.String())
		}
	}
	if hits != 5 {
		t.Fatalf("unexpected retry: %d calls", hits)
	}
}

func TestUploadTranscription(t *testing.T) {
	s := newTestService(t, cloudCallbacks())
	wav := asWAV(make([]byte, 16000), sampleRate)
	s.client.Transport = transportFunc(func(req *http.Request) (*http.Response, error) {
		if err := req.ParseMultipartForm(1 << 20); err != nil {
			t.Error(err)
		}
		name := "file"
		switch req.URL.Host {
		case "api.fish.audio":
			name = "audio"
			if req.Header.Get("model") != "transcribe-2-pro" || req.FormValue("diarize") != "false" {
				t.Error("Fish ASR parameters")
			}
		case "api.elevenlabs.io":
			if req.FormValue("model_id") != "scribe_v2" {
				t.Error("Eleven STT parameters")
			}
		case "api.openai.com":
			if req.FormValue("model") != "gpt-transcribe" {
				t.Error("OpenAI transcription model")
			}
		default:
			t.Error("unrecognized host")
		}
		file, _, err := req.FormFile(name)
		if err != nil {
			return nil, err
		}
		data, err := io.ReadAll(file)
		file.Close()
		if err != nil || !bytes.Equal(wav, data) {
			t.Error("bad WAV")
		}
		return mockResponse(200, "application/json", `{"text":"hello world"}`), nil
	})
	for _, p := range []string{"fish", "elevenlabs", "openai"} {
		req := httptest.NewRequest("POST", "http://studio/api/voice/transcribe?provider="+p, bytes.NewReader(wav))
		req.Header.Set("Content-Type", "audio/wav")
		recorder := httptest.NewRecorder()
		handler(s).ServeHTTP(recorder, req)
		if recorder.Code != 200 || !strings.Contains(recorder.Body.String(), "hello world") {
			t.Fatal(recorder.Code, recorder.Body.String())
		}
	}
}

func TestRevocationCutsBlockedProviderRead(t *testing.T) {
	var revoked atomic.Bool
	cb := cloudCallbacks()
	cb.Authorized = func(context.Context) bool { return !revoked.Load() }
	s := newTestService(t, cb)
	started := make(chan struct{})
	s.client.Transport = transportFunc(func(req *http.Request) (*http.Response, error) {
		close(started)
		select {
		case <-req.Context().Done():
			return nil, req.Context().Err()
		case <-time.After(4 * time.Second):
			return nil, errors.New("timed out")
		}
	})
	done := make(chan *httptest.ResponseRecorder)
	go func() { done <- call(s, "speak", `{"voice":"fish:a","text":"hi"}`) }()
	select {
	case <-started:
	case <-time.After(time.Second):
		t.Fatal("provider did not start")
	}
	revoked.Store(true)
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("provider read not interrupted")
	}
	if w := call(s, "settings", ""); w.Code != 403 {
		t.Fatal("revoked access")
	}
}

func TestPairedLocalVoiceWithCloudEnabledOwner(t *testing.T) {
	cb := cloudCallbacks()
	var keyReads atomic.Int32
	cb.Key = func(provider string) string { keyReads.Add(1); return "fixture" }
	cb.DeviceLocalOnly = func(ctx context.Context) bool { return ctx.Value(testIdentity{}) == "paired" }
	cb.Stream = func(ctx context.Context, id, system, prompt string, emit func(string) error) error {
		if id != "local" && cb.DeviceLocalOnly(ctx) {
			return errors.New("local only")
		}
		return emit("local response")
	}
	s := newTestService(t, cb)
	s.prefs.Voice = "fish:private"
	s.prefs.Deep = "private-reviewer"
	s.prefs.Favorites = []string{"elevenlabs:private"}
	s.client.Transport = transportFunc(func(req *http.Request) (*http.Response, error) {
		t.Error("paired request got network access")
		return nil, errors.New("private")
	})
	prefs := call(s, "settings", "")
	if prefs.Code != 200 || strings.Contains(prefs.Body.String(), "private") || !strings.Contains(prefs.Body.String(), `"localOnly":true`) || !strings.Contains(prefs.Body.String(), `"voice":"local:default"`) {
		t.Fatal(prefs.Body.String())
	}
	for _, tc := range []struct{ path, body string }{
		{"speak", `{"voice":"fish:test","text":"do not bill"}`},
		{"voices?provider=openai", ""}, {"voices?provider=fish", ""}, {"live", ""}, {"listen?provider=elevenlabs", ""},
		{"settings", `{"voice":"fish:other"}`}, {"design", `{}`}, {"key", `{}`},
	} {
		if rec := call(s, tc.path, tc.body); rec.Code != 403 {
			t.Errorf("restricted %s: %d", tc.path, rec.Code)
		}
	}
	result := call(s, "turn", `{"room":"office","fast":"local","text":"hello"}`)
	if result.Code != 200 || !strings.Contains(result.Body.String(), "local response") || strings.Contains(result.Body.String(), "private-reviewer") {
		t.Fatal(result.Body.String())
	}
	if keyReads.Load() != 0 {
		t.Fatalf("paired client triggered %d unwanted credential lookups", keyReads.Load())
	}
	owner := httptest.NewRecorder()
	s.ServeHTTP(owner, httptest.NewRequest("GET", "http://studio/api/voice/settings", nil))
	if owner.Code != 200 || !strings.Contains(owner.Body.String(), "private-reviewer") || !strings.Contains(owner.Body.String(), `"localOnly":false`) {
		t.Fatal("owner settings mutated")
	}
}
