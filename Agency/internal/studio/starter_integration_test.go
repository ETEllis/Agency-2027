//go:build agencyllama && cgo

package studio

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestOfflineOrderAfterLocalInstallation(t *testing.T) {
	source := os.Getenv("AGENCY_TEST_PACKS")
	if source == "" {
		t.Skip("Requires the local test packs")
	}
	o := encryptedOffice(t)
	voice, err := o.Voice()
	if err != nil {
		t.Fatal(err)
	}
	if err = o.Start(); err != nil {
		t.Fatal(err)
	}
	pack, _ := findPack("qwen-light")
	if err = os.MkdirAll(pack.dir(o.dir), 0700); err != nil {
		t.Fatal(err)
	}
	for i, f := range pack.Files {
		if err = os.Link(filepath.Join(source, f.Name), pack.file(o.dir, i)); err != nil {
			t.Fatal(err)
		}
	}
	if err = o.installPack(context.Background(), pack, "owner", voice); err != nil {
		t.Fatal(err)
	}
	h := o.Handler(voice)
	var scan scanResult
	r := setupRequest(t, o, h, "setup/scan", "")
	if r.Code != 200 || json.Unmarshal(r.Body.Bytes(), &scan) != nil || scan.Starter.State != "ready" || !scan.LocalOnly || len(scan.Starter.Choices) < 3 {
		t.Fatal("installation did not activate local office")
	}
	job := act(t, o, Action{Action: "run", Preset: "director", Brief: "Write a warm ten word invitation to our sunset picnic"})
	result := waitJob(t, o, job.ID, "done", "failed")
	t.Logf("status %s, tokens %d, artifacts %d, answer %q", result.Status, result.Spent, len(result.Artifacts), result.Result)
	if result.Status != "done" || len(strings.Fields(result.Result)) != 10 || !strings.Contains(strings.ToLower(result.Result), "picnic") {
		t.Fatal("the assignment needs an actual ten word invitation")
	}
}
