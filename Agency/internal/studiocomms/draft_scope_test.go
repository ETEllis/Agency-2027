package studiocomms

import (
	"context"
	"net/http"
	"testing"
)

func TestDraftScopeRejectsLegacyAndSandboxReceipts(t *testing.T) {
	s := service(t, callbacks())
	identity := id(t, s, "email", false)
	simulated := act(t, s, command{Action: "simulate", Identity: identity, From: "reader@example.net", Text: "Practice"})
	sandboxGrant := grant(t, s, identity, "email", true)
	if _, status := s.DraftScope(context.Background(), simulated, sandboxGrant, "Practice", false); status != http.StatusForbidden {
		t.Fatal("simulation granted real intake authority")
	}
	settings(t, s, true, 4)
	g := grant(t, s, identity, "email", false)
	message, err := s.receive(context.Background(), arrival{ID: "relay:example", From: "reader@example.net", To: "office@example.com", Text: "Selected text", Channel: "email"})
	if err != nil {
		t.Fatal(err)
	}
	if _, status := s.DraftScope(context.Background(), message, g, "Selected", false); status != 200 {
		t.Fatal(status)
	}
	for i := range s.store.Audit {
		if s.store.Audit[i].MessageID == message {
			s.store.Audit[i].Verified = false
			s.store.Audit[i].MessageID = ""
		}
	}
	if _, status := s.DraftScope(context.Background(), message, g, "Selected", true); status != http.StatusForbidden {
		t.Fatal("an older receipt without a verification marker authorized inference")
	}
}
