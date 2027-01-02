package studiovoice

import (
	"context"
	"crypto/sha256"
	"net/http"
	"slices"
	"strings"
	"time"
)

// Model capabilities are tied to the account that advertised them. A user
// previewing a different account must not replace the saved library or key.
type modelCatalog struct {
	key    [32]byte
	models []string
	at     time.Time
}
type catalogReply struct {
	library
	Models []string `json:"models"`
	Detail string   `json:"detail"`
}

func (s *Service) modelsFor(provider string) []string {
	if provider != "elevenlabs" {
		return voiceModels[provider]
	}
	if m := s.cachedModels(s.key(provider)); len(m) > 0 {
		return m
	}
	return voiceModels[provider]
}
func (s *Service) cachedModels(key string) []string {
	if key == "" {
		return nil
	}
	fingerprint := sha256.Sum256([]byte(key))
	s.catalogMu.Lock()
	defer s.catalogMu.Unlock()
	for _, set := range s.catalogs {
		if set.key == fingerprint && time.Since(set.at) < 15*time.Minute {
			return slices.Clone(set.models)
		}
	}
	return nil
}
func (s *Service) readVersions(ctx context.Context, reader *Service, provider, key string) ([]string, string) {
	if provider != "elevenlabs" {
		return voiceModels[provider], "Supported by this version of Agency."
	}
	if models := s.cachedModels(key); len(models) > 0 {
		return models, "Speech models from your account."
	}
	// Some read-only keys can fetch voices but lack models_read scope.
	fallback := func() ([]string, string) {
		return voiceModels[provider], "Your voices loaded. Allow Models read to check the latest speech versions. Showing known versions."
	}
	resp, err := reader.request(ctx, provider, "GET", "/v1/models", "", "", nil)
	if err != nil {
		return fallback()
	}
	list, err := retrieve[[]struct {
		ID  string `json:"model_id"`
		TTS bool   `json:"can_do_text_to_speech"`
	}](resp, 4<<20)
	if err != nil {
		return fallback()
	}
	var models []string
	for _, it := range list {
		if key != "" && strings.Contains(it.ID, key) {
			return fallback()
		}
		if it.TTS && ident.MatchString(it.ID) && !slices.Contains(models, it.ID) && len(models) < 128 {
			models = append(models, it.ID)
		}
	}
	if len(models) == 0 {
		return fallback()
	}
	s.catalogMu.Lock()
	s.catalogs = append([]modelCatalog{{sha256.Sum256([]byte(key)), slices.Clone(models), time.Now()}}, s.catalogs[:min(len(s.catalogs), 3)]...)
	s.catalogMu.Unlock()
	return models, "Speech models from your account."
}
func (s *Service) previewCatalog(w http.ResponseWriter, r *http.Request) {
	var in struct{ Provider, Key, Cursor string }
	if !decode(w, r, &in) {
		return
	}
	if s.localOnly(r.Context()) {
		fail(w, 403, "Allow this connection to check your account first.")
		return
	}
	if !slices.Contains([]string{"elevenlabs", "fish", "openai"}, in.Provider) || len(in.Key) > 8192 || len(in.Cursor) > 2048 || strings.ContainsAny(in.Key+in.Cursor, "\r\n\x00") {
		fail(w, 400, "Choose a service and check the key.")
		return
	}
	key := strings.TrimSpace(in.Key)
	if strings.HasPrefix(key, "abl_") {
		fail(w, 400, "This is a Refuseless model key. Choose Refuseless under models.")
		return
	}
	if key == "" {
		key = s.key(in.Provider)
	}
	if key == "" {
		fail(w, 400, "Enter your key to load this library.")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 18*time.Second)
	defer cancel()
	cb := s.cb
	cb.Key = func(id string) string {
		if id == in.Provider {
			return key
		}
		return ""
	}
	// Isolate preview URLs from the active connection. No credential is written
	// during discovery, and the reader cannot issue a synthesis request.
	reader := &Service{client: s.client, cb: cb, previews: map[string]string{}}
	var result catalogReply
	var err error
	switch in.Provider {
	case "elevenlabs":
		result.library, err = reader.elevenVoices(ctx, "", in.Cursor)
	case "fish":
		result.library, err = reader.fishVoices(ctx, "", in.Cursor, false)
	case "openai":
		for _, id := range realtimeVoices {
			result.Voices = append(result.Voices, Voice{ID: "openai:" + id, Provider: "openai", Name: strings.ToUpper(id[:1]) + id[1:]})
		}
	}
	if err != nil {
		failed(w, err)
		return
	}
	if result.Voices == nil {
		result.Voices = []Voice{}
	}
	if strings.Contains(result.Next, key) || len(result.Next) > 2048 || result.Next != "" && result.Next == in.Cursor {
		fail(w, 502, "The service repeated a page. Refresh your library.")
		return
	}
	result.Models, result.Detail = s.readVersions(ctx, reader, in.Provider, key)
	if in.Provider == "openai" {
		result.Detail = "OpenAI Realtime offers these built-in voices. Preview requires an authorized account."
	}
	if ctx.Err() != nil || s.localOnly(ctx) || s.cb.Authorized != nil && !s.cb.Authorized(ctx) {
		fail(w, 403, "The connection changed. Try again.")
		return
	}
	for i := range result.Voices {
		v := &result.Voices[i]
		if strings.Contains(v.ID, key) || strings.Contains(v.Name, key) || strings.Contains(v.Description, key) || strings.Contains(v.Language, key) || strings.Contains(result.Next, key) {
			fail(w, 502, "The provider returned an invalid catalog.")
			return
		}
	}
	if key == s.key(in.Provider) {
		for i := range result.Voices {
			v := &result.Voices[i]
			if url := reader.previews[v.ID]; url != "" {
				s.cachePreview(v, url)
			}
		}
	}
	write(w, 200, result)
}
