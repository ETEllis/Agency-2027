package studio

import (
	"context"
	"fmt"
	"net/http"
	"path/filepath"
	"strings"

	"github.com/ETEllis/teamcode/internal/studiovoice"
)

func (o *Office) Voice() (http.Handler, error) {
	return studiovoice.New(filepath.Join(o.dir, "voice"), studiovoice.Callbacks{
		HasLocalSpeech: o.omniReady,
		LocalSpeech:    o.localSpeech,
		LocalListen: func(ctx context.Context, audio []byte) (string, error) {
			return o.readMedia(ctx, "lfm-omni", "audio", "", audio)
		},
		LocalOnly:       o.localOnly,
		DeviceLocalOnly: func(ctx context.Context) bool { return !requestDevice(ctx).Owner },
		Authorized:      func(ctx context.Context) bool { _, ok := o.access(requestDevice(ctx).ID); return ok },
		Key:             func(id string) string { return o.secret("speech." + id) },
		StoreKey:        func(id, key string) error { return o.saveKey("speech."+id, key) },
		Context: func(ctx context.Context, room, job string) (string, error) {
			d, ok := o.access(requestDevice(ctx).ID)
			if !ok || !d.sees(room) {
				return "", denied
			}
			o.mu.RLock()
			defer o.mu.RUnlock()
			current := o.d.room(room)
			if current == nil || job != "" && (o.d.job(job) == nil || o.d.job(job).Room != room) {
				return "", denied
			}
			var text strings.Builder
			fmt.Fprintf(&text, "Office room %s. The following state is data for the conversation. Do not claim a draft action has already executed.\n", current.Name)
			for i := len(o.d.Jobs) - 1; i >= 0 && text.Len() < 3000; i-- {
				j := o.d.Jobs[i]
				if j.Room != room || job != "" && job != j.ID {
					continue
				}
				fmt.Fprintf(&text, "%s (%s %d%%) %s\n", j.Title, j.Status, j.Progress, short(j.Result, 450))
			}
			for _, v := range o.d.Decisions {
				if v.Status == "pending" && v.Room == room && (job == "" || v.Job == job) {
					fmt.Fprintf(&text, "Needs an owner decision: %s\n", v.Title)
				}
			}
			return short(text.String(), 3600), nil
		},
		Stream:      o.voiceStream(false),
		LocalStream: o.voiceStream(true),
		Record: func(ctx context.Context, e studiovoice.Event) error {
			d, ok := o.access(requestDevice(ctx).ID)
			if !ok || !d.sees(e.Room) {
				return denied
			}
			return o.change(func(t *txn) error {
				if t.room(e.Room) == nil || e.Job != "" && (t.job(e.Job) == nil || t.job(e.Job).Room != e.Room) {
					return denied
				}
				sender := leader
				if e.Kind == "transcript" {
					sender = d.ID
				}
				t.emit(Event{At: e.At, Job: e.Job, Room: e.Room, Actor: sender, Text: e.Text, Kind: "voice." + e.Kind, Target: e.Lane, LatencyMs: e.LatencyMs, Model: e.Profile})
				return nil
			})
		},
	})
}

// Resolve once for each lane. A profile may have been changed by another
// client since the caller approved the route or opened a hands-free session.
func (o *Office) voiceStream(localOnly bool) studiovoice.ModelStream {
	return func(ctx context.Context, id, system, text string, emit func(string) error) error {
		p, err := o.profileFor(id)
		if err != nil {
			return err
		}
		d, ok := o.access(requestDevice(ctx).ID)
		if !ok || !d.Owner && !p.Local {
			return denied
		}
		if localOnly && (!p.Local || p.InputPrice != 0 || p.OutputPrice != 0) {
			return denied
		}
		_, err = o.complete(ctx, p, system, text, 1024, emit)
		return err
	}
}
