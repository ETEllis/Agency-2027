package studio

import (
	"encoding/json"
	"fmt"
	"net/http"
	"slices"
)

// Suggestions use only successful receipts visible to the caller. Repeating
// team names or starting a second job is insufficient evidence for an offer.
type Pattern struct {
	Job     string   `json:"job"`
	Preset  string   `json:"preset"`
	Name    string   `json:"name"`
	Runs    []string `json:"runs"`
	Actors  []string `json:"actors"`
	Summary string   `json:"summary"`
}

func (o *Office) patterns(dev Device) []Pattern {
	o.mu.RLock()
	defer o.mu.RUnlock()
	byRun := map[string][]Event{}
	for _, e := range o.history {
		if dev.sees(e.Room) && e.Job != "" {
			byRun[e.Job] = append(byRun[e.Job], e)
		}
	}
	paths := map[string]*Pattern{}
	out := []Pattern{}
	for _, j := range o.d.Jobs {
		if j.Status != "done" || !dev.sees(j.Room) || j.Preset == "checkout" {
			continue
		}
		p := o.d.Runs[j.ID]
		seen := map[string]bool{}
		for _, e := range byRun[j.ID] {
			if e.Artifact != "" && e.Actor != "user" && (e.Kind == "artifact" || e.Kind == "evidence") {
				seen[e.Actor] = true
			}
		}
		actors := []string{}
		for _, a := range p.people() {
			if seen[a.ID] {
				actors = append(actors, a.ID)
			}
		}
		if len(actors) < 2 {
			continue
		}
		keyData, _ := json.Marshal([]any{p.ID, p.Version, p.Edges, actors})
		key := digest(keyData)
		if paths[key] == nil {
			paths[key] = &Pattern{Preset: p.ID, Name: p.Name, Actors: actors}
		}
		slot := paths[key]
		slot.Runs = append(slot.Runs, j.ID)
		slot.Job = j.ID
	}
	for _, g := range paths {
		if len(g.Runs) < 2 {
			continue
		}
		g.Summary = fmt.Sprintf("%d specialists contributed artifacts in %d completed runs. Reuse the roles and routes with a new brief.", len(g.Actors), len(g.Runs))
		out = append(out, *g)
	}
	slices.SortFunc(out, func(a, b Pattern) int { return len(b.Runs) - len(a.Runs) })
	return out
}
func (o *Office) patternsHandler(w http.ResponseWriter, r *http.Request) {
	jsonOut(w, 200, o.patterns(requestDevice(r.Context())))
}
