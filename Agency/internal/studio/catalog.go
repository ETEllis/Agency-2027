package studio

import (
	"context"
	"encoding/json"
	"errors"
	"time"
)

// Model eligibility can differ between a desktop build and a CLI installation.
// Never inspect auth.json or use an account token as an API credential.
type codexModel struct {
	Slug       string `json:"slug"`
	Display    string `json:"display_name"`
	Default    string `json:"default_reasoning_level"`
	Visibility string `json:"visibility"`
	Context    int    `json:"context_window"`
	Levels     []struct {
		Effort string `json:"effort"`
	} `json:"supported_reasoning_levels"`
}

func cliModels(ctx context.Context) ([]codexModel, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	if !loginStatus(ctx).SignedIn {
		return nil, errors.New("run codex login and choose Sign in with ChatGPT on the host. A session alone does not imply inference access")
	}
	data, err := codexCommand(ctx, "debug", "models").Output()
	if err != nil {
		return nil, errors.New("cannot read the local Codex model catalog. Check your CLI version")
	}
	var fields struct{ Models []codexModel }
	if json.Unmarshal(data, &fields) != nil {
		if json.Unmarshal(data, &fields.Models) != nil {
			return nil, errors.New("unexpected Codex CLI model catalog")
		}
	}
	return filter(fields.Models, func(m codexModel) bool { return m.Visibility == "list" && m.Slug != "" }), nil
}
func selectCLI(p *Profile, models []codexModel) error {
	if p.Model == "default" {
		p.EffectiveEffort = "default"
		return nil
	}
	for _, m := range models {
		if m.Slug != p.Model {
			continue
		}
		options := []string{}
		for _, level := range m.Levels {
			options = append(options, level.Effort)
		}
		p.EffectiveEffort = effort(*p, options)
		if m.Context > 0 {
			p.Context = m.Context
		}
		return nil
	}
	return errors.New("model not available to this signed-in Codex CLI. Use Discover to choose a supported model")
}
