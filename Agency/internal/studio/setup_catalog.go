package studio

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"slices"
	"strings"
	"time"
)

type modelChoice struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Efforts []string `json:"efforts"`
	Default string   `json:"defaultEffort"`
	Context int      `json:"context"`
	Source  string   `json:"source"`
}

type catalogQuery struct {
	Provider string `json:"provider"`
	Base     string `json:"baseURL"`
	Profile  string `json:"profileID"`
	Key      string `json:"key"`
	Model    string `json:"model"`
}

func (o *Office) setupCatalog(w http.ResponseWriter, r *http.Request) {
	var input catalogQuery
	if err := decodeBody(w, r, &input); err != nil {
		fail(w, 400, err.Error())
		return
	}
	if len(input.Model) > 512 || len(input.Base) > 4096 || len(input.Key) > 8192 || strings.ContainsAny(input.Key, "\x00\r\n") {
		fail(w, 400, "Check the provider and key.")
		return
	}
	if input.Provider == "codex" && (input.Base != "" || input.Key != "") {
		fail(w, 400, "ChatGPT uses your Codex sign-in.")
		return
	}
	var saved *Profile
	if input.Profile != "" {
		o.mu.RLock()
		if p := o.d.profile(input.Profile); p != nil {
			copy := *p
			saved = &copy
		}
		o.mu.RUnlock()
		if saved == nil || saved.Provider != input.Provider {
			fail(w, 404, "Choose a saved connection.")
			return
		}
		if input.Base == "" {
			input.Base = saved.BaseURL
		}
	}
	p, err := normalizeProfile(Profile{Provider: input.Provider, BaseURL: strings.TrimSpace(input.Base), Model: first(input.Model, "default"), ID: first(input.Profile, "setup"), Name: "Model catalog"})
	if err != nil {
		fail(w, 400, err.Error())
		return
	}
	if saved != nil && saved.BaseURL != p.BaseURL {
		fail(w, 400, "Your saved key belongs to another address.")
		return
	}
	if o.localOnly() && !p.Local {
		fail(w, 403, "Allow hosted connections first, or choose a local model.")
		return
	}
	key := strings.TrimSpace(input.Key)
	if key == "" {
		if saved != nil {
			key = o.modelKey(*saved)
		} else if p.BaseURL == endpoints[p.Provider] {
			key = o.modelKey(p)
		} else {
			key = directoryKey(p)
		}
	}
	ctx, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	list, err := o.modelCatalog(ctx, p, key, input.Model)
	if _, ok := o.authorize(bearer(r), false); !ok {
		fail(w, 401, denied.Error())
		return
	}
	if o.localOnly() && !p.Local {
		fail(w, 403, denied.Error())
		return
	}
	if err != nil {
		message := "Couldn’t read that provider’s models. Check the address, credentials and service availability."
		var public catalogProblem
		if errors.As(err, &public) {
			message = string(public)
		}
		fail(w, 502, message)
		return
	}
	// Only non-secret, bounded metadata. The catalog is an advisory cache;
	// authentication and a data-free inference test remain separate gates.
	if p.Provider != "codex" || input.Model == "" {
		o.rememberCatalog(p, list)
	}
	jsonOut(w, 200, payload{"provider": p.Provider, "models": list})
}

type catalogProblem string

func (s catalogProblem) Error() string { return string(s) }
func choiceKey(p Profile) string       { return p.Provider + "\n" + p.BaseURL + "\n" + p.Model }
func (o *Office) lookupChoice(p Profile) (modelChoice, bool) {
	x, ok := o.catalogs.Load(choiceKey(p))
	if !ok {
		return modelChoice{}, false
	}
	return x.(modelChoice), true
}
func supportedLevels(fields []any) []string {
	var out = []string{}
	for _, item := range fields {
		if m, ok := item.(map[string]any); ok {
			item = m["effort"]
		}
		var name string
		switch v := item.(type) {
		case bool:
			if v {
				name = "high"
			} else {
				name = "none"
			}
		case string:
			name = strings.ToLower(v)
		}
		if slices.Contains(scale, name) && !slices.Contains(out, name) {
			out = append(out, name)
		}
	}
	return out
}
func providerHint(provider, id string) ([]string, string) {
	name := strings.ToLower(id)
	has := func(prefix string) bool { return name == prefix || strings.HasPrefix(name, prefix+"-") }
	switch provider {
	case "openai", "responses":
		switch {
		case strings.Contains(name, "-chat"), strings.Contains(name, "-audio"), strings.Contains(name, "-realtime"), strings.Contains(name, "-image"), strings.HasSuffix(name, "-pro"):
			return nil, ""
		case has("gpt-6.3-astra"):
			return []string{"low", "medium", "high", "xhigh", "max"}, ""
		case has("gpt-5.6"):
			return []string{"none", "low", "medium", "high", "xhigh", "max"}, ""
		case has("gpt-5.5"):
			return []string{"none", "low", "medium", "high", "xhigh"}, "medium"
		case has("gpt-5.4"), has("gpt-5.2"):
			return []string{"none", "low", "medium", "high", "xhigh"}, "none"
		case has("gpt-5.1"):
			return []string{"none", "low", "medium", "high"}, "none"
		case has("gpt-5"):
			return []string{"minimal", "low", "medium", "high"}, "medium"
		case has("o3"), has("o4-mini"):
			return []string{"low", "medium", "high"}, "medium"
		}
	case "ollama":
		if strings.Contains(name, "gpt-oss") {
			return []string{"low", "medium", "high"}, ""
		}
		if strings.Contains(name, "qwen3") {
			return []string{"none", "high"}, "none"
		}
	case "gemini":
		// Use a narrow model match. Image, speech and other specializations
		// can expose a different set from their text-model relatives.
		switch name {
		case "gemini-4-neon", "gemini-4-hydrogen":
			return []string{"low", "medium", "high", "xhigh"}, "high"
		case "gemini-helium":
			return []string{"minimal", "low", "medium", "high", "xhigh"}, "high"
		case "gemini-4-carbon", "gemini-3.8-flash":
			return []string{"low", "medium", "high"}, "medium"
		case "gemini-3.6-flash":
			return []string{"minimal", "low", "medium", "high"}, "medium"
		case "gemini-3.1-flash-lite", "gemini-3.5-flash-lite":
			return []string{"minimal", "low", "medium", "high"}, "minimal"
		case "gemini-3.1-pro", "gemini-3.1-pro-preview":
			return []string{"low", "medium", "high"}, "high"
		case "gemini-3-flash", "gemini-3-flash-preview":
			return []string{"minimal", "low", "medium", "high"}, "high"
		case "gemini-3-pro-preview":
			return []string{"low", "high"}, "high"
		}
	case "anthropic":
		switch {
		case has("claude-opus-4-6"), has("claude-sonnet-4-6"):
			return []string{"low", "medium", "high", "max"}, "high"
		case has("claude-opus-4-7"), has("claude-opus-4-8"), has("claude-opus-5"), has("claude-sonnet-5"), has("claude-fable-5"):
			return []string{"low", "medium", "high", "xhigh", "max"}, ""
		}
	}
	return nil, ""
}
func cleanChoice(item modelChoice) modelChoice {
	if item.Name == "" || len(item.Name) > 256 || strings.ContainsAny(item.Name, "\r\n\x00") {
		item.Name = item.ID
	}
	if item.Context < 0 || item.Context > 4000000 {
		item.Context = 0
	}
	if item.Efforts == nil {
		item.Efforts = []string{}
	}
	if !slices.Contains(item.Efforts, item.Default) {
		item.Default = ""
	}
	if item.Source == "" {
		item.Source = "unknown"
	}
	return item
}

type providerModel struct {
	ID              string   `json:"id"`
	Name            string   `json:"name"`
	Display         string   `json:"display_name"`
	Label           string   `json:"displayName"`
	Context         int      `json:"context_length"`
	Window          int      `json:"context_window"`
	Input           int      `json:"inputTokenLimit"`
	Methods         []string `json:"supportedGenerationMethods"`
	Levels          []any    `json:"supported_reasoning_levels"`
	Alternate       []any    `json:"reasoning_efforts"`
	Default         string   `json:"default_reasoning_level"`
	ReportedDefault string   `json:"reasoning_default"`
	Parameters      []string `json:"supported_parameters"`
}

func (m providerModel) choice(provider string) modelChoice {
	id := strings.TrimPrefix(first(m.ID, m.Name), "models/")
	name := first(m.Display, m.Label, m.Name)
	if provider == "ollama" || provider == "gemini" && name == m.Name {
		name = id
	}
	item := modelChoice{ID: id, Name: name, Context: max(m.Context, m.Window, m.Input)}
	values := m.Levels
	if values == nil {
		values = m.Alternate
	}
	if values != nil {
		item.Efforts = supportedLevels(values)
		item.Default = first(m.Default, m.ReportedDefault)
		item.Source = "provider"
	} else if provider == "openrouter" && slices.Contains(m.Parameters, "reasoning") {
		item.Efforts = []string{"none", "minimal", "low", "medium", "high", "xhigh"}
		item.Source = "adapter"
	} else if levels, def := providerHint(provider, id); levels != nil {
		item.Efforts = levels
		item.Default = def
		item.Source = "adapter"
	}
	return cleanChoice(item)
}

func ollamaChoice(ctx context.Context, p Profile, key string, choice modelChoice) (modelChoice, error) {
	resp, err := request(ctx, p, key, "/api/show", payload{"model": choice.ID})
	if err != nil {
		return choice, err
	}
	defer resp.Body.Close()
	var m struct {
		Thinking struct {
			Values  []any `json:"values"`
			Default any   `json:"default"`
		} `json:"thinking"`
		Capabilities []string       `json:"capabilities"`
		Context      int            `json:"serving_context_length"`
		Info         map[string]any `json:"model_info"`
	}
	if err = json.NewDecoder(io.LimitReader(resp.Body, 12<<20)).Decode(&m); err != nil {
		return choice, err
	}
	choice.Context = m.Context
	if choice.Context == 0 {
		for k, v := range m.Info {
			if n, ok := v.(float64); ok && strings.HasSuffix(k, ".context_length") {
				choice.Context = int(n)
				break
			}
		}
	}
	if m.Thinking.Values != nil {
		choice.Source = "model"
		choice.Efforts = supportedLevels(m.Thinking.Values)
		if levels := supportedLevels([]any{m.Thinking.Default}); len(levels) > 0 {
			choice.Default = levels[0]
		}
	} else if m.Capabilities != nil && !slices.Contains(m.Capabilities, "thinking") {
		choice.Efforts = []string{}
		choice.Default = ""
		choice.Source = "model"
	} else if slices.Contains(m.Capabilities, "thinking") && len(choice.Efforts) == 0 {
		choice.Efforts = []string{"none", "high"}
		choice.Source = "adapter"
	}
	return cleanChoice(choice), nil
}
func (o *Office) modelCatalog(ctx context.Context, p Profile, key, selected string) ([]modelChoice, error) {
	if p.Provider == "codex" && o.hasChatRegistration() {
		if !o.account().ready() {
			return nil, catalogProblem("Reconnect the ChatGPT account linked to this office.")
		}
		return o.chatCatalog(ctx, selected)
	}
	return catalog(ctx, p, key, selected)
}

func catalog(ctx context.Context, p Profile, key, selected string) ([]modelChoice, error) {
	out := []modelChoice{}
	if p.Provider == "codex" {
		models, err := cliModels(ctx)
		if err != nil {
			return nil, catalogProblem("Finish ChatGPT sign-in, then refresh the models for this account.")
		}
		for _, m := range models {
			if selected != "" && selected != m.Slug {
				continue
			}
			levels := []any{}
			for _, level := range m.Levels {
				levels = append(levels, level.Effort)
			}
			out = append(out, cleanChoice(modelChoice{ID: m.Slug, Name: m.Display, Context: m.Context, Efforts: supportedLevels(levels), Default: m.Default, Source: "provider"}))
		}
		return out, nil
	}
	path := "/models"
	if p.Provider == "ollama" {
		path = "/api/tags"
	}
	resp, err := request(ctx, p, key, path, nil)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	var wire struct {
		Data   []providerModel `json:"data"`
		Models []providerModel `json:"models"`
	}
	if err = json.NewDecoder(io.LimitReader(resp.Body, 12<<20)).Decode(&wire); err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	for _, model := range append(wire.Data, wire.Models...) {
		item := model.choice(p.Provider)
		if key != "" && (strings.Contains(item.ID, key) || strings.Contains(item.Name, key)) {
			return nil, catalogProblem("The provider returned an invalid catalog.")
		}
		if item.ID == "" || seen[item.ID] || len(item.ID) > 512 || strings.HasPrefix(item.ID, "-") || strings.ContainsAny(item.ID, "\r\n\x00") || selected != "" && selected != item.ID {
			continue
		}
		if p.Local && (isCloudModel(item.ID) || strings.Contains(strings.ToLower(item.ID), "embed")) {
			continue
		}
		if p.Provider == "gemini" && len(model.Methods) > 0 && !slices.Contains(model.Methods, "generateContent") {
			continue
		}
		if p.Provider == "ollama" && (selected != "" || len(out) < 8) {
			details, e := ollamaChoice(ctx, p, key, item)
			if e == nil {
				item = details
			}
		}
		seen[item.ID] = true
		out = append(out, item)
		if len(out) >= 4096 {
			break
		}
	}
	return out, nil
}
