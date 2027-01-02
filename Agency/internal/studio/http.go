package studio

import (
	"context"
	"crypto/subtle"
	"embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"mime"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

//go:embed web
var web embed.FS

//go:embed hosting.json
var hosting []byte
var ownerDevice = Device{ID: "owner", Name: "Owner", Owner: true, Rooms: []string{}}

type browserSession struct {
	Device string
	Until  time.Time
	OneUse bool
}
type authKey struct{}

func requestDevice(ctx context.Context) Device { v, _ := ctx.Value(authKey{}).(Device); return v }
func (o *Office) localOnly() bool              { o.mu.RLock(); defer o.mu.RUnlock(); return o.d.LocalOnly }

func (o *Office) Bootstrap() string { return o.bootstrapFor("owner") }
func (o *Office) bootstrapFor(device string) string {
	k := token()
	o.sessionMu.Lock()
	defer o.sessionMu.Unlock()
	for id, session := range o.sessions {
		if time.Now().After(session.Until) {
			delete(o.sessions, id)
		}
	}
	o.sessions[digest([]byte(k))] = browserSession{device, time.Now().Add(5 * time.Minute), true}
	return k
}
func (o *Office) access(id string) (Device, bool) {
	if id == "owner" {
		return ownerDevice, true
	}
	o.mu.RLock()
	defer o.mu.RUnlock()
	d := o.d.device(id)
	if d == nil || d.Revoked {
		return Device{}, false
	}
	return *d, true
}
func (o *Office) authorize(raw string, exchange bool) (Device, bool) {
	if len(raw) < 32 {
		return Device{}, false
	}
	k := digest([]byte(raw))
	if subtle.ConstantTimeCompare([]byte(k), []byte(o.owner)) == 1 {
		return ownerDevice, true
	}
	o.sessionMu.Lock()
	session, found := o.sessions[k]
	if found && ((exchange && session.OneUse) || time.Now().After(session.Until)) {
		delete(o.sessions, k)
	}
	o.sessionMu.Unlock()
	if found {
		if session.OneUse && !exchange || time.Now().After(session.Until) {
			return Device{}, false
		}
		return o.access(session.Device)
	}
	o.mu.RLock()
	defer o.mu.RUnlock()
	for id, hash := range o.d.Keys {
		if subtle.ConstantTimeCompare([]byte(k), []byte(hash)) == 1 {
			if d := o.d.device(id); d != nil && !d.Revoked {
				return *d, true
			}
		}
	}
	return Device{}, false
}
func bearer(r *http.Request) string {
	if k, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer "); ok {
		return k
	}
	if c, err := r.Cookie("agency_session"); err == nil {
		return c.Value
	}
	return ""
}
func decodeBody(w http.ResponseWriter, r *http.Request, v any) error {
	typ, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if typ != "application/json" {
		return errors.New("expected application/json")
	}
	limit := int64(1 << 20)
	if r.URL.Path == "/api/setup/understand" {
		limit = 7 << 20
	}
	if strings.HasPrefix(r.URL.Path, "/api/exchange/") {
		limit = 32 << 20
	}
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit))
	d.DisallowUnknownFields()
	if d.Decode(v) != nil || d.Decode(new(any)) != io.EOF {
		return errors.New("check the message format and size")
	}
	return nil
}
func jsonOut(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}
func fail(w http.ResponseWriter, status int, msg string) {
	jsonOut(w, status, map[string]string{"error": msg})
}
func secureOrigin(r *http.Request) bool {
	if r.TLS != nil {
		return true
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	return err == nil && localAddr(host) && r.Header.Get("X-Forwarded-Proto") == "https"
}
func (o *Office) session(w http.ResponseWriter, r *http.Request) {
	cookie := &http.Cookie{Name: "agency_session", HttpOnly: true, Secure: secureOrigin(r), SameSite: http.SameSiteStrictMode, Path: "/", MaxAge: -1}
	if r.Method == "DELETE" {
		if c, e := r.Cookie(cookie.Name); e == nil {
			o.sessionMu.Lock()
			delete(o.sessions, digest([]byte(c.Value)))
			o.sessionMu.Unlock()
		}
		http.SetCookie(w, cookie)
		jsonOut(w, 200, payload{"ok": true})
		return
	}
	var input struct{ Token string }
	if err := decodeBody(w, r, &input); err != nil {
		fail(w, 400, err.Error())
		return
	}
	d, ok := o.authorize(input.Token, true)
	if !ok && secureOrigin(r) && len(input.Token) == 43 {
		paired, _, err := o.redeem(input.Token)
		if err == nil {
			d, ok = paired, true
		}
	}
	if !ok {
		fail(w, 401, "invalid or expired pairing token")
		return
	}
	cookie.Value = token()
	cookie.MaxAge = 86400
	o.sessionMu.Lock()
	for k, s := range o.sessions {
		if time.Now().After(s.Until) {
			delete(o.sessions, k)
		}
	}
	o.sessions[digest([]byte(cookie.Value))] = browserSession{d.ID, time.Now().Add(24 * time.Hour), false}
	o.sessionMu.Unlock()
	http.SetCookie(w, cookie)
	jsonOut(w, 200, d)
}
func (o *Office) events(w http.ResponseWriter, r *http.Request) {
	off, _ := strconv.ParseInt(first(r.Header.Get("Last-Event-ID"), r.URL.Query().Get("after")), 10, 64)
	if off < 0 {
		off = 0
	}
	f, ok := w.(http.Flusher)
	if !ok {
		fail(w, 500, "stream unavailable")
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("X-Accel-Buffering", "no")
	ping := time.NewTicker(15 * time.Second)
	defer ping.Stop()
	for {
		dev, ok := o.authorize(bearer(r), false)
		if !ok {
			return
		}
		o.mu.RLock()
		changed := o.changed
		events := o.history
		o.mu.RUnlock()
		if off > int64(len(events)) {
			off = 0
		}
		for _, e := range events[off:] {
			off = e.Seq
			if !dev.sees(e.Room) {
				continue
			}
			b, _ := json.Marshal(e)
			if _, err := fmt.Fprintf(w, "id: %d\ndata: %s\n\n", e.Seq, b); err != nil {
				return
			}
		}
		f.Flush()
		select {
		case <-r.Context().Done():
			return
		case <-o.ctx.Done():
			return
		case <-changed:
		case <-ping.C:
			if _, err := io.WriteString(w, ": keepalive\n\n"); err != nil {
				return
			}
			f.Flush()
		}
	}
}
func (o *Office) artifact(w http.ResponseWriter, r *http.Request) {
	dev := requestDevice(r.Context())
	id := r.PathValue("id")
	s := o.Snapshot(dev)
	for _, j := range s.Jobs {
		for _, a := range j.Artifacts {
			if a.ID != id {
				continue
			}
			data, err := o.content(a.ID)
			if err != nil || a.SHA256 != digest(data) {
				fail(w, 500, "artifact missing or inconsistent")
				return
			}
			w.Header().Set("Content-Type", a.Type)
			w.Header().Set("Content-Security-Policy", "default-src 'none'; sandbox")
			w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": a.Name}))
			w.Header().Set("ETag", strconv.Quote(a.SHA256))
			w.Write(data)
			return
		}
	}
	fail(w, 404, "artifact unavailable")
}
func (o *Office) Handler(voice http.Handler, contacts ...http.Handler) http.Handler {
	files, _ := fs.Sub(web, "web")
	m := http.NewServeMux()
	o.exchangeRoutes(m)
	o.setupRoutes(m, voice)
	m.HandleFunc("GET /api/jobs/{id}/replay", o.replayHandler)
	m.HandleFunc("POST /api/experiment", o.compareHandler)
	if len(contacts) > 0 && contacts[0] != nil {
		o.mountContacts(m, contacts[0])
	}
	m.HandleFunc("GET /api/patterns", o.patternsHandler)
	m.HandleFunc("GET /api/hosting", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Write(hosting)
	})
	m.Handle("/", http.FileServer(http.FS(files)))
	m.HandleFunc("GET /health", func(w http.ResponseWriter, r *http.Request) {
		jsonOut(w, 200, payload{"service": "agency", "ok": true, "version": 1})
	})
	m.HandleFunc("POST /api/session", o.session)
	m.HandleFunc("DELETE /api/session", o.session)
	m.HandleFunc("GET /api/state", func(w http.ResponseWriter, r *http.Request) {
		dev := requestDevice(r.Context())
		s := o.Snapshot(dev)
		tag := strconv.Quote(fmt.Sprint(s.Rev, "-", dev.ID))
		w.Header().Set("ETag", tag)
		if r.Header.Get("If-None-Match") == tag {
			w.WriteHeader(304)
			return
		}
		jsonOut(w, 200, s)
	})
	m.HandleFunc("GET /api/me", func(w http.ResponseWriter, r *http.Request) { jsonOut(w, 200, requestDevice(r.Context())) })
	m.HandleFunc("GET /api/events", o.events)
	m.HandleFunc("GET /api/artifacts/{id}", o.artifact)
	m.HandleFunc("GET /api/jobs/{id}/team", func(w http.ResponseWriter, r *http.Request) {
		o.mu.RLock()
		defer o.mu.RUnlock()
		j := o.d.job(r.PathValue("id"))
		if j == nil || !requestDevice(r.Context()).sees(j.Room) {
			fail(w, 404, "run unavailable")
			return
		}
		jsonOut(w, 200, o.d.Runs[j.ID])
	})
	m.HandleFunc("GET /api/teams/{id}", func(w http.ResponseWriter, r *http.Request) {
		if !requestDevice(r.Context()).Owner {
			fail(w, 403, denied.Error())
			return
		}
		o.mu.RLock()
		defer o.mu.RUnlock()
		p := o.d.preset(r.PathValue("id"))
		if v := r.URL.Query().Get("version"); p != nil && v != "" && strconv.Itoa(p.Version) != v {
			p = nil
			for i, vv := range o.d.TeamVersions {
				if vv.ID == r.PathValue("id") && strconv.Itoa(vv.Version) == v {
					p = &o.d.TeamVersions[i]
					break
				}
			}
		}
		if p == nil {
			fail(w, 404, "team unavailable")
			return
		}
		jsonOut(w, 200, sanitized(*p))
	})
	m.HandleFunc("POST /api/action", func(w http.ResponseWriter, r *http.Request) {
		dev := requestDevice(r.Context())
		var a Action
		if e := decodeBody(w, r, &a); e != nil {
			fail(w, 400, e.Error())
			return
		}
		reply, e := o.Action(r.Context(), dev, a, r.Header.Get("Idempotency-Key"))
		if e != nil {
			code := 400
			switch {
			case errors.Is(e, denied):
				code = 403
			case errors.Is(e, missing):
				code = 404
			case errors.Is(e, conflict):
				code = 409
			}
			fail(w, code, e.Error())
			return
		}
		jsonOut(w, 200, reply)
	})
	if voice != nil {
		m.Handle("/api/voice/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			dev := requestDevice(r.Context())
			if !dev.Owner && (r.URL.Path == "/api/voice/design" || r.Method != "GET" && (r.URL.Path == "/api/voice/catalog" || r.URL.Path == "/api/voice/key" || r.URL.Path == "/api/voice/settings")) {
				fail(w, 403, denied.Error())
				return
			}
			voice.ServeHTTP(w, r)
		}))
	}
	handler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Permissions-Policy", "microphone=(self), camera=(), geolocation=()")
		w.Header().Set("Content-Security-Policy", "default-src 'self'; frame-ancestors 'none'; base-uri 'none'; object-src 'none'; media-src 'self' blob:; worker-src 'self' blob:; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'")
		if origin := r.Header.Get("Origin"); origin != "" {
			u, err := url.Parse(origin)
			if err != nil || !strings.EqualFold(u.Host, r.Host) || (secureOrigin(r) && u.Scheme != "https") || u.Scheme != "https" && u.Scheme != "http" {
				fail(w, 403, "cross-site requests are disabled")
				return
			}
		}
		if strings.HasPrefix(r.URL.Path, "/api/") && r.URL.Path != "/api/session" && r.URL.Path != "/api/setup/claim" && !webhook(r) {
			d, ok := o.authorize(bearer(r), false)
			if !ok {
				fail(w, 401, "pair this device with the host")
				return
			}
			r = r.WithContext(context.WithValue(r.Context(), authKey{}, d))
		}
		m.ServeHTTP(w, r)
	})
	o.attachLinks(handler)
	return handler
}
