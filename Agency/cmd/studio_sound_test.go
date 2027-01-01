package cmd

import (
	"context"
	"github.com/ETEllis/teamcode/internal/studio"
	"testing"
)

func TestTerminalFeedbackIsDeliberate(t *testing.T) {
	old := studio.State{Rev: 12, Jobs: []studio.Job{{ID: "test", Status: "running"}}}
	next := studio.State{Rev: 13, Jobs: []studio.Job{{ID: "test", Status: "done"}}}
	if transitionSound(studio.State{}, next) != "" || transitionSound(next, next) != "" || transitionSound(old, next) != "complete" {
		t.Fatal("initial, repeated or current snapshot sound")
	}
	next.Decisions = []studio.Decision{{ID: "new", Status: "pending"}}
	if transitionSound(old, next) != "review" {
		t.Fatal("pending decision must take precedence")
	}
	m := studioTUI{ctx: context.Background()}
	if m.cue("complete") != nil || m.line("/sound on") == nil || !m.sound || m.line("/sound off") != nil || m.sound {
		t.Fatal("opt-in")
	}
	for _, k := range []string{"select", "switch", "send", "step", "review", "complete", "attention", "lift", "dock"} {
		data, err := studio.Cue(k)
		if err != nil || len(data) < 100 || string(data[:4]) != "RIFF" || string(data[8:12]) != "WAVE" {
			t.Fatal("missing cue", k)
		}
	}
	if _, err := studio.Cue("../private"); err == nil {
		t.Fatal("only packaged cues can play")
	}
}
