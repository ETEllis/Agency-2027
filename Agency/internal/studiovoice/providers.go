package studiovoice

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

var origins = map[string]string{
	"elevenlabs": "https://api.elevenlabs.io",
	"fish":       "https://api.fish.audio",
	"openai":     "https://api.openai.com",
}

type failure struct {
	code    int
	message string
}

func (f failure) Error() string { return f.message }
func failed(w http.ResponseWriter, err error) {
	var f failure
	if errors.As(err, &f) {
		fail(w, f.code, f.message)
		return
	}
	fail(w, 502, "voice service unavailable")
}

func (s *Service) headers(ctx context.Context, provider string) (http.Header, error) {
	if origins[provider] == "" {
		return nil, failure{400, "unknown speech provider"}
	}
	if s.localOnly(ctx) {
		return nil, failure{403, "local-only policy forbids hosted voice"}
	}
	k := s.key(provider)
	if k == "" {
		return nil, failure{409, "connect this voice provider first"}
	}
	h := http.Header{}
	if provider == "elevenlabs" {
		h.Set("xi-api-key", k)
	} else {
		h.Set("Authorization", "Bearer "+k)
	}
	return h, nil
}

// Only service-selected origins and methods are allowed. Do not pass upstream
// error payloads, signed preview URLs, redirect credentials or raw key material
// to a paired device.
func (s *Service) request(ctx context.Context, provider, method, path, contentType, model string, body io.Reader) (*http.Response, error) {
	h, err := s.headers(ctx, provider)
	if err != nil {
		return nil, err
	}
	if contentType != "" {
		h.Set("Content-Type", contentType)
	}
	if provider == "fish" && model != "" {
		h.Set("model", model)
	}
	req, err := http.NewRequestWithContext(ctx, method, origins[provider]+path, body)
	if err != nil {
		return nil, err
	}
	req.Header = h
	resp, err := s.client.Do(req)
	if err != nil {
		return nil, failure{502, "voice provider connection failed"}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		resp.Body.Close()
		code := 502
		if resp.StatusCode == 429 {
			code = 429
		}
		return nil, failure{code, fmt.Sprintf("%s rejected voice request (HTTP %d)", provider, resp.StatusCode)}
	}
	return resp, nil
}

func retrieve[T any](resp *http.Response, limit int64) (T, error) {
	defer resp.Body.Close()
	var value T
	b, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil || int64(len(b)) > limit || json.Unmarshal(b, &value) != nil {
		return value, errors.New("invalid voice data")
	}
	return value, nil
}

type Voice struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Provider    string `json:"provider"`
	Language    string `json:"language"`
	Description string `json:"description"`
	Preview     bool   `json:"preview"`
}

type library struct {
	Voices []Voice `json:"voices"`
	Next   string  `json:"next"`
}

func (s *Service) listVoices(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	provider := q.Get("provider")
	if provider != "local" && s.deviceRestricted(r.Context()) {
		fail(w, 403, "this device can only use local voices")
		return
	}
	query := strings.TrimSpace(q.Get("q"))
	cursor := q.Get("cursor")
	if len(query) > 300 || len(cursor) > 2048 {
		fail(w, 400, "voice search too long")
		return
	}
	var result library
	var err error
	switch provider {
	case "local":
		result.Voices = s.localVoices(r.Context())
	case "elevenlabs":
		result, err = s.elevenVoices(r.Context(), query, cursor)
	case "fish":
		result, err = s.fishVoices(r.Context(), query, cursor, q.Get("public") == "true")
	case "openai":
		for _, v := range realtimeVoices {
			result.Voices = append(result.Voices, Voice{ID: "openai:" + v, Name: v, Provider: "openai", Description: "OpenAI Realtime voice"})
		}
	default:
		fail(w, 400, "choose a voice provider")
		return
	}
	if err != nil {
		failed(w, err)
		return
	}
	if query != "" && (provider == "local" || provider == "openai") {
		result.Voices = slices.DeleteFunc(result.Voices, func(v Voice) bool {
			return !strings.Contains(strings.ToLower(v.Name+" "+v.Language+" "+v.Description), strings.ToLower(query))
		})
	}
	if result.Voices == nil {
		result.Voices = []Voice{}
	}
	write(w, 200, result)
}

func safePreview(provider, raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || len(raw) > 4096 || u.Scheme != "https" || u.User != nil || u.Port() != "" || u.Hostname() == "" {
		return false
	}
	host := strings.ToLower(u.Hostname())
	if provider == "fish" {
		return host == "platform.r2.fish.audio" || host == "cdn.fish.audio"
	}
	if provider == "elevenlabs" {
		return host == "storage.googleapis.com" && strings.HasPrefix(u.Path, "/eleven-public-prod/") ||
			host == "cdn.elevenlabs.io" || host == "storage.elevenlabs.io"
	}
	return false
}

func (s *Service) cachePreview(v *Voice, raw string) {
	if !safePreview(v.Provider, raw) {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.previews) >= 2048 {
		clear(s.previews)
	}
	s.previews[v.ID] = raw
	v.Preview = true
}

func (s *Service) elevenVoices(ctx context.Context, q, cursor string) (library, error) {
	params := url.Values{"page_size": {"40"}}
	if q != "" {
		params.Set("search", q)
	}
	if cursor != "" {
		params.Set("next_page_token", cursor)
	}
	resp, err := s.request(ctx, "elevenlabs", "GET", "/v2/voices?"+params.Encode(), "", "", nil)
	if err != nil {
		return library{}, err
	}
	items, err := retrieve[struct {
		HasMore bool   `json:"has_more"`
		Next    string `json:"next_page_token"`
		Voices  []struct {
			ID                string `json:"voice_id"`
			Name, Description string
			Labels            map[string]string
			Preview           string `json:"preview_url"`
		}
	}](resp, 8<<20)
	var out library
	if err != nil {
		return out, err
	}
	if key := s.key("elevenlabs"); key != "" {
		if strings.Contains(items.Next, key) {
			return library{}, failure{502, "Invalid page returned by the voice provider."}
		}
		for _, row := range items.Voices {
			if strings.Contains(row.ID, key) || strings.Contains(row.Name, key) || strings.Contains(row.Description, key) || strings.Contains(row.Labels["language"], key) || strings.Contains(row.Preview, key) {
				return library{}, failure{502, "Invalid voice returned by the provider."}
			}
		}
	}
	if items.HasMore {
		out.Next = items.Next
	}
	for _, i := range items.Voices {
		if !ident.MatchString(i.ID) {
			continue
		}
		v := Voice{ID: "elevenlabs:" + i.ID, Provider: "elevenlabs", Name: i.Name, Language: i.Labels["language"], Description: clip(i.Description, 500)}
		s.cachePreview(&v, i.Preview)
		out.Voices = append(out.Voices, v)
	}
	return out, nil
}

func (s *Service) fishVoices(ctx context.Context, q, cursor string, public bool) (library, error) {
	page := 1
	if cursor != "" {
		i, err := strconv.Atoi(cursor)
		if err != nil || i < 1 || i > 10000 {
			return library{}, failure{400, "invalid Fish voice cursor"}
		}
		page = i
	}
	const size = 40
	params := url.Values{"page_size": {strconv.Itoa(size)}, "page": {strconv.Itoa(page)}}
	if q != "" {
		params.Set("title", q)
	}
	if !public {
		params.Set("self", "true")
	}
	resp, err := s.request(ctx, "fish", "GET", "/model?"+params.Encode(), "", "", nil)
	if err != nil {
		return library{}, err
	}
	result, err := retrieve[struct {
		Total int
		Items []struct {
			ID                 string `json:"_id"`
			Title, Description string
			Languages          []string
			Samples            []struct{ Audio string }
		}
	}](resp, 8<<20)
	var out library
	if err != nil {
		return out, err
	}
	if key := s.key("fish"); key != "" {
		for _, row := range result.Items {
			if strings.Contains(row.ID, key) || strings.Contains(row.Title, key) || strings.Contains(row.Description, key) || strings.Contains(strings.Join(row.Languages, " "), key) || len(row.Samples) > 0 && strings.Contains(row.Samples[0].Audio, key) {
				return library{}, failure{502, "Invalid voice returned by the provider."}
			}
		}
	}
	if result.Total > page*size {
		out.Next = strconv.Itoa(page + 1)
	}
	for _, i := range result.Items {
		if !ident.MatchString(i.ID) {
			continue
		}
		v := Voice{ID: "fish:" + i.ID, Provider: "fish", Name: i.Title, Language: strings.Join(i.Languages, ", "), Description: clip(i.Description, 500)}
		if len(i.Samples) > 0 {
			s.cachePreview(&v, i.Samples[0].Audio)
		}
		out.Voices = append(out.Voices, v)
	}
	return out, nil
}

type candidate struct {
	ID    string `json:"id"`
	Audio string `json:"audio"`
	Type  string `json:"type"`
}

func (s *Service) design(w http.ResponseWriter, r *http.Request) {
	var in struct{ Provider, Description, Text, Model string }
	if !decode(w, r, &in) {
		return
	}
	if !acquire(w, s.speechSlots) {
		return
	}
	defer func() { <-s.speechSlots }()
	in.Description = strings.TrimSpace(in.Description)
	in.Text = strings.TrimSpace(in.Text)
	n, m := utf8.RuneCountInString(in.Description), utf8.RuneCountInString(in.Text)
	var path string
	params := map[string]any{}
	switch in.Provider {
	case "elevenlabs":
		if in.Model == "" {
			in.Model = "eleven_ttv_v4"
		}
		if !slices.Contains([]string{"eleven_ttv_v4", "eleven_ttv_v3", "eleven_multilingual_ttv_v2"}, in.Model) || n < 20 || n > 1000 || (m != 0 && (m < 100 || m > 1000)) {
			fail(w, 400, "ElevenLabs design needs a supported model, 20–1000 character description and optional 100–1000 character script")
			return
		}
		params["voice_description"] = in.Description
		params["model_id"] = in.Model
		if m == 0 {
			params["auto_generate_text"] = true
		} else {
			params["text"] = in.Text
		}
		path = "/v1/text-to-voice/design"
	case "fish":
		if in.Model == "" {
			in.Model = "voice-design-1"
		}
		if in.Model != "voice-design-1" || n < 1 || n > 1000 || m > 150 {
			fail(w, 400, "Fish design needs voice-design-1, a description and up to 150 script characters")
			return
		}
		params["instruction"] = in.Description
		params["n"] = 2
		if m > 0 {
			params["reference_text"] = in.Text
		}
		path = "/v1/voice-design"
	default:
		fail(w, 400, "unsupported voice design provider")
		return
	}
	b, err := json.Marshal(params)
	if err != nil {
		fail(w, 400, "invalid design")
		return
	}
	resp, err := s.request(r.Context(), in.Provider, "POST", path, "application/json", in.Model, bytes.NewReader(b))
	if err != nil {
		failed(w, err)
		return
	}
	data, err := retrieve[struct {
		Candidates []struct {
			ID    string
			Audio string `json:"audio_base64"`
		}
		Previews []struct {
			ID    string `json:"generated_voice_id"`
			Audio string `json:"audio_base_64"`
		}
	}](resp, 24<<20)
	if err != nil {
		failed(w, err)
		return
	}
	out := []candidate{}
	for _, v := range data.Candidates {
		out = append(out, candidate{v.ID, v.Audio, "audio/wav"})
	}
	for _, v := range data.Previews {
		out = append(out, candidate{v.ID, v.Audio, "audio/mpeg"})
	}
	for _, v := range out {
		if _, err = base64.StdEncoding.DecodeString(v.Audio); err != nil || v.Audio == "" {
			fail(w, 502, "invalid voice design preview")
			return
		}
	}
	if len(out) == 0 {
		fail(w, 502, "no design audio was returned")
		return
	}
	write(w, 200, map[string]any{"previews": out})
}
