package studiovoice

import (
	"context"
	"errors"
	"maps"
	"net/http"
	"slices"
	"strings"
	"unicode/utf8"
)

type Provider struct {
	ID         string   `json:"id"`
	Name       string   `json:"name"`
	Ready      bool     `json:"ready"`
	Configured bool     `json:"configured"`
	STT        bool     `json:"stt"`
	TTS        bool     `json:"tts"`
	Design     bool     `json:"design"`
	Streaming  bool     `json:"streaming"`
	Models     []string `json:"models"`
	Detail     string   `json:"detail"`
}

var voiceModels = map[string][]string{
	"local":      {"system"},
	"elevenlabs": {"eleven_flash_v2_5", "eleven_v4_turbo", "eleven_multilingual_v2", "eleven_v3", "eleven_v4"},
	"fish":       {"s3-pro", "s3-pro-free", "s2.1-pro", "s2-pro", "drama-3"},
	"openai":     {"gpt-realtime-2.1-mini"},
}

type Options struct {
	Model       string   `json:"model,omitempty"`
	Speed       *float64 `json:"speed,omitempty"`
	Stability   *float64 `json:"stability,omitempty"`
	Similarity  *float64 `json:"similarity,omitempty"`
	Temperature *float64 `json:"temperature,omitempty"`
	TopP        *float64 `json:"topP,omitempty"`
}

func between(v *float64, low, high float64) bool { return v == nil || (*v >= low && *v <= high) }

func (o Options) valid(provider string) bool {
	m, ok := voiceModels[provider]
	// Account-specific versions remain readable after a restart. New choices
	// are checked against the latest catalog before changing the preference.
	dynamic := provider == "elevenlabs" && ident.MatchString(o.Model)
	if !ok || (o.Model != "" && !dynamic && !slices.Contains(m, o.Model)) {
		return false
	}
	if provider == "openai" && o.Speed != nil {
		return false
	}
	if provider != "fish" && (o.Temperature != nil || o.TopP != nil) {
		return false
	}
	if provider != "elevenlabs" && (o.Stability != nil || o.Similarity != nil) {
		return false
	}
	return between(o.Speed, .8, 1.2) && between(o.Stability, 0, 1) && between(o.Similarity, 0, 1) && between(o.Temperature, .1, 1) && between(o.TopP, .1, 1)
}

type Preferences struct {
	Favorites   []string           `json:"favorites"`
	Assignments map[string]string  `json:"assignments"`
	Fast        string             `json:"fast"`
	Deep        string             `json:"deep"`
	STT         string             `json:"stt"`
	Voice       string             `json:"voice"`
	Options     map[string]Options `json:"options"`
}

func defaultPreferences() Preferences {
	options := map[string]Options{}
	for provider, models := range voiceModels {
		options[provider] = Options{Model: models[0]}
	}
	return Preferences{Favorites: []string{}, Assignments: map[string]string{}, STT: "local", Voice: "local:default", Options: options}
}

func (p Preferences) validate() error {
	bad := errors.New("invalid voice configuration")
	if _, ok := voiceModels[p.STT]; !ok || !validVoiceID(p.Voice) {
		return bad
	}
	if p.Fast != "" && !ident.MatchString(p.Fast) || p.Deep != "" && !ident.MatchString(p.Deep) {
		return bad
	}
	if p.Options == nil || p.Favorites == nil || p.Assignments == nil || len(p.Favorites) > 2048 || len(p.Assignments) > 2048 {
		return bad
	}
	for provider, o := range p.Options {
		if !o.valid(provider) {
			return errors.New("unsupported voice model or option")
		}
	}
	for a, v := range p.Assignments {
		if !ident.MatchString(a) || !validVoiceID(v) {
			return bad
		}
	}
	for _, v := range p.Favorites {
		if !validVoiceID(v) {
			return bad
		}
	}
	return nil
}

func validVoiceID(v string) bool {
	provider, id, ok := strings.Cut(v, ":")
	if !ok || id == "" || len(id) > 192 {
		return false
	}
	if provider == "local" {
		return utf8.ValidString(id) && strings.TrimSpace(id) == id && !strings.ContainsAny(id, "/:\\\r\n\t\x00") && !strings.HasPrefix(id, "-")
	}
	_, known := voiceModels[provider]
	return known && ident.MatchString(id)
}

func (s *Service) snapshot() Preferences {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.prefs // Immutable. Settings updates clone all shared collections before mutation.
}

// Never expose another user's catalog, role assignments, provider key status,
// voice IDs or choice of hosted model profile to a local-only device.
func (s *Service) preferencesFor(ctx context.Context) Preferences {
	if s.deviceRestricted(ctx) {
		return defaultPreferences()
	}
	return s.snapshot()
}

func (s *Service) getSettings(w http.ResponseWriter, r *http.Request) {
	local := s.localOnly(r.Context())
	stt := whisperAvailable() || s.hasLocalSpeech()
	tts := localTTS() != "" || s.hasLocalSpeech()
	ps := []Provider{
		{ID: "local", Name: "On this host", Ready: stt || tts, Configured: stt || tts, STT: stt, TTS: tts, Streaming: stt, Models: voiceModels["local"], Detail: "Use local recognition and speech where available. Device voices stay on this device."},
		{ID: "elevenlabs", Name: "ElevenLabs", STT: true, TTS: true, Design: true, Streaming: true, Models: voiceModels["elevenlabs"], Detail: "Scribe realtime recognition and streaming speech. Stability and similarity are model dependent."},
		{ID: "fish", Name: "Fish Audio", STT: true, TTS: true, Design: true, Streaming: true, Models: voiceModels["fish"], Detail: "Streaming recognition, character voices and voice design. Temperature and sampling controls."},
		{ID: "openai", Name: "OpenAI", STT: true, TTS: true, Streaming: true, Models: voiceModels["openai"], Detail: "Recorded transcription and Realtime voice playback. Uses an API key separately from ChatGPT sign-in."},
	}
	for i := 1; i < len(ps); i++ {
		ps[i].Configured = !s.deviceRestricted(r.Context()) && s.key(ps[i].ID) != ""
		ps[i].Ready = ps[i].Configured && !local
		if ps[i].Ready {
			ps[i].Models = s.modelsFor(ps[i].ID)
		}
	}
	write(w, 200, struct {
		Preferences
		LocalOnly bool       `json:"localOnly"`
		Providers []Provider `json:"providers"`
	}{s.preferencesFor(r.Context()), local, ps})
}

func (s *Service) updateSettings(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Favorite string             `json:"favorite"`
		Agent    string             `json:"agent"`
		Assigned *string            `json:"assigned"`
		Fast     *string            `json:"fast"`
		Deep     *string            `json:"deep"`
		STT      *string            `json:"stt"`
		Voice    *string            `json:"voice"`
		Options  map[string]Options `json:"options"`
	}
	if !decode(w, r, &in) {
		return
	}
	if (in.Agent == "") != (in.Assigned == nil) {
		fail(w, 400, "provide both agent and assigned")
		return
	}
	allowed := s.modelsFor("elevenlabs")
	s.mu.Lock()
	p := s.prefs
	p.Options = maps.Clone(p.Options)
	p.Assignments = maps.Clone(p.Assignments)
	p.Favorites = slices.Clone(p.Favorites)
	if in.Favorite != "" {
		if i := slices.Index(p.Favorites, in.Favorite); i >= 0 {
			p.Favorites = slices.Delete(p.Favorites, i, i+1)
		} else {
			p.Favorites = append(p.Favorites, in.Favorite)
		}
	}
	if in.Assigned != nil {
		if *in.Assigned == "" {
			delete(p.Assignments, in.Agent)
		} else {
			p.Assignments[in.Agent] = *in.Assigned
		}
	}
	if in.Fast != nil {
		p.Fast = *in.Fast
	}
	if in.Deep != nil {
		p.Deep = *in.Deep
	}
	if in.STT != nil {
		p.STT = *in.STT
	}
	if in.Voice != nil {
		p.Voice = *in.Voice
	}
	for k, o := range in.Options {
		if k == "elevenlabs" && o.Model != "" && o.Model != p.Options[k].Model && !slices.Contains(allowed, o.Model) {
			s.mu.Unlock()
			fail(w, 400, "Select a speech version returned by this account.")
			return
		}
		if o.Model == "" {
			o.Model = p.Options[k].Model
		}
		p.Options[k] = o
	}
	if err := p.validate(); err != nil {
		s.mu.Unlock()
		fail(w, 400, err.Error())
		return
	}
	if err := saveJSON(s.dir, "preferences.json", p); err != nil {
		s.mu.Unlock()
		fail(w, 500, "could not save voice preferences")
		return
	}
	s.prefs = p
	s.mu.Unlock()
	s.getSettings(w, r)
}

func (s *Service) putKey(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Provider string  `json:"provider"`
		Key      *string `json:"key"`
	}
	if !decode(w, r, &in) {
		return
	}
	if _, ok := voiceModels[in.Provider]; !ok || in.Provider == "local" || in.Key == nil || len(*in.Key) > 8192 || strings.ContainsAny(*in.Key, "\r\n\x00") {
		fail(w, 400, "provide a supported provider and a valid key")
		return
	}
	if strings.HasPrefix(strings.TrimSpace(*in.Key), "abl_") {
		fail(w, 400, "Choose Refuseless under models for this key.")
		return
	}
	if s.cb.StoreKey == nil || s.cb.StoreKey(in.Provider, strings.TrimSpace(*in.Key)) != nil {
		fail(w, 503, "voice credential store unavailable")
		return
	}
	s.mu.Lock()
	clear(s.previews)
	s.mu.Unlock()
	s.getSettings(w, r)
}
