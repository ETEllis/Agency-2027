package studio

import (
	"errors"
	"slices"
)

// Accept a finished alternative as the selected result without rewriting the
// past. The parent and its original artifacts remain available for comparison.
func (t *txn) adoptResult(a Action, dev Device, r *Reply) error {
	if !dev.Owner || a.Approve == nil || !*a.Approve {
		return denied
	}
	child := t.job(a.Job)
	if child == nil || child.Parent == "" {
		return missing
	}
	parent := t.job(child.Parent)
	if parent == nil || parent.Room != child.Room {
		return denied
	}
	if child.Status != "done" || child.Revision != a.Version || parent.Revision != a.ParentVersion || parent.Adopted == child.ID {
		return conflict
	}
	for _, j := range []*Job{parent, child} {
		if j.Home != t.Node || j.TransferTo != "" || j.Status == "running" || j.Status == "queued" || j.Status == "waiting" {
			return errors.New("pause both local branches and resolve pending decisions before adoption")
		}
		if _, ok := t.Competing[j.ID]; ok {
			return conflict
		}
	}
	if parent.Adopted == "" {
		receipt := t.file(parent, "previous-result.txt", "text/plain", []byte(parent.Result))
		t.emit(Event{Job: parent.ID, Actor: dev.ID, Kind: "checkpoint", Text: "Saved the prior result before adopting a branch", Artifact: receipt.ID})
	}
	parent.Adopted = child.ID
	parent.Result = child.Result
	parent.Status = "done"
	parent.Progress = 100
	parent.Revision++
	for _, file := range child.Artifacts {
		if !slices.ContainsFunc(parent.Artifacts, func(prior Artifact) bool { return prior.ID == file.ID }) {
			parent.Artifacts = append(parent.Artifacts, file)
		}
	}
	t.emit(Event{Job: parent.ID, Kind: "adopt", Actor: dev.ID, Target: leader, Text: "Selected branch " + child.Title + " · " + a.Text, Cause: a.Cause})
	r.ID = parent.ID
	return nil
}
