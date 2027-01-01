package studio

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func TestOneCallReceipt(t *testing.T) {
	o := office(t)
	var calls atomic.Int32
	addLoopback(t, o, "same", func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		answer(w, "Connected.")
	})
	action := Action{Action: "test", Model: "same"}
	var group sync.WaitGroup
	for range 10 {
		group.Add(1)
		go func() { defer group.Done(); _, _ = o.Action(context.Background(), ownerDevice, action, "common") }()
	}
	group.Wait()
	if r, err := o.Action(context.Background(), ownerDevice, action, "common"); err != nil || !strings.Contains(r.Text, "Connected") {
		t.Fatal(err)
	}
	if calls.Load() != 1 {
		t.Fatal("duplicate model requests", calls.Load())
	}
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "discover", Model: "same"}, "common"); err != conflict {
		t.Fatal("key reused for different operation")
	}
}

func TestSourceCannotFollowChangedProfile(t *testing.T) {
	o := office(t)
	id := act(t, o, Action{Action: "run", Brief: "fix", Preset: "pair", Files: map[string]string{"a.go": "package a"}}).ID
	act(t, o, Action{Action: "pause", Job: id})
	yes := false
	act(t, o, Action{Action: "localOnly", Enabled: &yes})
	// Setting a remote profile does not execute it.
	act(t, o, Action{Action: "profile", Profile: &Profile{ID: "local", Provider: "responses", Model: "test"}})
	for _, which := range []Action{{Action: "resume", Job: id}, {Action: "branch", Job: id}, {Action: "switch", Job: id, Model: "local"}} {
		if _, err := o.Action(context.Background(), ownerDevice, which, ""); err == nil {
			t.Fatal(which.Action, "moved local attachments")
		}
	}
	if len(o.d.Jobs) != 1 {
		t.Fatal("partial transfer")
	}
	if err := o.d.authorizedModel(o.d.job(id), *o.d.profile("local")); err == nil {
		t.Fatal("hosted source route")
	}
}

func TestPerRouteCapacityAndCancellation(t *testing.T) {
	o := office(t)
	f := []inputFile{{route: []string{"a", "b"}}}
	release, err := o.lockRoutes(context.Background(), f)
	if err != nil {
		t.Fatal(err)
	}
	other, err := o.lockRoutes(context.Background(), []inputFile{{route: []string{"b", "a"}}})
	if err != nil {
		t.Fatal(err)
	}
	other()
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	if _, err = o.lockRoutes(ctx, f); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatal("queue did not exert backpressure", err)
	}
	release()
	free, err := o.lockRoutes(context.Background(), f)
	if err != nil {
		t.Fatal(err)
	}
	free()
}

func TestFeedbackInvalidatesOnlyDependentSteps(t *testing.T) {
	o := office(t)
	var n atomic.Int32
	var feedback atomic.Bool
	addLoopback(t, o, "coordinator", func(w http.ResponseWriter, r *http.Request) {
		n.Add(1)
		var p struct{ Messages []struct{ Content string } }
		_ = json.NewDecoder(r.Body).Decode(&p)
		if len(p.Messages) > 1 && strings.Contains(p.Messages[1].Content, "Use the shorter line") {
			feedback.Store(true)
		}
		answer(w, "Proposal")
	})
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Brief: "Prepare an ad", Model: "coordinator", Preset: "launch"}).ID
	waitJob(t, o, id, "waiting")
	before := o.Snapshot(ownerDevice)
	no := false
	act(t, o, Action{Action: "decide", ID: before.Decisions[0].ID, Approve: &no, Target: "launch.editor", Text: "Use the shorter line"})
	pause := o.Snapshot(ownerDevice)
	if pause.Jobs[0].Step != 4 || pause.Jobs[0].Progress >= 90 {
		t.Fatal(pause.Jobs[0].Progress)
	}
	act(t, o, Action{Action: "resume", Job: id})
	waitJob(t, o, id, "waiting")
	if n.Load() != 8 || !feedback.Load() {
		t.Fatal("expected editor and checker to rework with human feedback", n.Load(), feedback.Load())
	}
	st := o.Snapshot(ownerDevice)
	if len(st.Decisions) != 2 || st.Decisions[1].ID == before.Decisions[0].ID {
		t.Fatal("missing independent approval")
	}
}

func TestCheckpointBranchReceivesOnlySelectedWork(t *testing.T) {
	o := office(t)
	var received atomic.Bool
	addLoopback(t, o, "editor", func(w http.ResponseWriter, r *http.Request) {
		var body struct{ Messages []struct{ Content string } }
		_ = json.NewDecoder(r.Body).Decode(&body)
		s := body.Messages[1].Content
		if strings.Contains(s, "FIRST-DRAFT") && !strings.Contains(s, "LATER-CHANGE") {
			received.Store(true)
		}
		answer(w, "Revised")
	})
	id := act(t, o, Action{Action: "run", Preset: "director", Brief: "First review", Model: "editor"}).ID
	var cause string
	err := o.change(func(tx *txn) error {
		j := tx.job(id)
		j.Status = "done"
		for i, body := range []string{"FIRST-DRAFT", "LATER-CHANGE"} {
			f := tx.file(j, "review.md", "text/markdown", []byte(body))
			x := tx.emit(Event{Job: j.ID, Kind: "artifact", Actor: leader, Artifact: f.ID})
			if i == 0 {
				cause = x
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	child := act(t, o, Action{Action: "branch", Job: id, Model: "editor", Cause: cause, Brief: "Use my draft"}).ID
	if err = o.Start(); err != nil {
		t.Fatal(err)
	}
	got := waitJob(t, o, child, "done")
	if !received.Load() || len(got.Artifacts) != 4 {
		t.Fatalf("branch context %t, %d artifacts", received.Load(), len(got.Artifacts))
	}
}

func TestNoReceiptKeepsReserve(t *testing.T) {
	o := office(t)
	addLoopback(t, o, "noUsage", func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte("data: {\"choices\":[{\"delta\":{\"content\":\"uncounted\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n"))
	})
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Brief: "Report", Preset: "solo", Model: "noUsage", Budget: 4096}).ID
	j := waitJob(t, o, id, "done")
	if j.Spent != 0 || j.Reserved < 768 || !slices.ContainsFunc(o.Snapshot(ownerDevice).Events, func(e Event) bool { return e.Kind == "unmetered" }) {
		t.Fatal("usage disappeared", j.Reserved, j.Spent)
	}
}
