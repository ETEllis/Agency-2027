package studio

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
)

func TestCodeParserAndMerge(t *testing.T) {
	original := map[string]string{"sum.go": "package calc\n", "sum_test.go": "package calc\n"}
	for _, raw := range []string{
		`{"files":{"../oops.go":"x"}}`,
		`{"files":{".env":"x"}}`,
		`{"files":{"sum.go":"hello","sum.go":"overwritten"}}`,
		`{"files":{"sum.go":null}}`,
		`{"files":{"a.go":"p","A.go":"q"}}`,
		`{"files":{"a.go":"p","a.go/a.go":"q"}}`,
		`{"files":{"a.go":"p"},"files":{"b.go":"q"}}`,
		`{"files":{"a.go":"p"},"commands":["do something"]}`,
	} {
		if _, err := proposal(raw, original); err == nil {
			t.Error("accepted an invalid proposal", raw)
		}
	}
	if _, err := mergeCandidate(original, map[string]string{"sum.go": "package calc", "sum_test.go": "package calc"}); err == nil {
		t.Fatal("accepted newline-only change")
	}
	if _, err := mergeCandidate(original, map[string]string{"sum_test.go": "package altered"}); err == nil {
		t.Fatal("allowed test overwrite")
	}
	patch, err := proposal("\x60\x60\x60go\npackage calc\nfunc Answers() int { return 42 }\n\x60\x60\x60", original)
	if err != nil {
		t.Fatal(err)
	}
	patch["sum_test.go"] = "package calc"
	next, err := mergeCandidate(original, patch)
	if err != nil {
		t.Fatal(err)
	}
	if next["sum_test.go"] != original["sum_test.go"] || original["sum.go"] != "package calc\n" || next["sum.go"] == original["sum.go"] {
		t.Fatal(next)
	}
	if _, err = proposal("\x60\x60\x60go\npackage calc\n\x60\x60\x60", map[string]string{"a.go": "x", "b.go": "x"}); err == nil {
		t.Fatal("ambiguous file selection")
	}
}

func TestCodeSourceAuthorization(t *testing.T) {
	o := office(t)
	newJob := func(text string) string {
		return act(t, o, Action{Action: "run", Preset: "pair", Brief: "Improve one source file", Files: map[string]string{"project.go": text}}).ID
	}
	a, b := newJob("package first"), newJob("package second")
	ar, br := o.d.Tasks[a]["sources"], o.d.Tasks[b]["sources"]
	j := *o.d.job(a)
	r := run{o: o, ctx: context.Background(), job: j, team: o.d.Runs[a]}
	if _, _, err := r.codeSources(j, map[string]string{"sources": br}); err == nil {
		t.Fatal("accepted another job's pointer")
	}
	if _, _, err := r.codeSources(j, map[string]string{}); err == nil {
		t.Fatal("missing original pointer dropped source restrictions")
	}
	if _, _, err := r.codeSources(j, map[string]string{"sources": ar, "codeFiles": ar}); err == nil {
		t.Fatal("wrong artifact kind")
	}
	if _, err := o.db.Exec("UPDATE artifacts SET data = ? WHERE id=?", []byte(`{"project.go":"package third"}`), ar); err != nil {
		t.Fatal(err)
	}
	if _, _, err := r.codeSources(j, map[string]string{"sources": ar}); err == nil {
		t.Fatal("changed source contents undetected")
	}
}

func TestCodeWASIGates(t *testing.T) {
	for _, files := range []map[string]string{
		{"x.go": "package x"},
		{"x_test.go": "package x\nfunc TestMain(){}"},
		{"x.go": "package x", "x_linux_test.go": "package x\nfunc TestStandard(){}"},
		{"x.go": "//go:build something\npackage x"},
	} {
		if _, err := wasmTests(context.Background(), t.TempDir(), files); err == nil {
			t.Fatalf("unsafe or untested input passed %v", files)
		}
	}
	var log capped
	n, err := io.Copy(&log, strings.NewReader(strings.Repeat("x", 70000)))
	if err != nil || n != 70000 || len(log.String()) != 64000 {
		t.Fatal("log cap not enforced", n, len(log.String()), err)
	}
}

// Use deterministic provider responses over the actual local HTTP transport.
// The compiler, WASI interpreter, event store and approval flow run unmodified.
func TestCodeOvernightRepairAndApproval(t *testing.T) {
	o := office(t)
	cases := map[string]string{
		"sum.go":      "package calc\nfunc Add(x,y int)int{return x-y}\n",
		"sum_test.go": "package calc\nimport \"testing\"\nfunc TestSigned(t *testing.T){if Add(4,-1)!=3{t.Fatal(\"wrong sum\")}}\n",
		"keep.go":     "package calc\nconst Version=1\n",
	}
	var n atomic.Int32
	addLoopback(t, o, "engine", func(w http.ResponseWriter, r *http.Request) {
		var input struct{ Messages []struct{ Content string } }
		if err := json.NewDecoder(r.Body).Decode(&input); err != nil || len(input.Messages) != 2 {
			t.Error("bad request", err)
			w.WriteHeader(500)
			return
		}
		prompt := input.Messages[1].Content
		require := func(word string) {
			if !strings.Contains(prompt, word) {
				t.Errorf("missing %q in %s", word, prompt)
			}
		}
		patch := func(content string) string {
			b, _ := json.Marshal(payload{"files": payload{"sum.go": "package calc\nfunc Add(x,y int)int{return " + content + "}\n"}})
			return string(b)
		}
		switch n.Add(1) {
		case 1:
			require("Read-only tests")
			answer(w, patch("x*y"))
		case 2:
			require("wrong sum")
			require("x*y")
			answer(w, "ACCEPT. The reviewer missed a failing case.")
		case 3:
			require("Runner rejected")
			require("wrong sum")
			require("x*y")
			require("Version=1")
			answer(w, patch("x+y"))
		case 4:
			require("PASS: TestSigned")
			require("x+y")
			answer(w, "ACCEPT. Signed addition holds on the supplied test.")
		case 5:
			require("local handoff")
			require("PASS: TestSigned")
			answer(w, "Release candidate ready for the owner's review.")
		default:
			t.Error("unplanned model call")
			w.WriteHeader(500)
		}
	})
	id := act(t, o, Action{Action: "run", Preset: "overnight", Model: "engine", Files: cases, Brief: "Correct Add without changing the tests."}).ID
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	j := waitJob(t, o, id, "waiting")
	if n.Load() != 5 || j.Spent != 110 || j.Reserved != 0 || j.Progress != 90 {
		t.Fatalf("dispatches=%d spent=%d reserved=%d progress=%d", n.Load(), j.Spent, j.Reserved, j.Progress)
	}
	receipts, archives := 0, 0
	for _, a := range j.Artifacts {
		switch a.Name {
		case "test-output.txt":
			content, err := o.content(a.ID)
			if err != nil {
				t.Fatal(err)
			}
			label := []string{"FAIL: TestSigned", "PASS: TestSigned"}[receipts]
			if !strings.Contains(string(content), label) {
				t.Errorf("runner evidence %s", content)
			}
			receipts++
		case "candidate.zip":
			archives++
			content, err := o.content(a.ID)
			if err != nil {
				t.Fatal(err)
			}
			z, err := zip.NewReader(bytes.NewReader(content), int64(len(content)))
			if err != nil {
				t.Fatal(err)
			}
			if len(z.File) != 3 {
				t.Fatal("lost input", len(z.File))
			}
			for _, f := range z.File {
				reader, err := f.Open()
				if err != nil {
					t.Fatal(err)
				}
				b, err := io.ReadAll(reader)
				reader.Close()
				if err != nil {
					t.Fatal(err)
				}
				if f.Name == "sum.go" {
					if !strings.Contains(string(b), "x+y") {
						t.Fatal(string(b))
					}
				} else if string(b) != cases[f.Name] {
					t.Fatalf("unexpected change to %s", f.Name)
				}
			}
		}
	}
	if receipts != 2 || archives != 1 {
		t.Fatal(receipts, archives)
	}
	state := o.Snapshot(ownerDevice)
	for _, actor := range []string{"overnight.engineer", "overnight.qa", "overnight.release-lead"} {
		if !slices.ContainsFunc(state.Events, func(e Event) bool { return e.Actor == actor && e.Tokens > 0 }) {
			t.Fatalf("missing contributor %s", actor)
		}
	}
	if !slices.ContainsFunc(state.Events, func(e Event) bool { return e.Kind == "return" && e.Progress == 34 && e.Cause != "" }) {
		t.Fatal("missing escalation")
	}
	if len(state.Decisions) != 1 || state.Decisions[0].Status != "pending" {
		t.Fatal("approval must wait")
	}
	for _, e := range state.Events {
		if e.Job == id {
			t.Logf("%d%% %s %s", e.Progress, e.Actor, e.Kind)
		}
	}
}

func TestCodeReviewCanRejectAndFeedbackRevises(t *testing.T) {
	o := office(t)
	var calls atomic.Int32
	addLoopback(t, o, "engine", func(w http.ResponseWriter, r *http.Request) {
		data, err := io.ReadAll(r.Body)
		if err != nil {
			t.Error(err)
		}
		n := calls.Add(1)
		switch n {
		case 1:
			answer(w, `{"files":{"page.html":"draft one"}}`)
		case 2:
			answer(w, "REVISE: The call to action is missing")
		case 3:
			if !bytes.Contains(data, []byte("call to action is missing")) {
				t.Error("review was lost")
			}
			answer(w, `{"files":{"page.html":"draft two"}}`)
		case 4:
			answer(w, "ACCEPT: review performed")
		case 5:
			if !bytes.Contains(data, []byte("Make that heading smaller")) || !bytes.Contains(data, []byte("draft two")) {
				t.Error("feedback or latest draft missing")
			}
			answer(w, `{"files":{"page.html":"draft three"}}`)
		case 6:
			answer(w, "ACCEPT: requested revision made")
		default:
			t.Error("unexpected fixture call", n)
			w.WriteHeader(500)
		}
	})
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Preset: "pair", Model: "engine", Brief: "Make a page."}).ID
	firstJob := waitJob(t, o, id, "waiting")
	first := o.Snapshot(ownerDevice).Decisions[0]
	if !strings.Contains(first.Title, "manual") || !strings.Contains(firstJob.Result, "Manual checks") {
		t.Fatal(first.Title)
	}
	approve := false
	act(t, o, Action{Action: "decide", ID: first.ID, Approve: &approve, Text: "Make that heading smaller"})
	act(t, o, Action{Action: "resume", Job: id})
	updated := waitJob(t, o, id, "waiting")
	if calls.Load() != 6 || updated.Spent != 132 || len(updated.Artifacts) <= len(firstJob.Artifacts) {
		t.Fatal("stale delivery", updated.Spent, calls.Load())
	}
}

func TestCodePricedProfileNoAutomaticRetry(t *testing.T) {
	o := office(t)
	var calls atomic.Int32
	addLoopback(t, o, "limited", func(w http.ResponseWriter, r *http.Request) { calls.Add(1); answer(w, "missing files") })
	p := *o.d.profile("limited")
	p.OutputPrice = 10
	act(t, o, Action{Action: "profile", Profile: &p})
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Preset: "pair", Model: "limited", Brief: "Produce a patch."}).ID
	got := waitJob(t, o, id, "failed")
	if calls.Load() != 1 || got.Spent != 22 || got.Estimate <= 0 {
		t.Fatalf("attempts %d, tokens %d, cost %f", calls.Load(), got.Spent, got.Estimate)
	}
}
