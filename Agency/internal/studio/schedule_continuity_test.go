package studio

import (
	"context"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
	"time"
)

// No scheduler thread, real model, or external account is used. Tick drives
// the production scheduler against a disposable office and real SQLite rows.
func completeRepeatFixture(t *testing.T, o *Office, id, result string) string {
	t.Helper()
	var file string
	if err := o.change(func(tx *txn) error {
		j := tx.job(id)
		j.Status, j.Progress, j.Result = "done", 100, result
		file = tx.file(j, "deliverable.md", "text/markdown", []byte(result)).ID
		tx.emit(Event{Job: j.ID, Kind: "complete", Artifact: file, Text: result})
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	return file
}

func repeatFixture(t *testing.T, o *Office) Schedule {
	t.Helper()
	if err := o.change(func(tx *txn) error {
		tx.profile("local").Ready = true
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Preset: "director", Model: "local", Brief: "Check the change", Budget: 8000}).ID
	completeRepeatFixture(t, o, id, "Original evidence")
	source := o.d.job(id)
	return Schedule{
		SourceJob: source.ID, SourceVersion: source.Revision,
		Preset: source.Preset, Model: source.Model, Budget: source.Budget, Room: source.Room,
		Name: "Continue this task", Brief: "Use the earlier evidence", Trigger: "message", Zone: "UTC",
	}
}

func TestRepeatSurvivesRestartAndUsesEditedBriefAndLatestEvidence(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "repeat")
	o, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	s := repeatFixture(t, o)
	yes := true
	original := *o.d.job(s.SourceJob)
	if err := o.change(func(tx *txn) error {
		tx.Tasks[s.SourceJob]["step0"] = original.Artifacts[0].ID
		tx.Tasks[s.SourceJob]["deliver"] = "approved"
		tx.Tasks[s.SourceJob]["feedback"] = "never copy approval state"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	req := Action{Action: "schedule", Schedule: &s, Approve: &yes}
	first, err := o.Action(context.Background(), ownerDevice, req, "keep-idempotent")
	if err != nil {
		t.Fatal(err)
	}
	again, err := o.Action(context.Background(), ownerDevice, req, "keep-idempotent")
	if err != nil || first.ID != again.ID || len(o.d.Schedules) != 1 {
		t.Fatal("a retried request created a duplicate", err)
	}
	s.ID = first.ID
	s.Name, s.Brief = "Watch monthly totals", "Explain the difference since last time"
	s.LastJob, s.SourceGrant = "unrelated-job", "not a grant"
	act(t, o, req)
	if err = o.Close(); err != nil {
		t.Fatal(err)
	}
	o, err = Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer o.Close()

	at := time.Date(2027, time.March, 6, 13, 0, 0, 0, time.UTC)
	act(t, o, Action{Action: "message", Room: "desk", Text: "Other room secret"})
	o.tick(at)
	if len(o.d.Jobs) != 1 {
		t.Fatal("another room caused a wake")
	}
	act(t, o, Action{Action: "message", Room: s.Room, Text: "The totals changed"})
	o.tick(at)
	o.tick(at)
	if len(o.d.Jobs) != 2 {
		t.Fatal("unexpected number of wakes", len(o.d.Jobs))
	}
	id := o.d.schedule(s.ID).LastJob
	child := o.d.job(id)
	if child == nil || child.Brief != s.Brief || child.Budget != s.Budget || child.Room != s.Room ||
		child.Source != "schedule/"+s.ID || !reflect.DeepEqual(o.d.Runs[id], o.d.Runs[s.SourceJob]) {
		t.Fatal("lost reviewed settings", child)
	}
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "wake", ID: s.ID}, ""); err == nil {
		t.Fatal("started a duplicate while another run was queued")
	}
	if steps := o.d.Tasks[id]; len(steps) != 1 || steps["view."+original.Artifacts[0].ID] != "1" {
		t.Fatal("historical approvals or execution state carried into a fresh job", steps)
	}
	if data, err := o.verifiedContent(*child, original.Artifacts[0].ID); err != nil || string(data) != original.Result {
		t.Fatal("source reference unavailable", err)
	}
	latest := completeRepeatFixture(t, o, id, "New baseline")
	act(t, o, Action{Action: "message", Room: s.Room, Text: "One more change"})
	o.tick(at.Add(time.Hour))
	id = o.d.schedule(s.ID).LastJob
	if len(o.d.Jobs) != 3 || len(o.d.job(id).Artifacts) != 2 || o.d.Tasks[id]["view."+latest] != "1" {
		t.Fatal("latest approved evidence did not survive")
	}
	if err := o.change(func(tx *txn) error { tx.job(id).Status = "running"; return nil }); err != nil {
		t.Fatal(err)
	}
	r := run{o, context.Background(), *o.d.job(id), o.d.Runs[id]}
	reference, release, err := r.receive(r.team.people()[0], 0)
	if err != nil {
		t.Fatal(err)
	}
	release()
	for _, want := range []string{original.Result, "New baseline", "One more change"} {
		if !strings.Contains(reference, want) {
			t.Fatal("missing from model context", want)
		}
	}
	if strings.Contains(reference, "Other room secret") || !reflect.DeepEqual(*o.d.job(s.SourceJob), original) {
		t.Fatal("cross-room context or mutation of original work")
	}
}

func TestRepeatRequiresApprovalAndCannotRebindOrIncreaseAccess(t *testing.T) {
	o := office(t)
	s := repeatFixture(t, o)
	yes := true
	try := func(v Schedule, approve *bool) {
		t.Helper()
		before := o.d.Rev
		if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "schedule", Schedule: &v, Approve: approve}, ""); err == nil || before != o.d.Rev {
			t.Fatal("unapproved change committed", v)
		}
	}
	try(s, nil)
	for _, change := range []func(*Schedule){
		func(v *Schedule) { v.SourceVersion++ },
		func(v *Schedule) { v.Room = "desk" },
		func(v *Schedule) { v.Preset = "watch" },
		func(v *Schedule) { v.Model = "other" },
		func(v *Schedule) { v.Budget = 0 },
		func(v *Schedule) { v.Trigger = "" },
	} {
		bad := s
		change(&bad)
		try(bad, &yes)
	}
	s.Paused = true
	s.ID = act(t, o, Action{Action: "schedule", Schedule: &s}).ID
	bad := s
	bad.ID = ""
	try(bad, &yes)
	bad = s
	bad.SourceJob, bad.SourceVersion = "", 0
	try(bad, &yes)
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "toggleSchedule", ID: s.ID}, ""); err == nil {
		t.Fatal("recurrence resumed without an approval")
	}
	act(t, o, Action{Action: "message", Room: s.Room, Text: "Before approval"})
	act(t, o, Action{Action: "toggleSchedule", ID: s.ID, Approve: &yes})
	o.tick(time.Now())
	if len(o.d.Jobs) != 1 {
		t.Fatal("replayed a past event at resume")
	}
	act(t, o, Action{Action: "message", Room: s.Room, Text: "After approval"})
	o.tick(time.Now())
	act(t, o, Action{Action: "cancel", Job: o.d.schedule(s.ID).LastJob})
	act(t, o, Action{Action: "message", Room: s.Room, Text: "After cancellation"})
	o.tick(time.Now())
	if len(o.d.Jobs) != 2 || !o.d.schedule(s.ID).Paused {
		t.Fatal("cancelled work restarted")
	}
}

func TestRepeatPausesOnAccessOrModelChange(t *testing.T) {
	for _, reason := range []string{"agent", "membership", "model", "transfer", "revision", "device"} {
		t.Run(reason, func(t *testing.T) {
			o := office(t)
			s := repeatFixture(t, o)
			s.Trigger, s.At, s.Interval = "", time.Now().Add(-time.Hour).UTC().Format(time.RFC3339), 86400
			yes := true
			a := Action{Action: "schedule", Schedule: &s, Approve: &yes}
			if reason == "device" {
				d := act(t, o, Action{Action: "pair", Name: "Temporary owner", Owner: true})
				dev, ok := o.authorize(d.Token, false)
				if !ok {
					t.Fatal("device access")
				}
				record, err := o.Action(context.Background(), dev, a, "")
				if err != nil {
					t.Fatal(err)
				}
				s.ID = record.ID
				act(t, o, Action{Action: "revoke", ID: d.ID})
			} else {
				s.ID = act(t, o, a).ID
			}
			switch reason {
			case "agent":
				act(t, o, Action{Action: "agent", Agent: &Agent{ID: leader, Tools: []string{"read"}}})
			case "membership":
				act(t, o, Action{Action: "leave", Room: s.Room, Actor: leader})
			case "model", "transfer", "revision":
				if err := o.change(func(tx *txn) error {
					switch reason {
					case "model":
						tx.profile(s.Model).Model = "replacement-under-same-id"
					case "transfer":
						tx.job(s.SourceJob).TransferTo = "elsewhere"
					case "revision":
						tx.job(s.SourceJob).Revision++
					}
					return nil
				}); err != nil {
					t.Fatal(err)
				}
			}
			o.tick(time.Now())
			if len(o.d.Jobs) != 1 || !o.d.schedule(s.ID).Paused {
				t.Fatal("unsafe repeat", reason)
			}
		})
	}
}

func TestRepeatRetainsOnlyDelegatedAgent(t *testing.T) {
	o := office(t)
	if err := o.change(func(tx *txn) error { tx.profile("local").Ready = true; return nil }); err != nil {
		t.Fatal(err)
	}
	actor := "research.investigator"
	act(t, o, Action{Action: "invite", Room: "desk", Actor: actor})
	job := act(t, o, Action{Action: "delegate", Target: actor, Room: "desk", Text: "Watch new publications", Model: "local"}).ID
	completeRepeatFixture(t, o, job, "Reviewed findings")
	s := Schedule{SourceJob: job, SourceVersion: o.d.job(job).Revision, Room: "desk", Model: "local", Preset: "director", Trigger: "manual", Brief: "Check for updates"}
	s.ID = act(t, o, Action{Action: "schedule", Schedule: &s}).ID
	before := slices.Clone(o.d.room(s.Room).Members)
	id := act(t, o, Action{Action: "wake", ID: s.ID}).ID
	if people := o.d.Runs[id].people(); len(people) != 1 || people[0].ID != actor || !slices.Equal(before, o.d.room(s.Room).Members) {
		t.Fatal("delegate was replaced or acquired extra members", people)
	}
}

func TestRepeatUsesLatestReviewedCodeButNeverDropsLocalOnly(t *testing.T) {
	o := office(t)
	if err := o.change(func(tx *txn) error {
		tx.profile("local").Ready = true
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	job := act(t, o, Action{Action: "run", Preset: "pair", Brief: "Update a function", Files: map[string]string{
		"main.go": "package main\n", "main_test.go": "package main\n",
	}}).ID
	completeRepeatFixture(t, o, job, "Reviewed patch")
	source := *o.d.job(job)
	at := time.Date(2027, time.April, 5, 12, 0, 0, 0, time.UTC)
	s := Schedule{SourceJob: job, SourceVersion: source.Revision, Room: source.Room, Preset: source.Preset,
		Model: source.Model, At: at.Format(time.RFC3339), Interval: 86400, Brief: "Repeat the review"}
	yes, no := true, false
	id := act(t, o, Action{Action: "schedule", Schedule: &s, Approve: &yes}).ID
	o.tick(at)
	first := o.d.schedule(id).LastJob
	if first == "" || o.d.Tasks[first]["sources"] != o.d.Tasks[job]["sources"] {
		t.Fatal("missing source file reference")
	}
	if err := o.change(func(tx *txn) error {
		j := tx.job(first)
		file := tx.file(j, "candidate-files.json", "application/json", []byte(`{"main.go":"package main\n// reviewed\n","main_test.go":"package main\n"}`))
		tx.Tasks[first]["codeFiles"] = file.ID
		tx.Tasks[first]["codeStage"] = "rehearse"
		tx.Tasks[first]["deliver"] = "approved"
		j.Status = "done"
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	o.tick(at.Add(24 * time.Hour))
	second := o.d.schedule(id).LastJob
	if first == second || o.d.Tasks[second]["deliver"] != "" || o.d.Tasks[second]["codeStage"] != "" {
		t.Fatal("old actions or approval state were replayed")
	}
	r := run{o, context.Background(), *o.d.job(second), o.d.Runs[second]}
	original, current, err := r.codeSources(r.job, o.d.Tasks[second])
	if err != nil || original["main.go"] != "package main\n" || !strings.Contains(current["main.go"], "reviewed") {
		t.Fatal("the accepted candidate or original sources were lost", err)
	}
	completeRepeatFixture(t, o, second, "Second patch")
	act(t, o, Action{Action: "localOnly", Enabled: &no})
	o.tick(at.Add(48 * time.Hour))
	if !o.d.schedule(id).Paused || len(o.d.Jobs) != 3 {
		t.Fatal("source work continued outside local-only policy")
	}
}

func TestRepeatSkipsDirectedAssignmentsAndGuestWork(t *testing.T) {
	o := office(t)
	s := repeatFixture(t, o)
	yes := true
	act(t, o, Action{Action: "schedule", Schedule: &s, Approve: &yes})
	act(t, o, Action{Action: "message", Room: s.Room, Target: leader, Text: "One direct assignment"})
	o.tick(time.Now())
	if len(o.d.Jobs) != 2 || o.d.Jobs[1].Source != "delegated" {
		t.Fatal("direct assignment ran twice")
	}
	pair := act(t, o, Action{Action: "pair", Name: "Guest", Rooms: []string{s.Room}})
	guest, ok := o.authorize(pair.Token, false)
	if !ok {
		t.Fatal("guest was not paired")
	}
	result, err := o.Action(context.Background(), guest, Action{Action: "run", Room: s.Room, Brief: "Guest work"}, "")
	if err != nil {
		t.Fatal(err)
	}
	completeRepeatFixture(t, o, result.ID, "Guest result")
	s.SourceJob, s.Budget = result.ID, 0
	if _, err = o.Action(context.Background(), ownerDevice, Action{Action: "schedule", Schedule: &s, Approve: &yes}, ""); err == nil {
		t.Fatal("converted guest work into an owner recurrence")
	}
}
