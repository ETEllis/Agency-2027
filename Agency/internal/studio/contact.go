package studio

import (
	"context"
	"net/http"
	"path/filepath"
	"slices"
	"strings"

	"github.com/ETEllis/teamcode/internal/studiocomms"
)

func (o *Office) Contact() (http.Handler, error) {
	return studiocomms.New(filepath.Join(o.dir, "contact"), studiocomms.Callbacks{
		LocalOnly: o.localOnly,
		Key:       func(id string) string { return o.secret("contact." + id) },
		StoreKey:  func(id, key string) error { return o.saveKey("contact."+id, key) },
		Validate: func(ctx context.Context, room, actor string) error {
			o.mu.RLock()
			defer o.mu.RUnlock()
			r := o.d.room(room)
			if r == nil || !slices.Contains(r.Members, actor) || o.d.agent(actor) == nil {
				return denied
			}
			return nil
		},
		CanSend: func(ctx context.Context, room string) bool {
			user, ok := o.access(requestDevice(ctx).ID)
			if !ok || !user.Owner {
				return false
			}
			o.mu.RLock()
			defer o.mu.RUnlock()
			if o.d.room(room) == nil {
				return false
			}
			for _, j := range o.d.Jobs {
				if j.Room != room {
					continue
				}
				if _, pending := o.d.Competing[j.ID]; pending || j.TransferTo != "" || j.Home != o.d.Node {
					return false
				}
			}
			// If the room is replicated, its original host retains communications
			// authority. Transferring execution never transfers messaging credentials.
			if home := o.d.ContactHome[room]; home != "" && home != o.d.Node {
				return false
			}
			return true
		},
		Record: func(ctx context.Context, e studiocomms.Event) error {
			return o.change(func(t *txn) error {
				if t.room(e.Room) == nil {
					return denied
				}
				// No body, attachment, recipient or inbound instruction ever enters
				// inference context. A person may deliberately forward selected text.
				t.emit(Event{Actor: e.Actor, Room: e.Room, Kind: "contact." + e.Kind, At: e.At, Text: e.Channel + " · " + e.Kind, Cause: e.ID})
				return nil
			})
		},
	})
}
func webhook(r *http.Request) bool {
	if r.Method != "POST" || r.URL.RawPath != "" {
		return false
	}
	switch r.URL.Path {
	case "/api/contact/inbound", "/api/contact/twilio", "/api/contact/resend":
		return true
	}
	return false
}
func (o *Office) mountContacts(m *http.ServeMux, h http.Handler) {
	m.Handle("/api/contact/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !webhook(r) && !requestDevice(r.Context()).Owner {
			fail(w, 403, denied.Error())
			return
		}
		if strings.HasSuffix(r.URL.Path, "/action") && r.Method != "POST" {
			fail(w, 405, "use POST")
			return
		}
		h.ServeHTTP(w, r)
	}))
}
