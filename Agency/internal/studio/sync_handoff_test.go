package studio

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

func syncLeg(t *testing.T, from, to *Office, room string) Reply {
	t.Helper()
	packet := fromWire(t, from, room)
	packet.Recipient = to.d.Node
	r, err := to.merge(room, packet)
	if err != nil {
		t.Fatal(err)
	}
	return r
}
func syncPair(t *testing.T) (a, b *Office, room, id string) {
	t.Helper()
	a = office(t)
	b = office(t)
	id = act(t, a, Action{Action: "run", Brief: "Keep existing work", Preset: "research"}).ID
	act(t, a, Action{Action: "pause", Job: id})
	room = a.d.job(id).Room
	syncLeg(t, a, b, room)
	syncLeg(t, b, a, room)
	return
}
func shouldRefuse(t *testing.T, o *Office, a Action) {
	t.Helper()
	if _, e := o.Action(context.Background(), ownerDevice, a, ""); e == nil {
		t.Fatalf("unexpected permission for %s", a.Action)
	}
}

func TestSyncTransferInterruptedBeforeAndAfterCommit(t *testing.T) {
	a, b, room, id := syncPair(t)
	shouldRefuse(t, a, Action{Action: "transfer", Job: id, Target: "unknown"})
	if a.d.job(id).Home != a.d.Node || a.d.job(id).TransferTo != "" {
		t.Fatal("mistyped target stranded a job")
	}
	offer := Action{Action: "transfer", Job: id, Target: b.d.Node}
	act(t, a, offer)
	first := a.d.job(id).TransferID
	if first == "" || a.d.job(id).Home != a.d.Node {
		t.Fatal("source relinquished before acknowledgement")
	}
	shouldRefuse(t, a, Action{Action: "resume", Job: id})
	syncLeg(t, a, b, room)
	oldReceipt := fromWire(t, b, room)
	shouldRefuse(t, b, Action{Action: "resume", Job: id})
	shouldRefuse(t, b, Action{Action: "revise", Job: id, Brief: "race"})
	act(t, a, Action{Action: "transfer", Job: id, Target: "cancel"})
	act(t, a, offer)
	if _, err := a.merge(room, oldReceipt); err != nil {
		t.Fatal(err)
	}
	if a.d.job(id).Home != a.d.Node || a.d.job(id).TransferID == first {
		t.Fatal("stale acknowledgement granted new transfer")
	}
	syncLeg(t, a, b, room)
	altered := fromWire(t, b, room)
	altered.Jobs[0].Job.Brief = "changed receipt"
	if _, e := a.merge(room, altered); e == nil {
		t.Fatal("accepted a modified checkpoint")
	}
	// Crash the destination after it persisted the checkpoint but before it echoed it.
	dir := b.dir
	if err := b.Close(); err != nil {
		t.Fatal(err)
	}
	restarted, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer restarted.Close()
	b = restarted
	syncLeg(t, b, a, room)
	if a.d.job(id).Home != b.d.Node || b.d.job(id).Home != a.d.Node {
		t.Fatal("uncertain release should leave no active executor")
	}
	shouldRefuse(t, a, Action{Action: "transfer", Job: id, Target: "cancel"})
	shouldRefuse(t, b, Action{Action: "resume", Job: id})
	// Drop the committed reply and reconnect with a duplicate acknowledgment.
	syncLeg(t, b, a, room)
	syncLeg(t, a, b, room)
	if b.d.job(id).Home != b.d.Node || b.d.job(id).Status != "paused" || b.d.job(id).TransferTo != "" {
		t.Fatal("grant lost after reconnect")
	}
	act(t, b, Action{Action: "resume", Job: id})
	shouldRefuse(t, a, Action{Action: "resume", Job: id})
	before := b.d.Rev
	syncLeg(t, a, b, room)
	if b.d.Rev != before {
		t.Fatal("replay changed the destination")
	}
}

func TestSyncInterleavedOfferKeepsBothEdits(t *testing.T) {
	a, b, room, id := syncPair(t)
	act(t, b, Action{Action: "revise", Job: id, Brief: "Revised on the peer"})
	act(t, a, Action{Action: "transfer", Job: id, Target: b.d.Node})
	syncLeg(t, a, b, room)
	if b.d.job(id).Brief != "Revised on the peer" || b.d.job(id).TransferTo != "" {
		t.Fatal("offer overwrote offline edit")
	}
	syncLeg(t, b, a, room)
	if a.d.Competing[id].Job.Brief != "Revised on the peer" || a.d.job(id).TransferTo != "" || a.d.job(id).Home != a.d.Node {
		t.Fatal("conflict did not withdraw the offer")
	}
	other := act(t, a, Action{Action: "run", Brief: "Unrelated", Room: room, Preset: "solo"}).ID
	syncLeg(t, a, b, room)
	if b.d.job(other) == nil {
		t.Fatal("unrelated work was blocked by a conflict")
	}
	act(t, a, Action{Action: "resolve", Job: id, Target: "incoming"})
	syncLeg(t, a, b, room)
	if a.d.job(id).Brief != "Revised on the peer" || b.d.job(id).Brief != a.d.job(id).Brief || b.d.job(id).Home != a.d.Node {
		t.Fatal("incorrect resolution")
	}
	act(t, a, Action{Action: "transfer", Job: id, Target: b.d.Node})
	syncLeg(t, a, b, room)
	syncLeg(t, b, a, room)
	syncLeg(t, a, b, room)
	if b.d.job(id).Home != b.d.Node {
		t.Fatal("unable to complete after conflict resolution")
	}
}

func TestSyncFileAndRoomIsolation(t *testing.T) {
	a, b, room, id := syncPair(t)
	other := act(t, a, Action{Action: "run", Brief: "Other project", Room: room, Preset: "solo"}).ID
	var artifact, event string
	if err := a.change(func(tx *txn) error {
		f := tx.file(tx.job(id), "sources.json", "application/json", []byte("{}"))
		artifact = f.ID
		event = tx.emit(Event{Job: id, Actor: "user", Kind: "artifact", Text: "Selected sources", Artifact: artifact})
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	branch := act(t, a, Action{Action: "branch", Job: id, Cause: event}).ID
	changes := map[string]func(*changeSet){
		"wrong room": func(x *changeSet) { x.Events[0].Room = "desk" },
		"wrong job": func(x *changeSet) {
			for n, e := range x.Events {
				if e.ID == event {
					x.Events[n].Job = other
				}
			}
		},
		"no job": func(x *changeSet) {
			for n, e := range x.Events {
				if e.ID == event {
					x.Events[n].Job = ""
				}
			}
		},
		"branch pointer": func(x *changeSet) {
			for n, e := range x.Jobs {
				if e.Job.ID == branch {
					x.Jobs[n].Steps["view.missing"] = "1"
				}
			}
		},
		"source pointer": func(x *changeSet) { x.Jobs[1].Steps["sources"] = artifact },
		"test pointer":   func(x *changeSet) { x.Jobs[0].Steps["codeFiles"] = artifact },
		"wrong target":   func(x *changeSet) { x.Recipient = "unknown-office" },
		"other source":   func(x *changeSet) { x.Node = "not-the-bound-sender" },
		"modified bytes": func(x *changeSet) { x.Files[artifact] = []byte("bad") },
		"extra file":     func(x *changeSet) { x.Files["unexpected"] = []byte("nothing") },
	}
	for name, tamper := range changes {
		t.Run(name, func(t *testing.T) {
			x := fromWire(t, a, room)
			tamper(&x)
			before := b.d.Rev
			if _, err := b.merge(room, x); err == nil || b.d.Rev != before {
				t.Fatal("invalid packet mutated the office")
			}
		})
	}
	syncLeg(t, a, b, room)
	child := b.d.job(branch)
	if child == nil || len(child.Artifacts) == 0 || child.Artifacts[0].ID != artifact {
		t.Fatal("branch lost authorized files")
	}
	if _, err := b.content(artifact); err != nil {
		t.Fatal(err)
	}
}

func TestSyncPeerDoesNotAcquireLiveCredentials(t *testing.T) {
	a, b, room, id := syncPair(t)
	if err := a.change(func(tx *txn) error {
		p := tx.Runs[id]
		agent := &p.Roles[0].Partners[0]
		agent.MCP = []string{"private-credential"}
		agent.Plugins = []string{"private-credential"}
		agent.Model = "private-credential"
		agent.Voice = "private-credential"
		agent.Tools = append(agent.Tools, "send")
		tx.Runs[id] = p
		tx.Tasks[id]["sources"] = ""
		tx.emit(Event{Job: id, Kind: "checkpoint", Actor: "system", Text: "test"})
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	x := fromWire(t, a, room)
	data, _ := json.Marshal(x)
	if strings.Contains(string(data), "private-credential") {
		t.Fatal("credential left the source")
	}
	if _, err := b.merge(room, x); err != nil {
		t.Fatal(err)
	}
	ag := b.d.Runs[id].people()[0]
	if len(ag.MCP) > 0 || len(ag.Plugins) > 0 || ag.Memory != "job" || ag.Model != "" || strings.Contains(strings.Join(ag.Tools, " "), "send") {
		t.Fatal("authority crossed hosts")
	}
	if len(b.d.room(room).Members) != 1 {
		t.Fatal("source devices acquired access on target")
	}
}

func TestSyncOutstandingDecision(t *testing.T) {
	a, b, room, id := syncPair(t)
	d := act(t, a, Action{Action: "challenge", Job: id, Text: "New facts", Brief: "Amended goal"}).ID
	act(t, a, Action{Action: "transfer", Job: id, Target: b.d.Node})
	syncLeg(t, a, b, room)
	yes := true
	decision := Action{Action: "decide", ID: d, Approve: &yes}
	shouldRefuse(t, a, decision)
	shouldRefuse(t, b, decision)
	syncLeg(t, b, a, room)
	syncLeg(t, a, b, room)
	act(t, b, decision)
	shouldRefuse(t, b, decision)
	syncLeg(t, b, a, room)
	if a.d.decision(d).Status != "approved" || a.d.job(id).Brief != "Amended goal" {
		t.Fatal("decision did not return")
	}
}
