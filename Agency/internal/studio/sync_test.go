package studio

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

func fromWire(t *testing.T, src *Office, room string) changeSet {
	t.Helper()
	packet, err := src.exportRoom(room)
	if err != nil {
		t.Fatal(err)
	}
	b, err := json.Marshal(packet)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(b), "PRIVATE-NOTE") || strings.Contains(string(b), "private-credential") || strings.Contains(string(b), src.owner) {
		t.Fatal("transfer crossed the room's data boundary")
	}
	var out changeSet
	if err = json.Unmarshal(b, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func TestTwoOfficesAndConflict(t *testing.T) {
	local := office(t)
	peer := office(t)
	act(t, local, Action{Action: "message", Room: "desk", Text: "PRIVATE-NOTE"})
	act(t, local, Action{Action: "pair", Name: "private-credential"})
	run := act(t, local, Action{Action: "run", Brief: "Build checkout", Preset: "checkout"}).ID
	room := local.d.job(run).Room
	act(t, local, Action{Action: "pause", Job: run})
	sync := func(a, b *Office) {
		t.Helper()
		reply, err := b.merge(room, fromWire(t, a, room))
		if err != nil {
			t.Fatal(err)
		}
		t.Logf("%s to %s · %s", a.d.Node[:6], b.d.Node[:6], reply.Text)
	}
	sync(local, peer)
	if _, err := peer.Action(context.Background(), ownerDevice, Action{Action: "resume", Job: run}, ""); err == nil {
		t.Fatal("replica could run an unassigned job")
	}
	act(t, local, Action{Action: "revise", Job: run, Brief: "Keep single-tap checkout"})
	act(t, peer, Action{Action: "revise", Job: run, Brief: "Offer two payment options"})
	act(t, peer, Action{Action: "message", Room: room, Text: "Check with the owner."})
	sync(peer, local)
	if local.d.Competing[run].Job.Brief != "Offer two payment options" || local.d.job(run).Status != "paused" {
		t.Fatal("lost a competing edit")
	}
	if _, err := local.Action(context.Background(), ownerDevice, Action{Action: "resume", Job: run}, ""); err == nil {
		t.Fatal("allowed execution with conflict")
	}
	act(t, local, Action{Action: "resolve", Job: run, Target: "current", Text: "One tap remains the goal"})
	act(t, local, Action{Action: "transfer", Job: run, Target: peer.d.Node})
	sync(local, peer)
	if peer.d.job(run).Home == peer.d.Node || peer.d.job(run).TransferTo != peer.d.Node {
		t.Fatal("acquired before release")
	}
	sync(peer, local)
	if local.d.job(run).Home != peer.d.Node || local.d.job(run).TransferTo != "" {
		t.Fatal("acknowledgement did not release the assignment")
	}
	sync(local, peer)
	if peer.d.job(run).Brief != "Keep single-tap checkout" || peer.d.job(run).Home != peer.d.Node {
		t.Fatal("resolution or owner lost")
	}
	if _, err := local.Action(context.Background(), ownerDevice, Action{Action: "resume", Job: run}, ""); err == nil {
		t.Fatal("two execution hosts")
	}
	if err := peer.Start(); err != nil {
		t.Fatal(err)
	}
	act(t, peer, Action{Action: "resume", Job: run})
	waitJob(t, peer, run, "done")
	sync(peer, local)
	count := len(local.history)
	sync(peer, local)
	if count != len(local.history) {
		t.Fatal("duplicate event on reconnect")
	}
	got := local.d.job(run)
	if got.Status != "done" || len(got.Artifacts) < 5 {
		t.Fatal("did not receive verified work")
	}
	for _, a := range got.Artifacts {
		b, err := local.content(a.ID)
		if err != nil || digest(b) != a.SHA256 {
			t.Fatal("bad replicated artifact")
		}
	}
	bad := fromWire(t, peer, room)
	bad.Files[got.Artifacts[0].ID] = []byte("corrupt")
	if _, err := local.merge(room, bad); err == nil {
		t.Fatal("accepted corrupt artifact")
	}
	t.Logf("Recovered %d artifacts, %d events after duplicate replay", len(got.Artifacts), count)
}
