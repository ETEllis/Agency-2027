package cmd

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/ETEllis/teamcode/internal/studio"
)

func testPeer(t *testing.T) (studioClient, *atomic.Int32) {
	t.Helper()
	dir := filepath.Join(t.TempDir(), "office")
	office, err := studio.Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { office.Close() })
	key, err := os.ReadFile(filepath.Join(dir, "owner.token"))
	if err != nil {
		t.Fatal(err)
	}
	handler := office.Handler(nil)
	var writes atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/api/exchange/") {
			writes.Add(1)
		}
		handler.ServeHTTP(w, r)
	}))
	t.Cleanup(server.Close)
	return studioClient{origin: server.URL, token: strings.TrimSpace(string(key))}, &writes
}

func TestSyncVerifiedPeerAndBidirectionalHandoff(t *testing.T) {
	t.Setenv("AGENCY_REQUEST_ID", "")
	ctx := context.Background()
	a, _ := testPeer(t)
	b, writes := testPeer(t)
	ident := func(c studioClient) string {
		var v syncIdentity
		if e := c.call(ctx, "GET", "/api/exchange", nil, &v); e != nil {
			t.Fatal(e)
		}
		return v.Node
	}
	source := ident(a)
	target := ident(b)
	act := func(c studioClient, action studio.Action) string {
		v, e := c.action(ctx, action)
		if e != nil {
			t.Fatal(e)
		}
		return v.ID
	}
	room := act(a, studio.Action{Action: "room", Kind: "project", Name: "Handoff", Preset: "director"})
	id := act(a, studio.Action{Action: "run", Room: room, Brief: "Move the work"})
	if e := reconcilePair(ctx, a, b, room, "both", "not-the-destination", io.Discard); !errors.Is(e, errPeerMismatch) || writes.Load() != 0 {
		t.Fatal("disclosed to an unverified destination")
	}
	if e := reconcilePair(ctx, a, b, room, "both", target, io.Discard); e != nil {
		t.Fatal(e)
	}
	state := func(c studioClient) studio.Job {
		s, e := c.state(ctx)
		if e != nil {
			t.Fatal(e)
		}
		if len(s.Jobs) != 1 || s.Jobs[0].ID != id {
			t.Fatal("job duplication or disappearance")
		}
		return s.Jobs[0]
	}
	act(a, studio.Action{Action: "transfer", Job: id, Target: target})
	if e := reconcile(ctx, a, b, room, "push", io.Discard); e != nil {
		t.Fatal(e)
	}
	if state(a).Home != source || state(b).Home != source || state(b).TransferTo != target {
		t.Fatal("one-way sync prematurely activated the peer")
	}
	if e := reconcile(ctx, a, b, room, "both", io.Discard); e != nil {
		t.Fatal(e)
	}
	for _, c := range []studioClient{a, b} {
		j := state(c)
		if j.Home != target || j.TransferTo != "" || j.Status != "paused" {
			t.Fatal("incomplete transfer", j.Status, j.Home)
		}
	}
	act(b, studio.Action{Action: "transfer", Job: id, Target: source})
	if e := reconcile(ctx, a, b, room, "both", io.Discard); e != nil {
		t.Fatal(e)
	}
	if state(a).Home != source || state(b).Home != source {
		t.Fatal("return handoff incomplete")
	}
	other, thirdWrites := testPeer(t)
	if e := reconcile(ctx, a, other, room, "both", io.Discard); !errors.Is(e, errPeerMismatch) || thirdWrites.Load() != 0 {
		t.Fatal("disclosed to wrong bound peer")
	}
}

func TestSyncRefusesGuestAndPlainRemote(t *testing.T) {
	t.Setenv("AGENCY_REQUEST_ID", "")
	ctx := context.Background()
	a, _ := testPeer(t)
	b, writes := testPeer(t)
	room, err := a.action(ctx, studio.Action{Action: "room", Kind: "project", Name: "Never shared"})
	if err != nil {
		t.Fatal(err)
	}
	device, err := b.action(ctx, studio.Action{Action: "pair", Name: "Read only", Rooms: []string{"desk"}})
	if err != nil {
		t.Fatal(err)
	}
	b.token = device.Token
	if e := reconcile(ctx, a, b, room.ID, "both", io.Discard); e == nil || writes.Load() != 0 {
		t.Fatal("guest could receive a project")
	}
	b.origin = "http://remote.invalid"
	if e := reconcile(ctx, a, b, room.ID, "both", io.Discard); e == nil || !strings.Contains(e.Error(), "HTTPS") {
		t.Fatal("remote plain HTTP was accepted")
	}
	if e := reconcile(ctx, a, b, "desk", "both", io.Discard); e == nil {
		t.Fatal("personal desk could be transferred")
	}
}
