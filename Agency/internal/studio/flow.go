package studio

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
)

// Each batch is a dependency barrier. A route is consumed before the receiver
// starts, so independent lanes cannot retrospectively influence each other.
func (p Preset) batches() [][]int {
	switch {
	case p.ID == "studio" && len(p.people()) == 20:
		return [][]int{{0}, {1}, {2, 4}, {3, 5}, {6, 8}, {7, 9}, {10}, {11}, {12, 14}, {13, 15}, {16}, {17}, {18}, {19}}
	case p.ID == "launch" && len(p.people()) == 6:
		return [][]int{{0}, {1, 2}, {3}, {4}, {5}}
	default:
		var out [][]int
		for i := range p.people() {
			out = append(out, []int{i})
		}
		return out
	}
}

type inputFile struct {
	actor, id, path, cause string
	route                  []string
}

func (p Preset) prereqs(index int) []int {
	ps := p.people()
	var prior []int
	for _, g := range p.batches() {
		if slices.Contains(g, index) {
			break
		}
		prior = append(prior, g...)
	}
	// Direct neighbors exchange results; an editor, reviewer or the last
	// contributor may request a routed summary. No inherited cross-room data.
	if index == len(ps)-1 || p.ID == "launch" && index >= 3 {
		return prior
	}
	return filter(prior, func(n int) bool {
		route := p.route(ps[n].ID, ps[index].ID)
		return len(route) == 2
	})
}

func (o *Office) verifiedContent(j Job, id string) ([]byte, error) {
	for _, a := range j.Artifacts {
		if a.ID == id {
			b, err := o.content(id)
			if err != nil {
				return nil, err
			}
			if len(b) != a.Size || digest(b) != a.SHA256 {
				return nil, errors.New("artifact digest differs from checkpoint")
			}
			return b, nil
		}
	}
	return nil, errors.New("artifact outside current job")
}

// Acquire unique directed edges in a stable order before delivery. At most
// one unconsumed envelope per edge is in flight across simultaneous jobs.
func (o *Office) lockRoutes(ctx context.Context, files []inputFile) (func(), error) {
	var keys []string
	for _, f := range files {
		for i := 1; i < len(f.route); i++ {
			keys = append(keys, f.route[i-1]+"→"+f.route[i])
		}
	}
	slices.Sort(keys)
	var held []chan struct{}
	release := func() {
		for _, ch := range held {
			<-ch
		}
	}
	for _, id := range slices.Compact(keys) {
		v, _ := o.routes.LoadOrStore(id, make(chan struct{}, 1))
		ch := v.(chan struct{})
		select {
		case ch <- struct{}{}:
			held = append(held, ch)
		case <-ctx.Done():
			release()
			return nil, ctx.Err()
		}
	}
	return release, nil
}

func (r run) inputs(j Job, a Agent, step int, steps map[string]string) ([]inputFile, error) {
	people := r.team.people()
	var files []inputFile
	if a.Memory == "none" {
		return files, nil
	}
	for _, n := range r.team.prereqs(step) {
		id := steps["step"+strconv.Itoa(n)]
		if id == "" {
			return nil, fmt.Errorf("missing checkpoint for %s", people[n].ID)
		}
		route := r.team.route(people[n].ID, a.ID)
		if len(route) < 2 {
			return nil, errors.New("team graph has no approved path to reviewer")
		}
		f := inputFile{id: id, actor: people[n].ID, route: route}
		for _, v := range j.Artifacts {
			if v.ID == id {
				f.path = v.Name
				break
			}
		}
		r.o.mu.RLock()
		for i := len(r.o.history) - 1; i >= 0; i-- {
			e := r.o.history[i]
			if e.Job == j.ID && e.Artifact == id {
				f.cause = e.ID
				break
			}
		}
		r.o.mu.RUnlock()
		files = append(files, f)
	}
	for _, v := range j.Artifacts {
		if steps["view."+v.ID] != "1" || (!strings.HasPrefix(v.Type, "text/") && !strings.HasSuffix(v.Name, ".md")) {
			continue
		}
		if slices.ContainsFunc(files, func(f inputFile) bool { return f.id == v.ID }) {
			continue
		}
		files = append(files, inputFile{id: v.ID, path: v.Name, actor: "checkpoint", route: []string{"checkpoint", a.ID}})
	}
	return files, nil
}
func (r run) receive(a Agent, step int) (string, func(), error) {
	_, j, steps := r.snapshot()
	files, err := r.inputs(j, a, step, steps)
	if err != nil {
		return "", nil, err
	}
	release, err := r.o.lockRoutes(r.ctx, files)
	if err != nil {
		return "", nil, err
	}
	rows := []string{}
	var matches []sourceMatch
	lookup := slices.Contains(a.Tools, "read") && slices.Contains(a.Tools, "search")
	var terms map[string]bool
	if lookup {
		terms = searchTerms(j.Brief)
	}
	source := func(body string, limit int, cause, artifact string) string {
		part, lines := excerpt(lookup, body, terms, limit)
		if lines != "" {
			matches = append(matches, sourceMatch{cause, artifact, lines})
		}
		return part
	}
	if len(files) > 0 {
		cap := max(240, 6500/len(files))
		for _, f := range files {
			b, err := r.o.verifiedContent(j, f.id)
			if err != nil {
				release()
				return "", nil, err
			}
			rows = append(rows, f.actor+" · "+f.path+"\n"+source(string(b), cap, f.cause, f.id))
		}
	}
	if a.Memory != "none" {
		r.o.mu.RLock()
		var contextRows []string
		var notes []Event
		for i := len(r.o.history) - 1; i >= 0 && len(notes) < 8; i-- {
			e := r.o.history[i]
			if e.Room != j.Room {
				continue
			}
			if e.Job != "" && e.Job != j.ID {
				continue
			}
			if e.Job == "" && a.Memory != "room" && a.Memory != "project" && a.Memory != "office" {
				continue
			}
			if e.Job == j.ID && slices.Contains([]string{"revise", "resolve"}, e.Kind) {
				break
			}
			if e.Kind == "message" && e.Target != "" && e.Target != a.ID {
				continue
			}
			if !slices.Contains([]string{"message", "received", "approval", "return", "switch", "reassign"}, e.Kind) {
				continue
			}
			notes = append(notes, e)
		}
		r.o.mu.RUnlock()
		for _, e := range notes {
			contextRows = append(contextRows, e.Actor+" · "+e.Kind+" · "+source(e.Text, 1200, e.ID, ""))
		}
		slices.Reverse(contextRows)
		rows = append(contextRows, rows...)
	}
	err = r.edit(func(t *txn, j *Job) error {
		for _, f := range files {
			cause := f.cause
			for n := 1; n < len(f.route); n++ {
				cause = t.emit(Event{Job: j.ID, Kind: "route", Actor: f.route[n-1], Target: f.route[n], Cause: cause, Text: "Read " + f.path})
			}
		}
		for _, m := range matches {
			t.emit(Event{Job: j.ID, Actor: a.ID, Kind: "search", Cause: m.cause, Artifact: m.artifact, Text: "Selected matching source lines " + m.selection + " within the approved context."})
		}
		t.emit(Event{Job: j.ID, Actor: a.ID, Kind: "working", Text: a.Mission, Model: first(a.Model, j.Model)})
		return nil
	})
	if err != nil {
		release()
		return "", nil, err
	}
	return strings.Join(rows, "\n"), release, nil
}

func (t *txn) reopen(j *Job, actor, reason string) error {
	team := t.Runs[j.ID]
	ps := team.people()
	if len(ps) == 0 {
		return missing
	}
	chosen := len(ps) - 1
	if team.ID == "launch" && len(ps) == 6 {
		chosen = 4
	}
	if actor != "" {
		chosen = slices.IndexFunc(ps, func(a Agent) bool { return a.ID == actor })
		if chosen < 0 {
			return errors.New("select a contributor on this run")
		}
	}
	task := t.Tasks[j.ID]
	affected := map[int]bool{chosen: true}
	for _, group := range team.batches() {
		for _, n := range group {
			if slices.ContainsFunc(team.prereqs(n), func(k int) bool { return affected[k] }) {
				affected[n] = true
			}
		}
	}
	j.Step = 0
	for i := range ps {
		key := "step" + strconv.Itoa(i)
		if affected[i] {
			delete(task, key)
		}
		if task[key] != "" {
			j.Step++
		}
	}
	j.Progress = 90 * j.Step / len(ps)
	task["feedback"] = first(reason, "The owner declined this version. Recheck the brief and revise the affected work.")
	j.Result = ""
	t.emit(Event{Job: j.ID, Actor: "user", Target: ps[chosen].ID, Kind: "return", Text: task["feedback"]})
	return nil
}
