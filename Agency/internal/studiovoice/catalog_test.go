package studiovoice

import (
	"encoding/json"
	"fmt"
	"net/http"
	"strings"
	"testing"
)

func TestPreviewIsStatelessAndOnlyModelsForSpeechAreDisplayed(t *testing.T) {
	for _, name := range []string{"ELEVENLABS_API_KEY", "FISH_API_KEY", "FISH_AUDIO_API_KEY"} {
		t.Setenv(name, "")
	}
	saved := "previous-key"
	cb := cloudCallbacks()
	cb.Key = func(id string) string { return saved }
	cb.StoreKey = func(id, key string) error { saved = key; return nil }
	s := newTestService(t, cb)
	gets := 0
	s.client.Transport = transportFunc(func(r *http.Request) (*http.Response, error) {
		gets++
		if r.Method != "GET" || r.URL.Host != "api.elevenlabs.io" || r.Header.Get("xi-api-key") != "preview-key" || r.Header.Get("Authorization") != "" {
			t.Error("unexpected account, request or hostname")
		}
		switch r.URL.Path {
		case "/v1/models":
			return mockResponse(200, "application/json", `[{"model_id":"new-tts","can_do_text_to_speech":true},{"model_id":"speech-recognition","can_do_text_to_speech":false}]`), nil
		case "/v2/voices":
			if r.URL.Query().Get("next_page_token") == "page-two" {
				return mockResponse(200, "application/json", `{"voices":[{"voice_id":"b","name":"Second voice"}]}`), nil
			}
			return mockResponse(200, "application/json", `{"voices":[{"voice_id":"a","name":"First voice","preview_url":"https://cdn.elevenlabs.io/sample.wav"}],"next_page_token":"page-two","has_more":true}`), nil
		}
		return mockResponse(404, "application/json", "{}"), nil
	})
	for i, cursor := range []string{"", "page-two"} {
		body := fmt.Sprintf(`{"provider":"elevenlabs","key":"preview-key","cursor":%q}`, cursor)
		reply := call(s, "catalog", body)
		var result catalogReply
		if reply.Code != 200 || json.Unmarshal(reply.Body.Bytes(), &result) != nil || len(result.Voices) != 1 || len(result.Models) != 1 || result.Models[0] != "new-tts" || (result.Next == "page-two") != (i == 0) || strings.Contains(reply.Body.String(), "preview-key") {
			t.Fatal("catalog wrong or credential exposed")
		}
	}
	if gets != 3 || saved != "previous-key" || len(s.previews) > 0 {
		t.Fatal("catalog modified saved account")
	}
	if call(s, "key", `{"provider":"elevenlabs","key":"preview-key"}`).Code != 200 {
		t.Fatal("could not connect")
	}
	r := call(s, "catalog", `{"provider":"elevenlabs"}`)
	if r.Code != 200 || s.previews["elevenlabs:a"] == "" {
		t.Fatal("lost account preview")
	}
	if call(s, "settings", `{"voice":"elevenlabs:a","options":{"elevenlabs":{"model":"new-tts"}}}`).Code != 200 {
		t.Fatal("current model rejected")
	}
	if call(s, "settings", `{"options":{"elevenlabs":{"model":"speech-recognition"}}}`).Code != 400 {
		t.Fatal("speech recognition offered for output")
	}
}
func TestCredentialNeverReflectedByCatalog(t *testing.T) {
	cb := cloudCallbacks()
	s := newTestService(t, cb)
	s.client.Transport = transportFunc(func(r *http.Request) (*http.Response, error) {
		return mockResponse(200, "application/json", `{"voices":[],"has_more":true,"next_page_token":"compact-private-test-key"}`), nil
	})
	rep := call(s, "catalog", `{"provider":"elevenlabs","key":"private-test-key"}`)
	if rep.Code < 400 || strings.Contains(rep.Body.String(), "private-test-key") {
		t.Fatal("credential showed up in cursor")
	}
}
