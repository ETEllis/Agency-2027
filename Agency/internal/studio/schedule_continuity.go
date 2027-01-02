package studio

import (
	"encoding/json"
	"errors"
	"reflect"
	"slices"
	"strings"
)

// An ongoing assignment retains references to approved work, never execution
// state, credentials, tokens spent, permissions acquired or completed effects.
type repeatSource struct {
	job      Job
	team     Preset
	grant    string
	previous *Artifact
}

var repeatChanged = errors.New("This work, its team or its model changed. Review a new completed assignment before repeating it.")

func (t *txn) linkSchedule(s *Schedule, dev Device, approve *bool) error {
	// These fields are generated only by the office. A client cannot rebind an
	// existing grant, strip it on edit, or choose a different prior artifact.
	s.SourceGrant, s.LastJob = "", ""
	old := t.schedule(s.ID)
	if old != nil {
		if old.SourceJob != s.SourceJob || old.SourceVersion != s.SourceVersion {
			return repeatChanged
		}
		s.SourceGrant, s.LastJob = old.SourceGrant, old.LastJob
	}
	if s.SourceJob == "" {
		if s.SourceVersion != 0 {
			return missing
		}
		return nil
	}
	for _, other := range t.Schedules {
		if other.SourceJob == s.SourceJob && other.ID != s.ID {
			return errors.New("This work already has a schedule. Edit it in Schedules.")
		}
	}
	if strings.TrimSpace(s.Brief) == "" || len(s.Brief) > 64000 {
		return errors.New("Enter a brief up to 64,000 bytes.")
	}
	if (s.Trigger == "" || s.Trigger == "time" || s.Trigger == "once" || s.Trigger == "recurring") && s.At == "" && s.Parent == "" {
		return errors.New("Choose when to start or select a room event.")
	}
	if !s.Paused {
		return t.approveRepeat(s, dev, approve)
	}
	src, err := t.repeatSource(*s, dev)
	if err != nil {
		return err
	}
	s.SourceGrant = src.grant
	return nil
}

func (t *txn) approveRepeat(s *Schedule, dev Device, approve *bool) error {
	if s.Trigger != "manual" && (approve == nil || !*approve) {
		return errors.New("Approve automatic runs before enabling this schedule.")
	}
	src, err := t.repeatSource(*s, dev)
	if err != nil {
		return err
	}
	s.SourceGrant = src.grant
	// A cancelled or failed attempt never retries itself. The owner may
	// explicitly restart the responsibility from its original checkpoint.
	if prior := t.job(s.LastJob); prior != nil && (prior.Status == "cancelled" || prior.Status == "failed") {
		s.LastJob = ""
	}
	return nil
}

func (t *txn) repeatSource(s Schedule, dev Device) (*repeatSource, error) {
	j := t.job(s.SourceJob)
	if !dev.Owner || j == nil || j.GuestOnly || j.Home != t.Node || j.TransferTo != "" || j.TransferID != "" ||
		j.Status != "done" || j.Revision != s.SourceVersion || s.SourceVersion < 1 ||
		strings.HasPrefix(j.Source, "schedule/") || j.Room != s.Room || j.Preset != s.Preset ||
		j.Model != s.Model || j.Budget != s.Budget {
		return nil, repeatChanged
	}
	if j.Owner != "owner" {
		author := t.device(j.Owner)
		if author == nil || author.Revoked || !author.Owner {
			return nil, denied
		}
	}
	room, live := t.room(j.Room), t.preset(j.Preset)
	frozen, ok := t.Runs[j.ID]
	if !ok || room == nil || live == nil || live.ID != frozen.ID || live.Version != frozen.Version ||
		len(frozen.people()) == 0 || j.Source != "delegated" && !reflect.DeepEqual(*live, frozen) {
		return nil, repeatChanged
	}
	// A temporary reassignment is scoped to one run. A persistent delegated
	// agent, in contrast, can be kept if its exact contract is still current.
	models := []string{j.Model}
	for _, actor := range frozen.people() {
		registered := t.agent(actor.ID)
		if registered == nil || !slices.Contains(room.Members, actor.ID) || !reflect.DeepEqual(*registered, actor) {
			return nil, repeatChanged
		}
		if actor.Model != "" && !slices.Contains(models, actor.Model) {
			models = append(models, actor.Model)
		}
	}
	profiles := make([]Profile, 0, len(models))
	for _, id := range models {
		p := t.profile(id)
		if p == nil || !p.Ready && s.Preset != "checkout" {
			return nil, errors.New("Check the model connection before repeating this work.")
		}
		if err := t.authorizedModel(j, *p); err != nil {
			return nil, err
		}
		profiles = append(profiles, *p)
	}
	steps := t.Tasks[j.ID]
	if !t.LocalOnly && (steps["sources"] != "" || slices.ContainsFunc(j.Artifacts, func(a Artifact) bool { return a.Name == "sources.json" })) {
		return nil, errors.New("Keep work with source files in local-only mode.")
	}
	// Profile IDs can be reused for a different provider, address or downloaded
	// pack. Bind the reviewed configuration, not just the human-readable IDs.
	data, err := json.Marshal([]any{frozen, profiles, j.Artifacts, steps["modelOverride"], steps["sources"], steps["codeFiles"]})
	if err != nil {
		return nil, err
	}
	grant := digest(data)
	if s.SourceGrant != "" && s.SourceGrant != grant {
		return nil, repeatChanged
	}
	return &repeatSource{job: *j, team: frozen, grant: grant}, nil
}

func (t *txn) previousRepeat(s Schedule, src *repeatSource) error {
	if s.LastJob == "" {
		return nil
	}
	last := t.job(s.LastJob)
	if last == nil || last.Room != s.Room || last.Home != t.Node || last.TransferTo != "" || last.TransferID != "" ||
		last.Source != "schedule/"+s.ID || last.GuestOnly || last.Model != s.Model || last.Budget != s.Budget ||
		last.Preset != s.Preset || !reflect.DeepEqual(t.Runs[last.ID], src.team) {
		return repeatChanged
	}
	if _, conflict := t.Competing[last.ID]; conflict {
		return repeatChanged
	}
	if last.Status != "done" {
		return errors.New("Finish or review the previous run before repeating this assignment.")
	}
	if err := t.authorizedModel(last, *t.profile(s.Model)); err != nil {
		return err
	}
	lastSteps, initial := t.Tasks[last.ID], t.Tasks[src.job.ID]
	if lastSteps["sources"] != initial["sources"] || lastSteps["modelOverride"] != initial["modelOverride"] {
		return repeatChanged
	}
	// Keep just the latest completed deliverable, skipping older inherited
	// references. This bounds context and keeps all raw files in their room.
	for i := len(last.Artifacts) - 1; i >= 0; i-- {
		file := &last.Artifacts[i]
		if slices.ContainsFunc(src.job.Artifacts, func(a Artifact) bool { return a.ID == file.ID }) {
			continue
		}
		if file.Name == "candidate-files.json" && file.ID == lastSteps["codeFiles"] ||
			(file.Name == "deliverable.md" || file.Name == "rehearsal.txt") && lastSteps["view."+file.ID] == "" {
			src.previous = file
			break
		}
	}
	return nil
}

func (t *txn) inheritRepeat(id string, src *repeatSource) {
	job := t.job(id)
	steps := t.Tasks[id]
	// Copy descriptors, not bytes. The same integrity and visibility checks as
	// a normal branch still run when the model reads a file.
	job.Artifacts = slices.Clone(src.job.Artifacts)
	for _, file := range job.Artifacts {
		if file.Name == "deliverable.md" {
			steps["view."+file.ID] = "1"
		}
	}
	for _, key := range []string{"sources", "codeFiles", "modelOverride"} {
		if v := t.Tasks[src.job.ID][key]; v != "" {
			steps[key] = v
		}
	}
	if src.previous != nil {
		job.Artifacts = append(job.Artifacts, *src.previous)
		if src.previous.Name == "candidate-files.json" {
			steps["codeFiles"] = src.previous.ID
		} else {
			steps["view."+src.previous.ID] = "1"
		}
	}
	t.emit(Event{Job: id, Kind: "checkpoint", Actor: "scheduler", Text: "Continued from " + src.job.Title})
}
