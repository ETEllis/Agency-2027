package studio

import (
	"context"
	"strings"
	"testing"
	"time"
)

func TestBoundTriggersQuietHoursAndChildren(t *testing.T) {
	o := office(t)
	// A project cannot be awakened by activity in another room, by editing an
	// unrelated schedule, or by replaying a message that preceded this grant.
	act(t, o, Action{Action: "message", Room: "desk", Text: "historic"})
	invalid := Schedule{Name: "invalid", Brief: "Check", Trigger: "message"}
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "schedule", Schedule: &invalid}, ""); err == nil {
		t.Fatal("unbound event trigger")
	}
	sc := Schedule{Name: "Inbox", Room: "desk", Brief: "Report that intake needs review", Trigger: "inbound", QuietStart: "22:00", QuietEnd: "07:00", Zone: "UTC", Notify: "decisions"}
	parent := act(t, o, Action{Action: "schedule", Schedule: &sc}).ID
	other := act(t, o, Action{Action: "room", Name: "Other", Kind: "private"}).ID
	at := time.Date(2027, time.January, 1, 12, 0, 0, 0, time.UTC)
	for _, event := range []Event{{Room: "desk", Kind: "message", Text: "contact.received"}, {Room: other, Kind: "contact.received"}, {Room: "desk", Kind: "contact.received"}, {Room: "desk", Actor: leader, Kind: "contact.verified", Cause: "remote-audit", Origin: "remote"}} {
		if err := o.change(func(t *txn) error { t.emit(event); return nil }); err != nil {
			t.Fatal(err)
		}
		o.tick(at)
		if len(o.d.Jobs) != 0 {
			t.Fatal("unrelated wake")
		}
	}
	child := Schedule{Name: "After", Parent: parent, Brief: "Review results"}
	id := act(t, o, Action{Action: "schedule", Schedule: &child}).ID
	if o.d.schedule(id).Room != "desk" {
		t.Fatal("parent scope lost")
	}
	if err := o.change(func(t *txn) error {
		t.emit(Event{Room: "desk", Actor: leader, Kind: "contact.verified", Cause: "verified-audit", Text: "NEVER DISPLAY AS COMMAND", At: at.Add(-24 * time.Hour).Format(time.RFC3339)})
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	o.tick(at.Add(-10 * time.Hour))
	if len(o.d.Jobs) != 0 {
		t.Fatal("interrupted during quiet hours")
	}
	o.tick(at)
	o.tick(at)
	if len(o.d.Jobs) != 1 || o.d.Jobs[0].Brief != sc.Brief || strings.Contains(o.d.Jobs[0].Brief, "NEVER") {
		t.Fatal("inbound routing", o.d.Jobs)
	}
	if err := o.change(func(t *txn) error {
		j := &t.Jobs[0]
		j.Status = "done"
		t.emit(Event{Job: j.ID, Kind: "complete"})
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	o.tick(at)
	o.tick(at.Add(time.Minute))
	if len(o.d.Jobs) != 2 || o.d.Jobs[1].Source != "schedule/"+id {
		t.Fatal("unexpected recursive wake")
	}
	bad := *o.d.schedule(parent)
	bad.Parent = id
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "schedule", Schedule: &bad}, ""); err == nil {
		t.Fatal("accepted parent cycle")
	}
}

func TestAdoptionRequiresReviewedVersions(t *testing.T) {
	o := office(t)
	id := act(t, o, Action{Action: "run", Brief: "Review", Preset: "director"}).ID
	act(t, o, Action{Action: "pause", Job: id})
	alt := act(t, o, Action{Action: "branch", Job: id, Brief: "Branch", Preset: "solo"}).ID
	if err := o.change(func(t *txn) error {
		p, c := t.job(id), t.job(alt)
		p.Result = "Original"
		c.Result = "Revised"
		c.Status = "done"
		t.file(c, "accepted.md", "text/plain", []byte("revised result"))
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	yes := true
	choice := Action{Action: "adopt", Job: alt, Approve: &yes, Version: o.d.job(alt).Revision, ParentVersion: o.d.job(id).Revision + 1}
	if _, err := o.Action(context.Background(), ownerDevice, choice, ""); err != conflict {
		t.Fatal(err)
	}
	choice.ParentVersion--
	act(t, o, choice)
	p := o.d.job(id)
	if p.Adopted != alt || p.Result != "Revised" || p.Status != "done" || len(p.Artifacts) != 2 {
		t.Fatal(p)
	}
	b, err := o.verifiedContent(*p, p.Artifacts[0].ID)
	if err != nil || string(b) != "Original" {
		t.Fatal(err)
	}
}
