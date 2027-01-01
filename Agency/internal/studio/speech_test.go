package studio

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
)

func TestAutomaticTurnRechecksEvenAnOwnersRoute(t *testing.T) {
	o := office(t)
	ctx := context.WithValue(context.Background(), authKey{}, ownerDevice)
	stream := o.voiceStream(true)
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		w.WriteHeader(http.StatusServiceUnavailable)
	}))
	defer server.Close()
	for _, profile := range []Profile{
		{ID: "turn", Local: false},
		{ID: "turn", Local: true, OutputPrice: 1},
		{ID: "turn", Local: true, InputPrice: 1},
	} {
		profile.Provider, profile.BaseURL, profile.Model = "compatible", server.URL, "fixture"
		o.mu.Lock()
		o.d.LocalOnly = false
		o.d.Profiles = []Profile{profile}
		o.mu.Unlock()
		err := stream(ctx, "turn", "test", "private utterance", func(string) error { return nil })
		if !errors.Is(err, denied) || calls.Load() != 0 {
			t.Fatalf("unauthorized route: %v (%d calls)", err, calls.Load())
		}
	}
}
