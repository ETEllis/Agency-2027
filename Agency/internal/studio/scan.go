package studio

import (
	"context"
	"encoding/json"
	"github.com/ETEllis/teamcode/internal/studiovoice"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"
)

type directoryEntry struct {
	id, name, provider, base, env, login string
}

// Fixed destinations only. No service discovery on the LAN, credential
// scraping, model generation or voice synthesis in a first-run inventory.
var providerDirectory = []directoryEntry{
	{"codex", "ChatGPT", "codex", "", "", ""},
	{"ollama", "Ollama", "ollama", "", "", ""},
	{"lmstudio", "LM Studio", "lmstudio", "", "", ""},
	{"mlx", "MLX", "mlx", "", "", ""},
	{"responses", "OpenAI API", "responses", "", "OPENAI_API_KEY", "https://platform.openai.com/api-keys"},
	{"anthropic", "Anthropic", "anthropic", "", "ANTHROPIC_API_KEY", "https://platform.claude.com/settings/keys"},
	{"gemini", "Google Gemini", "gemini", "", "GEMINI_API_KEY", "https://aistudio.google.com/apikey"},
	{"refuseless", "Refuseless", "compatible", "https://api.refuseless.com/v1", "REFUSELESS_API_KEY", "https://refuseless.com/"},
	{"openrouter", "OpenRouter", "openrouter", "", "OPENROUTER_API_KEY", "https://openrouter.ai/settings/keys"},
	{"deepseek", "DeepSeek", "compatible", "https://api.deepseek.com", "DEEPSEEK_API_KEY", "https://platform.deepseek.com/api_keys"},
	{"zai", "Z.ai · GLM", "compatible", "https://api.z.ai/api/paas/v4", "ZAI_API_KEY", "https://z.ai/manage-apikey/apikey-list"},
	{"moonshot", "Moonshot · Kimi", "compatible", "https://api.moonshot.ai/v1", "MOONSHOT_API_KEY", "https://platform.kimi.ai/console/api-keys"},
	{"qwen", "Qwen · International", "compatible", "https://dashscope-intl.aliyuncs.com/compatible-mode/v1", "DASHSCOPE_API_KEY", "https://modelstudio.console.alibabacloud.com/"},
	{"minimax", "MiniMax", "compatible", "https://api.minimax.io/v1", "MINIMAX_API_KEY", "https://platform.minimax.io/user-center/basic-information/interface-key"},
	{"xai", "xAI · Grok", "compatible", "https://api.x.ai/v1", "XAI_API_KEY", "https://console.x.ai/"},
	{"mistral", "Mistral", "compatible", "https://api.mistral.ai/v1", "MISTRAL_API_KEY", "https://console.mistral.ai/api-keys"},
	{"groq", "Groq", "compatible", "https://api.groq.com/openai/v1", "GROQ_API_KEY", "https://console.groq.com/keys"},
	{"together", "Together AI", "compatible", "https://api.together.ai/v1", "TOGETHER_API_KEY", "https://api.together.ai/settings/api-keys"},
	{"fireworks", "Fireworks AI", "compatible", "https://api.fireworks.ai/inference/v1", "FIREWORKS_API_KEY", "https://fireworks.ai/account/api-keys"},
}

type scannedProvider struct {
	Live       bool          `json:"live"`
	ID         string        `json:"id"`
	Name       string        `json:"name"`
	Provider   string        `json:"provider"`
	BaseURL    string        `json:"baseURL"`
	Method     string        `json:"method"`
	Configured bool          `json:"configured"`
	ProfileID  string        `json:"profileID"`
	Models     []modelChoice `json:"models"`
	Detail     string        `json:"detail"`
	LoginURL   string        `json:"loginURL"`
}
type scanResult struct {
	Starter   starterStatus           `json:"starter"`
	Providers []scannedProvider       `json:"providers"`
	Voices    []studiovoice.Inventory `json:"voices"`
	LocalOnly bool                    `json:"localOnly"`
	OnDevice  bool                    `json:"onDevice"`
}

func directoryKey(p Profile) string {
	for _, d := range providerDirectory {
		if d.env != "" && d.provider == p.Provider && p.BaseURL == first(d.base, endpoints[d.provider]) {
			if k := strings.TrimSpace(os.Getenv(d.env)); k != "" {
				return k
			}
			if d.id == "gemini" {
				return strings.TrimSpace(os.Getenv("GOOGLE_API_KEY"))
			}
		}
	}
	return ""
}
func profileChoices(p Profile, choices []modelChoice) []modelChoice {
	for _, v := range choices {
		if v.ID == p.Model {
			return choices
		}
	}
	options, def := providerHint(p.Provider, p.Model)
	return append(choices, cleanChoice(modelChoice{ID: p.Model, Name: p.Model, Efforts: options, Default: def, Context: p.Context, Source: "adapter"}))
}

// Cache a sanitized list only after Codex has reported it. This avoids using
// another application's catalog, which may differ from the actual CLI route.
func (o *Office) accountCatalogPath() string {
	if o.hasChatRegistration() {
		return filepath.Join(o.dir, "chatgpt-models.json")
	}
	return filepath.Join(o.dir, "codex-models.json")
}
func (o *Office) readAccountChoices() []modelChoice {
	f, e := os.Open(o.accountCatalogPath())
	if e != nil {
		return []modelChoice{}
	}
	defer f.Close()
	var record struct {
		At     time.Time
		Models []modelChoice
	}
	if json.NewDecoder(io.LimitReader(f, 256<<10)).Decode(&record) != nil || record.At.IsZero() || time.Since(record.At) > 24*time.Hour {
		return []modelChoice{}
	}
	if len(record.Models) > 500 {
		return []modelChoice{}
	}
	for i := range record.Models {
		record.Models[i] = cleanChoice(record.Models[i])
		record.Models[i].Source = "adapter"
	}
	return record.Models
}
func (o *Office) rememberCatalog(p Profile, items []modelChoice) {
	if p.Provider == "codex" && len(items) > 0 {
		if o.hasChatRegistration() && !o.account().ready() {
			return
		}
		b, err := json.Marshal(struct {
			At     time.Time
			Models []modelChoice
		}{time.Now(), items})
		if err == nil && len(b) < 256<<10 {
			_ = saveNetwork(o.accountCatalogPath(), b)
		}
	}
	for _, item := range items {
		p.Model = item.ID
		o.catalogs.Store(choiceKey(p), item)
	}
}
func (o *Office) scanProviders(ctx context.Context, profiles []Profile, local, onDevice bool) []scannedProvider {
	entries := slices.Clone(providerDirectory)
	known := map[string]bool{}
	for _, d := range entries {
		known[d.provider+"\n"+first(d.base, endpoints[d.provider])] = true
	}
	for _, p := range profiles {
		if p.Provider == "apple" || p.Provider == "starter" || p.Provider == "codex" || known[p.Provider+"\n"+p.BaseURL] || len(entries) >= 48 {
			continue
		}
		known[p.Provider+"\n"+p.BaseURL] = true
		entries = append(entries, directoryEntry{"saved-" + p.ID, p.Name, p.Provider, p.BaseURL, "", ""})
	}
	results := make([]scannedProvider, len(entries))
	var group sync.WaitGroup
	slots := make(chan struct{}, 5)
	for i, entry := range entries {
		group.Add(1)
		go func() {
			defer group.Done()
			base := first(entry.base, endpoints[entry.provider])
			row := scannedProvider{ID: entry.id, Name: entry.name, Provider: entry.provider, BaseURL: base, Method: "api", Models: []modelChoice{}, LoginURL: entry.login}
			p, err := normalizeProfile(Profile{ID: "scan", Provider: entry.provider, Model: "default", Name: entry.name, BaseURL: base})
			if err != nil {
				return
			}
			if onDevice && (p.Local || p.Provider == "codex" && !o.account().ready()) {
				return
			}
			if p.Local {
				row.Method = "local"
			}
			if p.Provider == "codex" {
				row.Method = "chatgpt"
			}
			defer func() { results[i] = row }()
			var saved []Profile
			k := directoryKey(p)
			for _, q := range profiles {
				if q.Provider != p.Provider || q.BaseURL != p.BaseURL {
					continue
				}
				saved = append(saved, q)
				if row.ProfileID == "" {
					row.ProfileID = q.ID
				}
				if candidate := o.modelKey(q); candidate != "" {
					k = candidate
					row.ProfileID = q.ID
					break
				}
			}
			if row.Method == "chatgpt" {
				signed := o.chatStatus(ctx, false)
				row.Configured = signed.SignedIn
				if !signed.Available {
					row.Detail = "Connect an office with Codex to use ChatGPT."
					return
				}
				if !signed.SignedIn {
					row.Detail = "Sign in with ChatGPT."
					return
				}
				if local {
					row.Models = o.readAccountChoices()
					row.Detail = "Signed in. Allow hosted services to check current access."
					return
				}
			}
			if row.Method == "api" {
				row.Configured = k != "" || slices.ContainsFunc(saved, func(q Profile) bool { return q.Ready })
			}
			if row.Method == "api" && (!row.Configured || local) {
				for _, q := range saved {
					if q.Ready {
						row.Models = profileChoices(q, row.Models)
					}
				}
				row.Detail = "Connect with an API key."
				if row.Configured {
					row.Detail = "Connection found. Allow hosted services to load models."
				}
				return
			}
			select {
			case slots <- struct{}{}:
				defer func() { <-slots }()
			case <-ctx.Done():
				return
			}
			if !p.Local && o.localOnly() {
				return
			}
			timeout := 5 * time.Second
			if p.Local {
				timeout = 2600 * time.Millisecond
			}
			part, cancel := context.WithTimeout(ctx, timeout)
			defer cancel()
			list, e := o.modelCatalog(part, p, k, "")
			if e != nil || len(list) == 0 {
				for _, q := range saved {
					if q.Ready {
						row.Models = profileChoices(q, row.Models)
					}
				}
				row.Detail = "No models returned. You can reconnect or enter a model."
				if p.Local && len(row.Models) == 0 {
					row.ID = ""
				}
				return
			}
			row.Live = true
			row.Models = list
			row.Configured = true
			row.Detail = "Choose a model to test."
			o.rememberCatalog(p, list)
		}()
	}
	group.Wait()
	for _, p := range profiles {
		if (p.Provider == "apple" || p.Provider == "starter") && p.Ready && p.Local {
			results = append([]scannedProvider{builtinChoice(p)}, results...)
		}
	}
	return filter(results, func(row scannedProvider) bool { return row.ID != "" })
}
func (o *Office) scanHandler(voice http.Handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		ctx, cancel := context.WithTimeout(r.Context(), 7*time.Second)
		defer cancel()
		o.mu.RLock()
		profiles := slices.Clone(o.d.Profiles)
		local := o.d.LocalOnly
		o.mu.RUnlock()
		var result = scanResult{Starter: o.starterInfo(), LocalOnly: local, OnDevice: (o.vault != nil && !o.headless) || runtime.GOOS == "ios" || runtime.GOOS == "android", Voices: []studiovoice.Inventory{}}
		var group sync.WaitGroup
		if svc, ok := voice.(*studiovoice.Service); ok {
			group.Add(1)
			go func() { defer group.Done(); result.Voices = svc.Inventory(ctx) }()
		}
		result.Providers = o.scanProviders(ctx, profiles, local, result.OnDevice)
		group.Wait()
		if device, ok := o.authorize(bearer(r), false); !ok || !device.Owner {
			fail(w, 403, denied.Error())
			return
		}
		if o.localOnly() != local {
			fail(w, 409, "Connections changed. Refresh the list.")
			return
		}
		jsonOut(w, 200, result)
	}
}
