package studio

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"slices"
	"strings"
)

var errEquivalent = errors.New("already synchronized")

func (t *txn) offer(j *Job, target string) error {
	if j.Home != t.Node || j.Room == "desk" {
		return denied
	}
	if _, ok := t.Competing[j.ID]; ok {
		return conflict
	}
	if target == "cancel" {
		if j.TransferTo == "" {
			return errors.New("no pending offer to cancel")
		}
		j.TransferTo = ""
		j.TransferID = ""
		j.Revision++
		t.emit(Event{Job: j.ID, Kind: "transfer-cancelled", Actor: "user", Text: "Offer cancelled before relinquishing execution. Review before resuming here."})
		return nil
	}
	if target == "" || target == t.Node || t.RoomPeers[j.Room] != target {
		return errors.New("synchronize this project with the destination first, then use its verified node ID")
	}
	if j.TransferTo != "" {
		if j.TransferTo == target {
			return nil
		}
		return conflict
	}
	status := j.Status
	if status == "running" || status == "queued" {
		status = "paused"
	}
	t.stop(j, status)
	j.TransferTo = target
	j.TransferID = newID()
	t.emit(Event{Job: j.ID, Kind: "offer", Actor: "user", Target: target, Text: "Paused for transfer. The other office must acknowledge this checkpoint."})
	return nil
}

func (t *txn) acceptEdit(j *Job, in Job) {
	t.supersede(j.ID)
	t.stop(j, "paused")
	j.Goals = append(j.Goals, in.Brief)
	j.Brief = in.Brief
	j.Title = short(strings.Join(strings.Fields(in.Brief), " "), 76)
	j.Progress = 0
	j.Step = 0
	j.Result = ""
	j.Ticket = ""
	t.Tasks[j.ID] = resetWork(t.Tasks[j.ID])
}

// Acknowledgment is the receiving office's durable echo of the offered snapshot.
// Neither a job identifier nor a model-provided statement can release authority.
func (t *txn) acknowledge(old *Job, peer string, v frame) (bool, error) {
	if old.Home != t.Node || old.TransferTo != peer || old.TransferID == "" || v.Job.TransferTo != peer || v.Job.TransferID != old.TransferID || !maps.Equal(t.Clocks[old.ID], v.Version) {
		return false, nil
	}
	expected := wireFrame(t.frame(*old))
	left, _ := json.Marshal(expected.Job)
	right, _ := json.Marshal(v.Job)
	if !bytes.Equal(left, right) || !maps.Equal(v.Steps, expected.Steps) || !slices.Equal(v.Decisions, expected.Decisions) {
		return false, errors.New("peer acknowledged a different checkpoint")
	}
	old.Home = peer
	old.TransferTo = ""
	old.Revision++
	t.emit(Event{Job: old.ID, Actor: "system", Target: peer, Kind: "transfer", Text: "Checkpoint acknowledged. Execution released to the destination."})
	return true, nil
}

func (o *Office) merge(room string, x changeSet) (Reply, error) {
	var result Reply
	if err := x.validate(room); err != nil {
		return result, err
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	if x.Node == o.d.Node {
		return result, errors.New("the source and target offices are the same")
	}
	if x.Recipient != "" && x.Recipient != o.d.Node {
		return result, errors.New("destination changed, verify the node ID")
	}
	if id := o.d.RoomPeers[room]; id != "" && id != x.Node {
		return result, errors.New("wrong peer for this room")
	}
	known := make(map[string]Event, len(o.history))
	for _, e := range o.history {
		known[e.ID] = e
	}
	added, conflicts := 0, 0
	err := o.changeLocked(func(t *txn) error {
		t.imported = map[string]bool{}
		changed := t.RoomPeers[room] == ""
		t.RoomPeers[room] = x.Node
		if t.room(room) == nil {
			r := x.Room
			r.Members = []string{"owner"}
			t.ContactHome[room] = x.Node
			t.Rooms = append(t.Rooms, r)
			changed = true
		}
		// Cache the local manifest before any replacement can obscure a collision.
		type existing struct {
			room string
			file Artifact
		}
		knownFiles := map[string]existing{}
		for _, j := range t.Jobs {
			for _, a := range j.Artifacts {
				knownFiles[a.ID] = existing{j.Room, a}
			}
		}
		skipped := map[string]bool{}
		for _, v := range x.Jobs {
			j := v.Job
			id := j.ID
			if j.Home != t.Node && j.Home != x.Node || j.TransferTo != "" && j.TransferTo != x.Node && j.TransferTo != t.Node {
				return errors.New("unknown execution host")
			}
			old := t.job(id)
			if old != nil && old.Room != room {
				return errors.New("job id collision")
			}
			if v.Version[t.Node] > t.Clocks[id][t.Node] {
				return errors.New("peer refers to an unknown local checkpoint")
			}
			if old == nil && j.Home != x.Node {
				return errors.New("cannot create a new local execution owner from imported data")
			}
			if old != nil {
				if ok, e := t.acknowledge(old, x.Node, v); e != nil {
					return e
				} else if ok {
					added++
					continue
				}
				current := t.Clocks[id]
				if current.covers(v.Version) {
					continue
				}
				if _, pending := t.Competing[id]; pending {
					skipped[id] = true
					conflicts++
					continue
				}
				if old.Home != j.Home {
					// Only an offer actually stored here can confer execution. If the
					// final reply was lost, the committed grant is safe to replay.
					if old.Home != x.Node || old.TransferTo != t.Node || old.TransferID == "" || old.TransferID != j.TransferID || j.Home != t.Node || j.TransferTo != "" || !v.Version.covers(current) {
						return errors.New("unrecognized transfer grant")
					}
				} else if old.Home == t.Node {
					// The peer is allowed to propose a new brief, never to set local
					// status, budget, ownership, credentials, agent permissions or files.
					if j.TransferTo != "" || strings.TrimSpace(j.Brief) == "" || len(j.Brief) > 64000 {
						return errors.New("invalid offline edit")
					}
					if !v.Version.covers(current) || old.TransferTo != "" {
						old.TransferTo = ""
						old.TransferID = ""
						t.Competing[id] = v
						t.stop(old, "paused")
						t.emit(Event{Job: id, Actor: "system", Kind: "conflict", Text: "Both hosts edited this assignment. Review the two revisions before resuming."})
						conflicts++
						changed = true
					} else {
						t.acceptEdit(old, j)
						t.Clocks[id] = current.union(v.Version)
						t.emit(Event{Job: id, Actor: "system", Kind: "checkpoint", Text: "Received a revised brief. Review it here before execution."})
						added++
					}
					continue
				} else if !v.Version.covers(current) {
					// A passive host must keep its edit intact until the execution
					// owner gets to compare both branches in the reverse exchange.
					skipped[id] = true
					continue
				}
				t.cancel = append(t.cancel, id)
			}
			for _, a := range j.Artifacts {
				if f, ok := knownFiles[a.ID]; ok {
					if f.room != room || f.file != a {
						return errors.New("artifact id collision")
					}
				} else {
					knownFiles[a.ID] = existing{room, a}
					t.content[a.ID] = x.Files[a.ID]
				}
			}
			for _, d := range v.Decisions {
				if dd := t.decision(d.ID); dd != nil && dd.Job != id {
					return errors.New("decision id collision")
				}
			}
			if old != nil {
				for _, a := range old.Artifacts {
					if !slices.Contains(v.Job.Artifacts, a) {
						return errors.New("incoming revision would discard historical evidence")
					}
				}
			}
			t.imported[id] = true
			t.adopt(t.restrictFrame(v))
			added++
		}
		for _, e := range x.Events {
			if prior, ok := known[e.ID]; ok {
				e.Seq = prior.Seq
				if e != prior {
					return errors.New("event id collision")
				}
				continue
			}
			if skipped[e.Job] {
				continue
			}
			if e.Origin != x.Node {
				return errors.New("unrecognized event origin")
			}
			if e.Artifact != "" {
				j := t.job(e.Job)
				if j == nil || !slices.ContainsFunc(j.Artifacts, func(a Artifact) bool { return a.ID == e.Artifact }) {
					return errors.New("event not bound to the active history")
				}
			}
			e.Seq = 0
			t.events = append(t.events, e)
			known[e.ID] = e
		}
		result = Reply{ID: t.Node, Rev: t.Rev + 1, Text: fmt.Sprintf("%d jobs reconciled, %d conflicts", added, conflicts)}
		if !changed && added == 0 && len(t.events) == 0 {
			result.Rev = t.Rev
			return errEquivalent
		}
		return nil
	})
	if errors.Is(err, errEquivalent) {
		err = nil
	}
	return result, err
}
