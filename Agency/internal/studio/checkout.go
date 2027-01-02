package studio

import (
	"archive/zip"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"time"
)

// All code run by the rehearsal is bundled with Agency. No brief text, imported
// template, model output, configuration or uploaded file becomes executable.
const checkoutDraft = `package checkout

type Order struct { Cents, Taps int; Committed bool }

// The draft left stacking undefined.
func Buy(price int, discounts []int, consent bool) Order {
 if !consent || price < 0 { return Order{} }
 saving := 0
 for _, d := range discounts {
  if d > 0 { saving += d }
 }
 return Order{max(0, price-saving), 1, true}
}
`
const checkoutTest = `package checkout

import "testing"

func TestOneTap(t *testing.T) {
 for i:=0; i<15; i++ {
  got:=Buy(1000+i, []int{i}, true)
  if got.Cents!=1000 || got.Taps!=1 || !got.Committed { t.Fatal(i,got) }
 }
}
func TestConsent(t *testing.T) {
 if got:=Buy(1000, nil, false); got.Committed || got.Taps!=0 {t.Fatal(got)}
}
`
const regression = `
func TestBestSingleDiscount(t *testing.T) {
 for _,tc:=range []struct{ offers []int; want int }{
  {[]int{100,200},800},{[]int{200,100},800},{[]int{100,100},900},
  {[]int{-2,0},1000},{[]int{1300},0},{nil,1000},
 } {
  got:=Buy(1000,tc.offers,true)
  if got.Cents!=tc.want || got.Taps!=1 || !got.Committed{
    t.Fatalf("offers %v: paid %d, want %d, taps %d",tc.offers,got.Cents,tc.want,got.Taps)
  }
 }
}
`
const checkoutMod = "module example.org/agency-checkout\n\ngo 1.24\n"

func bundledChecks() bool {
	if runtime.GOOS == "js" || runtime.GOOS == "ios" || runtime.GOOS == "android" {
		return true
	}
	_, err := exec.LookPath("go")
	return err != nil
}
func fixtureTest(ctx context.Context, dir, source, tests string) (string, error) {
	if bundledChecks() {
		return evaluateCheckout(ctx, source, tests)
	}
	for file, data := range map[string]string{"go.mod": checkoutMod, "checkout.go": source, "checkout_test.go": tests} {
		if err := os.WriteFile(filepath.Join(dir, file), []byte(data), 0600); err != nil {
			return "", err
		}
	}
	ctx, cancel := context.WithTimeout(ctx, 90*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "go", "test", "-p=1", "-v", "-count=1", ".")
	cmd.Dir = dir
	for _, key := range []string{"PATH", "HOME", "TMPDIR", "GOCACHE", "GOTMPDIR", "GOPATH", "GOROOT", "GOMEMLIMIT", "SystemRoot", "USERPROFILE", "LOCALAPPDATA", "TEMP", "TMP"} {
		if value := os.Getenv(key); value != "" {
			cmd.Env = append(cmd.Env, key+"="+value)
		}
	}
	cmd.Env = append(cmd.Env, "GOWORK=off", "GOENV=off", "GOPROXY=off", "GOTOOLCHAIN=local", "CGO_ENABLED=0", "GOMAXPROCS=2")
	data, err := cmd.CombinedOutput()
	return strings.ReplaceAll(string(data), dir, "<work>"), err
}
func addZip(files map[string][]byte, order []string) ([]byte, error) {
	var buf bytes.Buffer
	writer := zip.NewWriter(&buf)
	for _, name := range order {
		f, err := writer.Create(name)
		if err != nil {
			return nil, err
		}
		if _, err = f.Write(files[name]); err != nil {
			return nil, err
		}
	}
	if err := writer.Close(); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}

func (r run) checkout() error {
	base := filepath.Join(r.o.dir, "work")
	if err := os.MkdirAll(base, 0700); err != nil {
		return err
	}
	dir, err := os.MkdirTemp(base, "rehearsal-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	// Grant exactly the role operations used here, regardless of text in the assignment.
	actors := r.team.people()
	require := func(id, op string) error {
		for _, a := range actors {
			if a.ID == id && slices.Contains(a.Tools, op) {
				return nil
			}
		}
		return fmt.Errorf("%s lacks %s permission", id, op)
	}
	ev := func(level int, kind, from, to, note string) error {
		return r.edit(func(t *txn, j *Job) error {
			j.Progress = level
			if to != "" && len(r.team.route(from, to)) == 0 {
				return errors.New("no authorized route")
			}
			e := Event{Job: j.ID, Actor: from, Target: to, Kind: kind, Text: note, Cause: t.Tasks[j.ID]["cause"]}
			t.Tasks[j.ID]["cause"] = t.emit(e)
			return nil
		})
	}
	_, j, meta := r.snapshot()
	if j.Step == 0 {
		if err = require("maker.builder", "write"); err != nil {
			return err
		}
		if err = ev(5, "route", leader, "architect.planner", "Run the one-tap checkout fixture. Preserve consent and record the discount rule."); err != nil {
			return err
		}
		if err = ev(6, "route", "architect.specifier", "maker.builder", "Check a single offer against fifteen totals and require explicit consent."); err != nil {
			return err
		}
		if err = require("challenger.tester", "test"); err != nil {
			return err
		}
		baseline, fail := fixtureTest(r.ctx, dir, checkoutDraft, checkoutTest)
		if fail != nil {
			return fmt.Errorf("baseline: %w %s", fail, baseline)
		}
		if err = r.edit(func(t *txn, j *Job) error {
			j.Progress = 34
			snap := t.file(j, "checkpoint.go", "text/plain", []byte(checkoutDraft))
			t.Tasks[j.ID]["checkpoint"] = snap.ID
			t.emit(Event{Job: j.ID, Kind: "checkpoint", Actor: "maker.builder", Target: "challenger.tester", Artifact: snap.ID, Text: "One-tap draft preserved before testing combined offers"})
			log := t.file(j, "baseline.txt", "text/plain", []byte(baseline))
			t.emit(Event{Job: j.ID, Kind: "evidence", Actor: "challenger.tester", Text: "Baseline passed including consent and 15 prices", Artifact: log.ID})
			return nil
		}); err != nil {
			return err
		}
		report, fail := fixtureTest(r.ctx, dir, checkoutDraft, checkoutTest+regression)
		if fail == nil || !strings.Contains(report, "paid 700, want 800") {
			return fmt.Errorf("expected the double-discount failure, got %v: %s", fail, report)
		}
		if err = os.RemoveAll(dir); err != nil {
			return err
		}
		if _, err = os.Stat(dir); !os.IsNotExist(err) {
			return errors.New("failed to remove disposable sandbox")
		}
		if err = r.edit(func(t *txn, j *Job) error {
			j.Progress = 27
			j.Step = 1
			log := t.file(j, "failed-test.txt", "text/plain", []byte(report))
			id := t.emit(Event{Job: j.ID, Kind: "failed", Actor: "challenger.tester", Target: "integrator.resolver", Text: "Two offers stacked. Paid 700 cents, expected 800.", Artifact: log.ID})
			t.Tasks[j.ID]["cause"] = id
			t.emit(Event{Job: j.ID, Kind: "return", Actor: "integrator.resolver", Target: "architect.planner", Text: "Integration paused. The disposable workspace was removed. Clarify which discount wins.", Cause: id})
			return nil
		}); err != nil {
			return err
		}
		if err = require("architect.planner", "spec"); err != nil {
			return err
		}
		if err = ev(27, "decision", "architect.planner", "challenger.examiner", "Fixture authority permits only the best single offer. Keep the failing case."); err != nil {
			return err
		}
		_, j, meta = r.snapshot()
	}
	saved, err := r.o.content(meta["checkpoint"])
	if err != nil || string(saved) != checkoutDraft {
		return errors.New("checkpoint missing or changed")
	}
	clean, err := os.MkdirTemp(base, "restored-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(clean)
	if err = require("maker.refiner", "write"); err != nil {
		return err
	}
	corrected := strings.Replace(strings.Replace(string(saved), "saving += d", "saving = max(saving, d)", 1), "The draft left stacking undefined.", "Apply the largest eligible discount once.", 1)
	if err = ev(54, "checkpoint", "maker.refiner", "integrator.synthesist", "Restored the draft from durable storage and rewrote the discount calculation."); err != nil {
		return err
	}
	tests := checkoutTest + regression
	report, err := fixtureTest(r.ctx, clean, corrected, tests)
	if err != nil {
		return fmt.Errorf("regression: %w %s", err, report)
	}
	if err = ev(61, "route", "integrator.synthesist", "rehearsal.stager", "Single-offer regression passed. Rehearse from the deliverable."); err != nil {
		return err
	}
	if err = require("rehearsal.stager", "test"); err != nil {
		return err
	}
	files := map[string][]byte{"go.mod": []byte(checkoutMod), "checkout.go": []byte(corrected), "checkout_test.go": []byte(tests), "proof.txt": []byte(report)}
	archive, err := addZip(files, []string{"go.mod", "checkout.go", "checkout_test.go", "proof.txt"})
	if err != nil {
		return err
	}
	reader, err := zip.NewReader(bytes.NewReader(archive), int64(len(archive)))
	if err != nil {
		return err
	}
	staged, err := os.MkdirTemp(base, "stage-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(staged)
	for _, f := range reader.File {
		data, e := reader.Open(f.Name)
		if e != nil {
			return e
		}
		b, e := io.ReadAll(data)
		data.Close()
		if e != nil || !bytes.Equal(files[f.Name], b) {
			return errors.New("package content mismatch")
		}
		files[f.Name] = b
	}
	proof, err := fixtureTest(r.ctx, staged, string(files["checkout.go"]), string(files["checkout_test.go"]))
	if err != nil {
		return fmt.Errorf("rehearsal: %w %s", err, proof)
	}
	if err = ev(94, "evidence", "rehearsal.advocate", "publisher.verifier", "A clean rehearsal passed the original single-tap requirement, consent and six discount cases."); err != nil {
		return err
	}
	if err = require("publisher.verifier", "verify"); err != nil {
		return err
	}
	return r.edit(func(t *txn, j *Job) error {
		j.Step = 2
		j.Status = "done"
		j.Progress = 100
		j.Result = "Best single discount applied. One tap, explicit consent and combined-offer regression verified. No transactions were sent."
		test := t.file(j, "rehearsal.txt", "text/plain", []byte(proof))
		receipt := "Rebuilt and tested in a fresh directory"
		if bundledChecks() {
			receipt = "Reopened the package and ran the on-device regression checks"
		}
		t.emit(Event{Job: j.ID, Kind: "evidence", Actor: "rehearsal.stager", Text: receipt, Artifact: test.ID})
		f := t.file(j, "checkout.zip", "application/zip", archive)
		t.emit(Event{Job: j.ID, Kind: "complete", Actor: "publisher.verifier", Text: j.Result, Artifact: f.ID, Cause: t.Tasks[j.ID]["cause"]})
		return nil
	})
}
