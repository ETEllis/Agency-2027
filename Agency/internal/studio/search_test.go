package studio

import (
	"encoding/json"
	"net/http"
	"slices"
	"strings"
	"sync"
	"testing"
	"unicode/utf8"
)

func TestSearchUsesOnlyAlreadyAuthorizedSources(t *testing.T) {
	o := office(t)
	room := act(t, o, Action{Action: "room", Name: "Contracts", Kind: "project", Preset: "research"}).ID
	secretRoom := act(t, o, Action{Action: "room", Name: "Another client", Kind: "private"}).ID
	act(t, o, Action{Action: "message", Room: secretRoom, Text: "Unrelated invoice clause 780 — must not travel"})
	note := act(t, o, Action{Action: "message", Room: room, Text: strings.Repeat("Other terms. ", 200) + "\nThe invoice clause allows 41 days."}).ID
	var mu sync.Mutex
	var calls []string
	addLoopback(t, o, "local-test", func(w http.ResponseWriter, req *http.Request) {
		var input struct{ Messages []struct{ Content string } }
		if err := json.NewDecoder(req.Body).Decode(&input); err != nil || len(input.Messages) != 2 {
			t.Error("invalid provider request")
			http.Error(w, "invalid", 400)
			return
		}
		mu.Lock()
		calls = append(calls, input.Messages[1].Content)
		mu.Unlock()
		answer(w, "Read the supplied agreement.")
	})
	if err := o.Start(); err != nil {
		t.Fatal(err)
	}
	id := act(t, o, Action{Action: "run", Room: room, Brief: "Find the invoice clause.", Model: "local-test", Preset: "research"}).ID
	waitJob(t, o, id, "done")
	mu.Lock()
	defer mu.Unlock()
	if len(calls) != 3 {
		t.Fatalf("got %d calls", len(calls))
	}
	if !strings.Contains(calls[0], "[line 2] The invoice clause allows 41 days.") {
		t.Error("missing relevant line beyond the original excerpt")
	}
	for _, call := range calls {
		if strings.Contains(call, "780") || strings.Contains(call, "must not travel") {
			t.Fatal("another room influenced this task")
		}
	}
	events := o.Snapshot(ownerDevice).Events
	if !slices.ContainsFunc(events, func(e Event) bool {
		return e.Kind == "search" && e.Job == id && e.Actor == "research.investigator" && e.Cause == note
	}) {
		t.Error("the source link was lost")
	}
}

func TestSourcePassagesRespectBoundAndSearchGrant(t *testing.T) {
	text := strings.Repeat("An unrelated clause。", 180) + "Important warranty details here."
	keys := searchTerms("What is the warranty?")
	q, line := excerpt(true, text, keys, 234)
	if !strings.Contains(q, "warranty") || line != "1" || utf8.RuneCountInString(q) > 234 {
		t.Fatalf("wrong line or size %q %s", q, line)
	}
	q, line = excerpt(false, text, keys, 234)
	if line != "" || q != short(text, 234) {
		t.Error("retrieval ran without a search grant")
	}
	q, line = excerpt(true, text, searchTerms("unmatched"), 234)
	if line != "" || q != short(text, 234) {
		t.Error("an absent source is not a match")
	}
}
func TestSpecialistsRetainTheirInstructions(t *testing.T) {
	for _, p := range presets() {
		for _, a := range p.people() {
			a.Prompt = "Operator's custom instruction."
			a.Tools = []string{"read"}
			a.Mission = "Review the revised assignment."
			sys := instructions(p.ID, a)
			if !strings.Contains(sys, a.Prompt) || !strings.Contains(sys, a.Mission) || !strings.Contains(sys, "assignment are read.") || !strings.Contains(sys, skillText(a)) {
				t.Fatalf("%s lost its identity under %s", a.ID, p.ID)
			}
		}
	}
}
