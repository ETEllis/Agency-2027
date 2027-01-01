package studio

import (
	"errors"
	"fmt"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
)

// Frozen roles keep their work but never carry a host's access. The destination
// can further reduce these grants. In particular it never imports a live client,
// credential, plug-in, voice identity, per-actor model, or personal memory.
func wireFrame(f frame) frame {
	f.Team.Roles = slices.Clone(f.Team.Roles)
	for i := range f.Team.Roles {
		r := &f.Team.Roles[i]
		r.Partners = slices.Clone(r.Partners)
		for n := range r.Partners {
			a := &r.Partners[n]
			a.Model = ""
			a.Voice = "local"
			a.Memory = "job"
			a.Effort = "inherit"
			a.MCP = []string{}
			a.Plugins = []string{}
			a.Data = []string{"brief", "job-artifacts"}
		}
	}
	if f.Job.Owner != "owner" {
		f.Job.GuestOnly = true
		f.Job.Owner = "remote"
	}
	return f
}

func (t *txn) restrictFrame(f frame) frame {
	f = wireFrame(f)
	for i := range f.Team.Roles {
		for k := range f.Team.Roles[i].Partners {
			a := &f.Team.Roles[i].Partners[k]
			allowed := []string{"read"}
			if local := t.agent(a.ID); local != nil {
				allowed = local.Tools
				a.Skills = filter(a.Skills, func(s string) bool { return slices.Contains(local.Skills, s) })
			} else {
				a.Skills = []string{"handoff"}
				if !f.Team.Custom {
					allowed = []string{}
				}
			}
			a.Tools = filter(a.Tools, func(s string) bool { return slices.Contains(allowed, s) })
		}
	}
	if f.Job.Home == t.Node {
		f.Job.Owner = "owner"
	}
	return f
}

func validStepPointer(label, id string, artifacts map[string]Artifact) error {
	switch label {
	case "sources", "checkpoint", "codeFiles", "codeReview", "codeEvidence":
		if id == "" {
			return nil
		} // Empty optional pointer persisted by an earlier build.
		names := map[string]string{"sources": "sources.json", "checkpoint": "checkpoint.go", "codeFiles": "candidate-files.json", "codeReview": "review.md", "codeEvidence": "test-output.txt"}
		if a, ok := artifacts[id]; !ok || a.Name != names[label] {
			return fmt.Errorf("foreign %s artifact", label)
		}
	case "feedback", "cause", "modelOverride":
		// Plain content, event identifiers or booleans. These are never file paths.
	default:
		if strings.HasPrefix(label, "view.") {
			if _, ok := artifacts[strings.TrimPrefix(label, "view.")]; !ok || id != "1" {
				return errors.New("foreign branch context")
			}
		} else if strings.HasPrefix(label, "step") {
			n, err := strconv.Atoi(strings.TrimPrefix(label, "step"))
			if _, ok := artifacts[id]; !ok || err != nil || n < 0 || n > 320 {
				return errors.New("foreign checkpoint pointer")
			}
		}
	}
	return nil
}

// Check all cross-references before touching a single row. Room membership alone
// never proves that a file was an input to a specific assignment.
func (x *changeSet) validate(room string) error {
	if x.Version != 1 || x.Room.ID != room || !validID.MatchString(room) || room == "desk" || !validID.MatchString(x.Node) {
		return errors.New("invalid workspace transfer")
	}
	if x.ContactHome != "" && !validID.MatchString(x.ContactHome) {
		return errors.New("invalid communication host")
	}
	jobs := map[string]Job{}
	files := map[string]map[string]Artifact{}
	seenData := map[string]Artifact{}
	decisions := map[string]bool{}
	for _, f := range x.Jobs {
		j := f.Job
		if j.Room != room || !validID.MatchString(j.ID) || !validID.MatchString(j.Home) || jobs[j.ID].ID != "" || len(f.Version) == 0 || f.Steps == nil || f.Team.ID != j.Preset {
			return errors.New("invalid job or lineage")
		}
		for node, n := range f.Version {
			if !validID.MatchString(node) || n == 0 || n >= 1<<62 {
				return errors.New("invalid job version")
			}
		}
		if j.TransferTo != "" && (j.TransferID == "" || !validID.MatchString(j.TransferTo) || j.TransferTo == j.Home || j.Status == "running" || j.Status == "queued") {
			return errors.New("invalid transfer offer")
		}
		if j.TransferID != "" && !validID.MatchString(j.TransferID) {
			return errors.New("invalid transfer identifier")
		}
		if j.Revision < 1 || j.Step < 0 || j.Progress < 0 || j.Progress > 100 || j.Budget < 0 || j.Spent < 0 || j.Reserved < 0 || !slices.Contains([]string{"running", "queued", "waiting", "paused", "failed", "cancelled", "done"}, j.Status) {
			return errors.New("invalid job state")
		}
		if err := validatePreset(f.Team); err != nil {
			return err
		}
		if len(f.Decisions) > 10000 {
			return errors.New("too many decisions")
		}
		for _, d := range f.Decisions {
			if d.Job != j.ID || d.Room != room || !validID.MatchString(d.ID) || decisions[d.ID] {
				return errors.New("decision crosses a room boundary")
			}
			decisions[d.ID] = true
		}
		jobs[j.ID] = j
		manifest := map[string]Artifact{}
		files[j.ID] = manifest
		for _, a := range j.Artifacts {
			data, ok := x.Files[a.ID]
			if !ok || !validID.MatchString(a.ID) || a.Size != len(data) || a.SHA256 != digest(data) || filepath.Base(a.Name) != a.Name || a.Name == "." || a.Name == ".." || a.Name == "" || strings.ContainsAny(a.Name, "\\\x00\r\n") || strings.ContainsAny(a.Type, "\x00\r\n") {
				return errors.New("invalid artifact manifest")
			}
			if old, ok := seenData[a.ID]; ok && old != a {
				return errors.New("inconsistent artifact metadata")
			}
			seenData[a.ID] = a
			manifest[a.ID] = a
		}
		for label, id := range f.Steps {
			if err := validStepPointer(label, id, manifest); err != nil {
				return err
			}
		}
	}
	if len(seenData) != len(x.Files) {
		return errors.New("file outside manifest")
	}
	seenEvents := map[string]bool{}
	for _, e := range x.Events {
		if !validID.MatchString(e.ID) || e.Room != room || e.Job != "" && jobs[e.Job].ID == "" || seenEvents[e.ID] {
			return errors.New("event crosses a room boundary")
		}
		seenEvents[e.ID] = true
		if e.Artifact != "" {
			if _, ok := files[e.Job][e.Artifact]; !ok {
				return errors.New("event references a file outside its job")
			}
		}
	}
	for _, job := range jobs {
		if job.Parent != "" && jobs[job.Parent].ID == "" && !slices.Contains(x.Held, job.Parent) {
			return errors.New("unknown branch parent")
		}
		if job.Parent == job.ID {
			return errors.New("job cannot be its own parent")
		}
	}
	return nil
}
