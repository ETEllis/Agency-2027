package studiovoice

import (
	"context"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"
)

// Inventory is a private list of voices, never a provider credential. An
// imported library is useful for picking a voice before enabling synthesis.
type Inventory struct {
	ID         string   `json:"id"`
	Name       string   `json:"name"`
	Models     []string `json:"models"`
	Configured bool     `json:"configured"`
	Ready      bool     `json:"ready"`
	Voices     []Voice  `json:"voices"`
	Source     string   `json:"source"`
	Detail     string   `json:"detail"`
	LoginURL   string   `json:"loginURL"`
}

func (s *Service) importedVoices(provider string) []Voice {
	path := filepath.Join(s.dir, "catalog", provider+".json")
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Size() > 2<<20 {
		return nil
	}
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	var list library
	if json.NewDecoder(io.LimitReader(f, 2<<20)).Decode(&list) != nil {
		return nil
	}
	var out []Voice
	ids := map[string]bool{}
	for _, row := range list.Voices {
		if len(out) >= 500 || ids[row.ID] || !strings.HasPrefix(row.ID, provider+":") || !validVoiceID(row.ID) || strings.TrimSpace(row.Name) == "" {
			continue
		}
		ids[row.ID] = true
		out = append(out, Voice{ID: row.ID, Name: clip(row.Name, 140), Provider: provider, Language: clip(row.Language, 64), Description: "Saved voice name. Connect to check availability."})
	}
	return out
}

func (s *Service) Inventory(ctx context.Context) []Inventory {
	if s.deviceRestricted(ctx) {
		return []Inventory{}
	}
	sources := []Inventory{
		{ID: "local", Name: "Office voices", Source: "device"},
		{ID: "elevenlabs", Name: "ElevenLabs", LoginURL: "https://elevenlabs.io/app/developers/api-keys"},
		{ID: "fish", Name: "Fish Audio", LoginURL: "https://fish.audio/app/api-keys/"},
		{ID: "openai", Name: "OpenAI voice", LoginURL: "https://platform.openai.com/api-keys"},
	}
	var group sync.WaitGroup
	for i := range sources {
		x := &sources[i]
		group.Add(1)
		go func() {
			defer group.Done()
			x.Models = voiceModels[x.ID]
			x.Voices = []Voice{}
			if x.ID == "local" {
				x.Voices = s.localVoices(ctx)
				x.Configured = len(x.Voices) > 0
				x.Ready = x.Configured
				if x.Ready {
					x.Detail = "Available on this device."
				} else {
					x.Detail = "Use the voices installed on your device."
				}
				return
			}
			x.Configured = s.key(x.ID) != ""
			x.Source = "provider"
			x.Detail = "Connect to see the voices in this account."
			if local := s.importedVoices(x.ID); len(local) > 0 {
				x.Source = "library"
				x.Voices = local
				x.Detail = "Saved voice names. Connect to enable playback."
			}
			if x.ID == "openai" {
				for _, id := range realtimeVoices {
					x.Voices = append(x.Voices, Voice{ID: "openai:" + id, Provider: x.ID, Name: strings.ToUpper(id[:1]) + id[1:], Description: "OpenAI Realtime voice"})
				}
				x.Detail = "OpenAI voice uses an API key separate from ChatGPT."
			}
			if !x.Configured {
				return
			}
			if s.localOnly(ctx) {
				x.Detail = "Connection found. Allow hosted services to load live voices."
				return
			}
			if x.ID == "openai" {
				x.Ready = true
				x.Detail = "Configured. Preview uses your API account."
				return
			}
			cursor := ""
			found := []Voice{}
			seen := map[string]bool{}
			cursors := map[string]bool{}
			for page := 0; page < 256; page++ {
				if ctx.Err() != nil || s.localOnly(ctx) || s.cb.Authorized != nil && !s.cb.Authorized(ctx) {
					return
				}
				var batch library
				var err error
				if x.ID == "elevenlabs" {
					batch, err = s.elevenVoices(ctx, "", cursor)
				} else {
					batch, err = s.fishVoices(ctx, "", cursor, false)
				}
				if err != nil {
					x.Detail = "Saved connection needs attention. Check the key or try again."
					return
				}
				for _, voice := range batch.Voices {
					if !seen[voice.ID] {
						found = append(found, voice)
						seen[voice.ID] = true
					}
				}
				if batch.Next == "" {
					break
				}
				if cursors[batch.Next] || len(batch.Next) > 2048 || page == 255 {
					x.Detail = "This service returned a partial library. Refresh or search to see more."
					x.Voices = found
					return
				}
				cursors[batch.Next] = true
				cursor = batch.Next
			}
			x.Voices = found
			x.Source = "provider"
			x.Ready = true
			x.Detail = "Connected voice library."
			if x.ID == "elevenlabs" {
				x.Models, x.Detail = s.readVersions(ctx, s, x.ID, s.key(x.ID))
			}
		}()
	}
	group.Wait()
	return sources
}
