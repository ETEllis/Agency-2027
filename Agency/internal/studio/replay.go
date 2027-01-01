package studio

import (
	"errors"
	"net/http"
	"slices"
	"time"
)

// PublicTrace is a strict allow-list, built from a single frozen team. Never
// include raw text, filenames, tokens, device identifiers or internal paths.
type PublicTrace struct {
	Version int           `json:"version"`
	Team    Preset        `json:"team"`
	Started string        `json:"started"`
	Outcome string        `json:"outcome"`
	Events  []PublicEvent `json:"events"`
}
type PublicEvent struct {
	Index    int    `json:"index"`
	Offset   int64  `json:"ms"`
	Kind     string `json:"kind"`
	Actor    string `json:"actor"`
	Target   string `json:"target,omitempty"`
	Progress int    `json:"progress"`
	Ref      int    `json:"ref,omitempty"`
	Proof    string `json:"proof,omitempty"`
}

func (o *Office) publicTrace(id string) (PublicTrace, error) {
	o.mu.RLock()
	defer o.mu.RUnlock()
	j := o.d.job(id)
	if j == nil {
		return PublicTrace{}, missing
	}
	frozen := o.d.Runs[id]
	if frozen.Custom {
		return PublicTrace{}, errors.New("review and promote public labels before publishing a custom team")
	}
	var ref Preset
	for _, p := range presets() {
		if p.ID == frozen.ID {
			ref = p
			break
		}
	}
	if ref.ID == "" || !slices.EqualFunc(ref.Edges, frozen.Edges, slices.Equal[[]int]) || !slices.EqualFunc(ref.people(), frozen.people(), func(a, b Agent) bool {
		return a.ID == b.ID && a.Role == b.Role && a.Mission == b.Mission && a.Prompt == b.Prompt
	}) {
		return PublicTrace{}, errors.New("private or revised team. No public replay can be generated automatically")
	}
	trace := PublicTrace{Version: 1, Started: j.Created, Outcome: j.Status, Team: ref, Events: []PublicEvent{}}
	start, err := time.Parse(time.RFC3339Nano, j.Created)
	if err != nil {
		return trace, err
	}
	roles := map[string]string{"system": "system", "owner": "owner", "user": "owner", leader: leader, "scheduler": "scheduler"}
	for _, a := range ref.people() {
		roles[a.ID] = a.ID
	}
	ids := map[string]int{}
	for _, e := range o.history {
		if e.Job != id {
			continue
		}
		if !slices.Contains([]string{"start", "working", "evidence", "artifact", "route", "return", "decision", "checkpoint", "failed", "approval", "complete", "switch", "pause", "retry", "revise", "cancel", "resume", "message", "conflict", "resolve", "branch"}, e.Kind) {
			continue
		}
		ts, err := time.Parse(time.RFC3339Nano, e.At)
		if err != nil {
			return trace, err
		}
		item := PublicEvent{Index: len(trace.Events) + 1, Offset: ts.Sub(start).Milliseconds(), Kind: e.Kind, Actor: first(roles[e.Actor], "participant"), Target: roles[e.Target], Progress: e.Progress, Ref: ids[e.Cause]}
		if e.Artifact != "" {
			for _, a := range j.Artifacts {
				if a.ID == e.Artifact {
					item.Proof = a.SHA256
					break
				}
			}
		}
		trace.Events = append(trace.Events, item)
		ids[e.ID] = item.Index
	}
	return trace, nil
}
func (o *Office) replayHandler(w http.ResponseWriter, r *http.Request) {
	if !requestDevice(r.Context()).Owner {
		fail(w, 403, denied.Error())
		return
	}
	data, err := o.publicTrace(r.PathValue("id"))
	if err != nil {
		fail(w, 400, err.Error())
		return
	}
	jsonOut(w, 200, data)
}
