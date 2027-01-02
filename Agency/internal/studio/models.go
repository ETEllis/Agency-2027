package studio

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"time"

	"github.com/ETEllis/teamcode/internal/agency"
	"github.com/zalando/go-keyring"
)

var endpoints = map[string]string{
	"ollama": "http://127.0.0.1:11434", "lmstudio": "http://127.0.0.1:1234/v1", "mlx": "http://127.0.0.1:8080/v1",
	"openai": "https://api.openai.com/v1", "responses": "https://api.openai.com/v1", "anthropic": "https://api.anthropic.com/v1",
	"gemini": "https://generativelanguage.googleapis.com/v1beta", "openrouter": "https://openrouter.ai/api/v1", "compatible": "", "codex": "",
}
var providerClient = &http.Client{Timeout: 4 * time.Minute, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

func localAddr(host string) bool {
	return strings.EqualFold(host, "localhost") || net.ParseIP(host).IsLoopback()
}

func normalizeProfile(p Profile) (Profile, error) {
	def, ok := endpoints[p.Provider]
	if !ok {
		return p, errors.New("unknown provider")
	}
	p.ID = first(p.ID, slug(p.Name), newID())
	p.Name = first(p.Name, p.Model, p.Provider)
	if !validID.MatchString(p.ID) || strings.TrimSpace(p.Model) == "" || strings.HasPrefix(p.Model, "-") || strings.ContainsAny(p.Model, "\x00\r\n") {
		return p, errors.New("invalid profile id or model name")
	}
	p.BaseURL = strings.TrimRight(first(p.BaseURL, def), "/")
	p.Local = false
	p.BrowserLogin = false
	if p.Provider != "codex" {
		u, err := url.Parse(p.BaseURL)
		if err != nil || u.Hostname() == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
			return p, errors.New("enter a provider URL without credentials or query parameters")
		}
		loop := localAddr(u.Hostname())
		if u.Scheme != "https" && !(loop && u.Scheme == "http") {
			return p, errors.New("non-loopback providers require HTTPS")
		}
		// A loopback Ollama proxy may still be pointing to a cloud model.
		p.Local = loop && !isCloudModel(p.Model)
	} else {
		p.BaseURL = ""
	}
	if p.Context > 4000000 || p.Context < 0 || p.InputPrice < 0 || p.OutputPrice < 0 || p.Concurrency < 0 || p.Concurrency > 32 {
		return p, errors.New("invalid context, rate or concurrency")
	}
	if p.Concurrency == 0 {
		p.Concurrency = 1
	}
	if p.Context == 0 {
		p.Context = 8192
	}
	if p.MaxOutput < 0 || p.MaxOutput > min(32768, p.Context) {
		return p, errors.New("output limit must fit within model context and be at most 32,768 tokens")
	}
	p.EffectiveEffort = effort(p, nil)
	return p, nil
}
func isCloudModel(model string) bool {
	m := strings.ToLower(model)
	return strings.Contains(m, ":cloud") || strings.Contains(m, "-cloud") || strings.Contains(m, "@cloud")
}
func defaultProfiles() []Profile {
	if runtime.GOOS == "js" {
		return []Profile{}
	}
	p, _ := normalizeProfile(Profile{ID: "local", Name: "Ollama · Local", Provider: "ollama", Model: first(os.Getenv("AGENCY_LOCAL_MODEL"), "qwen3.5:2b"), Context: 8192})
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	if available, err := discover(ctx, p, ""); err == nil {
		if !slices.Contains(available, p.Model) && os.Getenv("AGENCY_LOCAL_MODEL") == "" && len(available) > 0 {
			p.Model = available[0]
		}
		p.Ready = slices.Contains(available, p.Model)
	}
	return []Profile{p}
}

var scale = []string{"off", "none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra", "persistent"}

// Stay at or below the selected effort, even if the nearest higher tier is closer.
func effort(p Profile, options []string) string {
	if p.Effort == "" || p.Effort == "inherit" || p.Effort == "auto" {
		return "default"
	}
	if options == nil {
		if choices, _ := providerHint(p.Provider, p.Model); len(choices) > 0 {
			return effort(p, choices)
		}
		switch p.Provider {
		case "responses", "codex", "openai", "openrouter":
			options = []string{"low", "medium", "high"}
		case "ollama":
			if strings.Contains(p.Model, "gpt-oss") {
				options = []string{"low", "medium", "high"}
			} else if strings.Contains(p.Model, "qwen3") {
				options = []string{"none", "high"}
			}
		}
	}
	for i := slices.Index(scale, p.Effort); i >= 0; i-- {
		if slices.Contains(options, scale[i]) {
			return scale[i]
		}
	}
	return "unsupported"
}
func (o *Office) secretName(name string) string {
	return "agency.studio." + digest([]byte(o.dir))[:16] + "." + name
}
func (o *Office) secret(name string) string {
	if k, ok := o.secrets.Load(name); ok {
		return k.(string)
	}
	if !validID.MatchString(name) {
		return ""
	}
	var k string
	var err error
	if o.vault != nil {
		k, err = o.vault.get(name)
	} else {
		k, err = keyring.Get(o.secretName(name), "provider")
	}
	if err == nil || errors.Is(err, keyring.ErrNotFound) {
		o.secrets.Store(name, k)
	}
	return k
}
func (o *Office) saveKey(name, value string) error {
	if !validID.MatchString(name) || strings.ContainsAny(value, "\r\n\x00") {
		return errors.New("invalid credential")
	}
	var err error
	if o.vault != nil {
		err = o.vault.set(name, value)
	} else if value == "" {
		err = keyring.Delete(o.secretName(name), "provider")
	} else {
		err = keyring.Set(o.secretName(name), "provider", value)
	}
	if err != nil && !errors.Is(err, keyring.ErrNotFound) {
		return errors.New("credential store unavailable. Unlock the platform keyring or configure an environment credential on the host")
	}
	o.secrets.Store(name, value)
	return nil
}
func profileKey(p Profile) string {
	return "p-" + digest([]byte(p.ID + "\n" + p.Provider + "\n" + p.BaseURL))[:32]
}
func (o *Office) modelKey(p Profile) string {
	if p.Provider == "codex" || p.Provider == "apple" || p.Provider == "starter" {
		return ""
	}
	if key := o.secret(profileKey(p)); key != "" {
		return key
	}
	// A profile ID is editable and can be reused across providers. Require
	// the explicit provider and canonical origin before using a host override.
	envPrefix := "AGENCY_PROFILE_" + strings.ToUpper(strings.ReplaceAll(p.ID, "-", "_"))
	if os.Getenv(envPrefix+"_PROVIDER") == p.Provider && os.Getenv(envPrefix+"_BASE_URL") == p.BaseURL && p.BaseURL != "" {
		if key := strings.TrimSpace(os.Getenv(envPrefix + "_KEY")); key != "" {
			return key
		}
	}
	if p.BaseURL == endpoints[p.Provider] {
		if env, ok := map[string]string{"openai": "OPENAI_API_KEY", "responses": "OPENAI_API_KEY", "anthropic": "ANTHROPIC_API_KEY", "gemini": "GEMINI_API_KEY", "openrouter": "OPENROUTER_API_KEY"}[p.Provider]; ok {
			if key := os.Getenv(env); key != "" {
				return key
			}
		}
	}
	return directoryKey(p)
}

type payload = map[string]any

// A distinctive provider key must never go to the previously selected
// service after a paste. Ambiguous key formats require a chosen provider.
func providerKeyMatches(p Profile, key string) bool {
	if strings.HasPrefix(strings.TrimSpace(key), "abl_") {
		return p.Provider == "compatible" && p.BaseURL == "https://api.refuseless.com/v1"
	}
	return true
}
func request(ctx context.Context, p Profile, key, path string, body any) (*http.Response, error) {
	if !providerKeyMatches(p, key) {
		return nil, catalogProblem("Choose Refuseless for this key.")
	}
	var reader io.Reader
	method := "GET"
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		reader = bytes.NewReader(b)
		method = "POST"
	}
	req, err := http.NewRequestWithContext(ctx, method, p.BaseURL+path, reader)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	switch p.Provider {
	case "anthropic":
		req.Header.Set("x-api-key", key)
		req.Header.Set("anthropic-version", "2023-06-01")
	case "gemini":
		req.Header.Set("x-goog-api-key", key)
	default:
		if key != "" {
			req.Header.Set("Authorization", "Bearer "+key)
		}
	}
	resp, err := providerClient.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		defer resp.Body.Close()
		var msg struct {
			Error struct {
				Message string
				Param   string
			}
		}
		_ = json.NewDecoder(io.LimitReader(resp.Body, 16384)).Decode(&msg)
		if (resp.StatusCode == 400 || resp.StatusCode == 422) && strings.Contains(strings.ToLower(msg.Error.Message+msg.Error.Param), "effort") {
			return nil, effortError{msg.Error.Message}
		}
		return nil, fmt.Errorf("%s returned HTTP %d. Check the model, provider access and limits", p.Name, resp.StatusCode)
	}
	return resp, nil
}

type effortError struct{ detail string }

func (e effortError) Error() string {
	return "the requested reasoning effort is unsupported. Test the profile to negotiate a setting"
}
func discover(ctx context.Context, p Profile, key string) ([]string, error) {
	if p.Provider == "codex" {
		list, err := cliModels(ctx)
		if err != nil {
			return nil, err
		}
		out := []string{}
		for _, m := range list {
			out = append(out, m.Slug)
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
	var list struct {
		Data   []struct{ ID string }
		Models []struct {
			Name    string
			Details struct {
				Families []string
				Family   string
			}
		}
	}
	if err = json.NewDecoder(io.LimitReader(resp.Body, 8<<20)).Decode(&list); err != nil {
		return nil, err
	}
	models := []string{}
	for _, v := range list.Data {
		models = append(models, v.ID)
	}
	for _, v := range list.Models {
		if p.Local && (isCloudModel(v.Name) || strings.Contains(strings.ToLower(v.Name), "embed")) {
			continue
		}
		models = append(models, strings.TrimPrefix(v.Name, "models/"))
	}
	return models, nil
}

type completion struct {
	Text                  string
	Input, Output, Tokens int
	Cost                  float64
	Latency               int64
}
type constrainedOutput struct{}

type streamAdapter struct {
	schema payload
	p      Profile
	key    string
	emit   func(string) error
	stats  completion
	limit  int
}

func (s *streamAdapter) Name() string    { return s.p.Provider }
func (s *streamAdapter) ModelID() string { return s.p.Model }
func (s *streamAdapter) Available(context.Context) bool {
	return s.p.BaseURL != "" || s.p.Provider == "codex"
}
func (s *streamAdapter) Execute(ctx context.Context, r agency.InferenceRequest) (agency.InferenceResult, error) {
	start := time.Now()
	var err error
	if s.p.Provider == "codex" {
		err = s.runCodex(ctx, r)
	} else {
		path, body := s.body(r.System, r.UserMessage)
		resp, e := request(ctx, s.p, s.key, path, body)
		if e != nil {
			return agency.InferenceResult{}, e
		}
		defer resp.Body.Close()
		err = s.parse(resp.Body)
	}
	if err != nil {
		s.stats.Latency = time.Since(start).Milliseconds()
		s.stats.Tokens = s.stats.Input + s.stats.Output
		s.stats.Cost = (float64(s.stats.Input)*s.p.InputPrice + float64(s.stats.Output)*s.p.OutputPrice) / 1e6
		return agency.InferenceResult{}, err
	}
	if strings.TrimSpace(s.stats.Text) == "" {
		return agency.InferenceResult{}, errors.New("empty completion from " + s.p.Name)
	}
	s.stats.Latency = time.Since(start).Milliseconds()
	s.stats.Tokens = s.stats.Input + s.stats.Output
	s.stats.Cost = (float64(s.stats.Input)*s.p.InputPrice + float64(s.stats.Output)*s.p.OutputPrice) / 1e6
	return agency.InferenceResult{Provider: s.p.Provider, ModelID: s.p.Model, Text: s.stats.Text, LatencyMs: s.stats.Latency, TokensUsed: s.stats.Tokens}, nil
}
func (s *streamAdapter) body(system, text string) (string, payload) {
	p := s.p
	out := payload{"model": p.Model, "stream": true, "messages": []payload{{"role": "system", "content": system}, {"role": "user", "content": text}}}
	if s.schema != nil && p.Local {
		switch p.Provider {
		case "ollama":
			out["format"] = s.schema
		case "compatible", "lmstudio", "mlx":
			out["response_format"] = payload{"type": "json_schema", "json_schema": payload{"name": "agency_result", "strict": true, "schema": s.schema}}
			out["temperature"] = 0.0
		}
	}
	level := p.EffectiveEffort
	use := slices.Contains(scale, level)
	switch p.Provider {
	case "ollama":
		out["options"] = payload{"num_ctx": p.Context, "num_predict": s.limit, "temperature": 0.35}
		if s.schema != nil {
			out["options"].(payload)["temperature"] = 0.0
		}
		if strings.Contains(strings.ToLower(p.Model), "gpt-oss") {
			if use {
				out["think"] = level
			}
		} else if use || strings.Contains(strings.ToLower(p.Model), "qwen3") {
			out["think"] = use && level != "none"
		}
		return "/api/chat", out
	case "responses":
		out = payload{"model": p.Model, "stream": true, "store": false, "input": text, "instructions": system, "max_output_tokens": s.limit}
		if use {
			out["reasoning"] = payload{"effort": level}
		}
		return "/responses", out
	case "anthropic":
		out["system"] = system
		out["messages"] = []payload{{"role": "user", "content": text}}
		out["max_tokens"] = s.limit
		if use {
			out["output_config"] = payload{"effort": level}
		}
		return "/messages", out
	case "gemini":
		config := payload{"maxOutputTokens": s.limit}
		if use {
			config["thinkingConfig"] = payload{"thinkingLevel": strings.ToUpper(level)}
		}
		return "/models/" + url.PathEscape(p.Model) + ":streamGenerateContent?alt=sse", payload{"systemInstruction": payload{"parts": []payload{{"text": system}}}, "contents": []payload{{"role": "user", "parts": []payload{{"text": text}}}}, "generationConfig": config}
	case "openai":
		out["max_completion_tokens"] = s.limit
		out["stream_options"] = payload{"include_usage": true}
	case "openrouter":
		out["max_tokens"] = s.limit
		if use {
			out["reasoning"] = payload{"effort": level}
			use = false
		}
	default:
		out["max_tokens"] = s.limit
	}
	if p.Provider == "compatible" || p.Provider == "openrouter" {
		out["stream_options"] = payload{"include_usage": true}
	}
	if use {
		out["reasoning_effort"] = level
	}
	return "/chat/completions", out
}
func (s *streamAdapter) add(text string) error {
	if text == "" {
		return nil
	}
	if len(s.stats.Text)+len(text) > 2<<20 {
		return errors.New("model output exceeded safety limit")
	}
	s.stats.Text += text
	if s.emit != nil {
		return s.emit(text)
	}
	return nil
}
func (s *streamAdapter) parse(r io.Reader) error {
	sc := bufio.NewScanner(io.LimitReader(r, 32<<20))
	sc.Buffer(make([]byte, 8192), 4<<20)
	done := false
	truncated := false
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, ":") || strings.HasPrefix(line, "event:") || strings.HasPrefix(line, "id:") {
			continue
		}
		line = strings.TrimSpace(strings.TrimPrefix(line, "data:"))
		if line == "[DONE]" {
			if s.p.Provider == "responses" && !done {
				return errors.New("The response ended before the provider confirmed completion.")
			}
			done = true
			break
		}
		var packet struct {
			Type       string
			Error      any
			Done       bool
			DoneReason string `json:"done_reason"`
			Message    struct {
				Content string
				Usage   struct {
					Input int `json:"input_tokens"`
				}
			}
			Delta   json.RawMessage
			Choices []struct {
				Delta, Message struct{ Content string }
				Finish         string `json:"finish_reason"`
			}
			Candidates []struct {
				Content struct {
					Parts []struct {
						Text    string
						Thought bool
					}
				}
				FinishReason string
			}
			Prompt int `json:"prompt_eval_count"`
			Output int `json:"eval_count"`
			Usage  struct {
				Prompt     int `json:"prompt_tokens"`
				Completion int `json:"completion_tokens"`
				Output     int `json:"output_tokens"`
			}
			UsageMetadata struct{ PromptTokenCount, CandidatesTokenCount int }
			Response      struct {
				Usage struct {
					Input  int `json:"input_tokens"`
					Output int `json:"output_tokens"`
				}
			}
		}
		if err := json.Unmarshal([]byte(line), &packet); err != nil {
			return fmt.Errorf("invalid %s streaming response", s.p.Provider)
		}
		if packet.Error != nil || packet.Type == "error" || packet.Type == "response.failed" || packet.Type == "response.incomplete" {
			return errors.New("provider reported an incomplete stream")
		}
		var delta string
		switch s.p.Provider {
		case "responses":
			if packet.Type == "response.output_text.delta" {
				_ = json.Unmarshal(packet.Delta, &delta)
			}
			if packet.Type == "response.completed" {
				done = true
				s.stats.Input = packet.Response.Usage.Input
				s.stats.Output = packet.Response.Usage.Output
			}
		case "anthropic":
			if packet.Type == "content_block_delta" {
				var d struct{ Text string }
				_ = json.Unmarshal(packet.Delta, &d)
				delta = d.Text
			}
			if packet.Type == "message_start" {
				s.stats.Input = packet.Message.Usage.Input
			}
			if packet.Type == "message_delta" {
				s.stats.Output = packet.Usage.Output
			}
			if packet.Type == "message_stop" {
				done = true
			}
		case "gemini":
			if len(packet.Candidates) > 0 {
				c := packet.Candidates[0]
				for _, p := range c.Content.Parts {
					if !p.Thought {
						delta += p.Text
					}
				}
				done = done || c.FinishReason == "STOP"
			}
			if packet.UsageMetadata.PromptTokenCount > 0 {
				s.stats.Input = packet.UsageMetadata.PromptTokenCount
				s.stats.Output = packet.UsageMetadata.CandidatesTokenCount
			}
		case "ollama":
			delta = packet.Message.Content
			if packet.Done {
				done = true
				s.stats.Input = packet.Prompt
				s.stats.Output = packet.Output
				if packet.DoneReason == "length" {
					return errors.New("generation stopped at the model output limit")
				}
			}
		default:
			if len(packet.Choices) > 0 {
				c := packet.Choices[0]
				delta = c.Delta.Content
				if delta == "" {
					delta = c.Message.Content
				}
				if c.Finish == "length" {
					truncated = true
				}
				done = done || c.Finish == "stop" || c.Message.Content != ""
			}
			if packet.Usage.Prompt > 0 {
				s.stats.Input = packet.Usage.Prompt
				s.stats.Output = packet.Usage.Completion
			}
		}
		if err := s.add(delta); err != nil {
			return err
		}
	}
	if err := sc.Err(); err != nil {
		return err
	}
	if truncated {
		return errors.New("generation exceeded the model output limit. Inspect the partial artifact, then revise or change the output setting before retrying")
	}
	if !done {
		return errors.New("connection interrupted before completion")
	}
	return nil
}

// Codex owns login and checks plan eligibility. No access tokens are extracted,
// copied or reused as API keys. Untrusted briefs go through stdin only.
func (s *streamAdapter) runCodex(ctx context.Context, r agency.InferenceRequest) error {
	dir, err := os.MkdirTemp("", "agency-codex-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	out := filepath.Join(dir, "answer")
	args := []string{"exec", "--json", "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--sandbox", "read-only", "-c", "web_search=\"disabled\"", "-c", "project_doc_max_bytes=0", "--disable", "shell_tool", "--disable", "apps", "--disable", "plugins", "--disable", "browser_use", "--output-last-message", out}
	if s.p.Model != "default" {
		args = append(args, "--model", s.p.Model)
	}
	if slices.Contains(scale, s.p.EffectiveEffort) {
		args = append(args, "-c", fmt.Sprintf("model_reasoning_effort=%q", s.p.EffectiveEffort))
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, "codex", append(args, "-")...)
	cmd.Dir = dir
	cmd.Stdin = strings.NewReader(r.System + "\n\n" + r.UserMessage)
	for _, k := range []string{"HOME", "CODEX_HOME", "PATH", "TMPDIR", "USER", "LANG", "SYSTEMROOT"} {
		if v := os.Getenv(k); v != "" {
			cmd.Env = append(cmd.Env, k+"="+v)
		}
	}
	b, err := cmd.Output()
	if err != nil {
		return errors.New("Codex CLI did not complete. Check codex login, model availability and plan limits")
	}
	for _, line := range bytes.Split(b, []byte("\n")) {
		var e struct {
			Usage struct {
				Input  int `json:"input_tokens"`
				Output int `json:"output_tokens"`
			}
		}
		if json.Unmarshal(line, &e) == nil && e.Usage.Input > 0 {
			s.stats.Input = e.Usage.Input
			s.stats.Output = e.Usage.Output
		}
	}
	b, err = os.ReadFile(out)
	if err != nil {
		return err
	}
	return s.add(string(b))
}

func (o *Office) profileFor(id string) (Profile, error) {
	o.mu.RLock()
	defer o.mu.RUnlock()
	p := o.d.profile(first(id, "local"))
	if p == nil {
		return Profile{}, errors.New("choose an existing model profile")
	}
	if o.d.LocalOnly && !p.Local {
		return Profile{}, errors.New("this office is local only. Select an on-host profile")
	}
	return *p, nil
}
func (o *Office) complete(ctx context.Context, p Profile, system, text string, limit int, emit func(string) error) (completion, error) {
	var zero completion
	release, err := o.acquire(ctx, p)
	if err != nil {
		return zero, err
	}
	defer release()
	if len(text) > 512<<10 {
		return zero, errors.New("split the brief into smaller sections")
	}
	if limit < 1 {
		return zero, errors.New("output budget exhausted")
	}
	schema, _ := ctx.Value(constrainedOutput{}).(payload)
	adapter := &streamAdapter{p: p, key: o.modelKey(p), emit: emit, limit: limit, schema: schema}
	if p.Provider == "apple" || p.Provider == "starter" || p.Provider == "codex" && p.BrowserLogin {
		start := time.Now()
		if p.Provider == "codex" {
			err = o.chatReply(ctx, adapter, system, text)
		} else if p.Provider == "apple" {
			err = o.appleReply(ctx, adapter, system, text)
		} else {
			err = o.starterReply(ctx, adapter, system, text)
		}
		adapter.stats.Latency = time.Since(start).Milliseconds()
		adapter.stats.Tokens = adapter.stats.Input + adapter.stats.Output
		if err == nil && strings.TrimSpace(adapter.stats.Text) == "" {
			err = errors.New("The device model returned no answer.")
		}
		return adapter.stats, err
	}
	router := agency.NewModelRouter([]agency.ProviderAdapter{adapter}, &agency.CredentialBroker{}, agency.ExecutionPolicy{AllowedProviders: []string{p.Provider}, PreferLocal: p.Local})
	req := agency.InferenceRequest{System: system, UserMessage: text, Intent: agency.ActionIntent{TaskType: "studio"}}
	chosen, _, err := router.Route(ctx, req)
	if err != nil {
		return zero, err
	}
	_, err = chosen.Execute(ctx, req)
	return adapter.stats, err
}
func (o *Office) test(ctx context.Context, p Profile) (Reply, error) {
	// Only this explicit, data-free request may negotiate a rejected effort.
	r := Reply{ID: p.ID}
	if p.Provider == "codex" && p.BrowserLogin {
		list, err := o.chatCatalog(ctx, p.Model)
		if err != nil {
			return r, err
		}
		if len(list) == 0 {
			return r, errors.New("Choose a model available in this ChatGPT account.")
		}
		p.EffectiveEffort = effort(p, list[0].Efforts)
		if list[0].Context > 0 {
			p.Context = list[0].Context
		}
	} else if p.Provider == "codex" {
		list, err := cliModels(ctx)
		if err != nil {
			return r, err
		}
		if err = selectCLI(&p, list); err != nil {
			return r, err
		}
	}
	sample := func() (completion, error) {
		limit := 128
		if p.Provider == "ollama" && p.EffectiveEffort == "high" {
			limit = 512
		}
		return o.complete(ctx, p, "Answer briefly.", "Reply with the word Connected.", limit, nil)
	}
	result, err := sample()
	var rejected effortError
	if errors.As(err, &rejected) {
		var supported []string
		for _, v := range scale {
			if strings.Contains(rejected.detail, "'"+v+"'") || strings.Contains(rejected.detail, "\""+v+"\"") {
				supported = append(supported, v)
			}
		}
		p.EffectiveEffort = effort(p, supported)
		if len(supported) == 0 {
			p.EffectiveEffort = "unsupported"
		}
		// Rejection is not a completed generation. No user prompt, tools or side effects.
		if p.EffectiveEffort != "unsupported" || p.Local {
			result, err = sample()
		}
	}
	p.Ready = err == nil
	saveErr := o.change(func(t *txn) error {
		old := t.profile(p.ID)
		if old == nil || old.Model != p.Model || old.BaseURL != p.BaseURL || old.Provider != p.Provider || old.BrowserLogin != p.BrowserLogin || (p.BrowserLogin && p.Ready && !o.account().ready()) || old.Effort != p.Effort || (t.LocalOnly && !p.Local) {
			return errors.New("profile changed")
		}
		old.Ready = p.Ready
		old.EffectiveEffort = p.EffectiveEffort
		old.Context = p.Context
		r.Rev = t.Rev + 1
		return nil
	})
	if err != nil {
		return r, err
	}
	r.Text = fmt.Sprintf("%s · %s · %d ms · %s", p.Model, p.EffectiveEffort, result.Latency, short(result.Text, 100))
	return r, saveErr
}
