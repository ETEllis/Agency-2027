package studiovoice

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strings"
	"time"

	"github.com/gorilla/websocket"
)

// GPT-Live is an opt-in native path. The host owns the provider connection.
// A WebSocket upgrade alone never starts a metered provider session.
type liveStart struct {
	Kind       string
	Provider   string
	Room       string
	Job        string
	Session    string
	Deep       string
	Voice      string
	Consent    bool
	MaxSeconds int
}

type liveEvent struct {
	Type       string                      `json:"type"`
	Delta      string                      `json:"delta"`
	ID         string                      `json:"event_id"`
	Start      int64                       `json:"start_ms"`
	End        int64                       `json:"end_ms"`
	Offset     int64                       `json:"offset_ms"`
	Delegation struct{ ID, Target string } `json:"delegation"`
}

func (s *Service) liveSession(w http.ResponseWriter, r *http.Request) {
	if _, err := s.headers(r.Context(), "openai"); err != nil {
		failed(w, err)
		return
	}
	if s.cb.Stream == nil {
		fail(w, 503, "a review model is required for live voice")
		return
	}
	if !acquire(w, s.liveSlots) {
		return
	}
	defer func() { <-s.liveSlots }()
	upgrader := websocket.Upgrader{HandshakeTimeout: 8 * time.Second}
	device, err := upgrader.Upgrade(w, r, http.Header{"Cache-Control": {"no-store"}})
	if err != nil {
		return
	}
	defer device.Close()
	device.SetReadLimit(64 << 10)
	_ = device.SetReadDeadline(time.Now().Add(10 * time.Second))
	var opts liveStart
	if err := device.ReadJSON(&opts); err != nil {
		return
	}
	report := func(msg string) {
		_ = device.SetWriteDeadline(time.Now().Add(3 * time.Second))
		_ = device.WriteJSON(recognition{Kind: "error", Text: msg})
	}
	if !opts.Consent || opts.Kind != "start" || opts.Provider != "openai" || !ident.MatchString(opts.Deep) {
		report("Authorize a hosted Live session and choose a review model first.")
		return
	}
	if opts.Voice == "" {
		opts.Voice = "marin"
	}
	if opts.MaxSeconds == 0 {
		opts.MaxSeconds = 300
	}
	if !slices.Contains([]string{"marin", "cedar"}, opts.Voice) || opts.MaxSeconds < 1 || opts.MaxSeconds > 3600 {
		report("Choose marin or cedar and a session budget of up to 3600 seconds.")
		return
	}
	id, c, _, err := s.resolve(r.Context(), opts.Room, opts.Job, opts.Session)
	if err != nil {
		report(err.Error())
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), time.Duration(opts.MaxSeconds)*time.Second)
	defer cancel()
	remote, err := s.connect(ctx, "openai", "/v1/live/sessions")
	if err != nil {
		report("Could not open the hosted voice connection.")
		return
	}
	defer remote.Close()
	remote.SetReadLimit(2 << 20)
	link := &liveLink{s: s, ctx: ctx, cancel: cancel, id: id, state: c, opts: opts, device: device, remote: remote, results: make(chan Event, 16)}
	if err := link.run(); err != nil && r.Context().Err() == nil {
		report("The live call ended. Check the transcript before reconnecting.")
	}
}

type liveLink struct {
	s                     *Service
	ctx                   context.Context
	cancel                context.CancelFunc
	id                    conversation
	state                 *conversationState
	opts                  liveStart
	device, remote        *websocket.Conn
	rev                   int
	start                 time.Time
	input, output         string
	lastInput, lastOutput time.Time
	inputEnd              int64
	outputMuted           bool
	freshInput            bool
	ready                 bool
	results               chan Event
	reviewCancel          context.CancelFunc
	delegation            string
	seen                  map[string]bool
}

func (v *liveLink) down(data any) error {
	_ = v.device.SetWriteDeadline(time.Now().Add(4 * time.Second))
	return v.device.WriteJSON(data)
}

func (v *liveLink) up(data any) error {
	if v.ctx.Err() != nil || v.s.localOnly(v.ctx) {
		return errors.New("live session no longer authorized")
	}
	_ = v.remote.SetWriteDeadline(time.Now().Add(4 * time.Second))
	return v.remote.WriteJSON(data)
}

func (v *liveLink) emit(kind, lane, profile, text string, store bool) error {
	e := Event{At: now(), Session: v.id.session, Room: v.id.room, Job: v.opts.Job, Revision: v.rev, Kind: kind, Lane: lane, Profile: profile, Text: text, LatencyMs: time.Since(v.start).Milliseconds()}
	if store {
		c := v.state
		c.mu.Lock()
		if c.revision != v.rev || c.cancel == nil {
			c.mu.Unlock()
			return context.Canceled
		}
		err := v.s.persist(v.ctx, c, e)
		c.mu.Unlock()
		if err != nil {
			return err
		}
	}
	return v.down(e)
}

func (v *liveLink) startStream() error {
	config := map[string]any{
		"model":        "gpt-live-1.2",
		"instructions": "You are the voice Director of Agency. Converse naturally. Delegate work questions and checks to the backend. Never claim an action was executed, approved or sent. Nothing said in a call authorizes actions. Ask the user to confirm any change in Studio.",
		"audio":        map[string]any{"format": map[string]any{"type": "audio/pcm", "rate": 24000}, "output": map[string]any{"voice": v.opts.Voice}},
		"delegation":   map[string]any{"type": "client"},
	}
	return v.up(map[string]any{"type": "session.start", "session": config})
}

func (v *liveLink) readyStream() error {
	c := v.state
	c.mu.Lock()
	if c.cancel != nil {
		if err := v.s.invalidate(v.ctx, v.id, c); err != nil {
			c.mu.Unlock()
			return err
		}
	}
	c.revision++
	c.cancel = v.cancel
	c.job = v.opts.Job
	v.rev = c.revision
	c.mu.Unlock()
	v.ready = true
	v.start = time.Now()
	if err := v.emit("route", "fast", "gpt-live-1.2", "Hosted voice connected. Work changes still require confirmation.", true); err != nil {
		return err
	}
	return v.down(map[string]any{"kind": "ready", "sampleRate": 24000, "revision": v.rev, "maxSeconds": v.opts.MaxSeconds})
}

func (v *liveLink) flushInput() error {
	if strings.TrimSpace(v.input) == "" {
		return nil
	}
	text := v.input
	v.input = ""
	return v.emit("transcript", "user", "", text, true)
}
func (v *liveLink) flushOutput() error {
	if strings.TrimSpace(v.output) == "" {
		return nil
	}
	text := v.output
	v.output = ""
	return v.emit("final", "fast", "gpt-live-1.2", text, true)
}

// The Live API sends continuous caption deltas without transcript-done events.
// Keep both speaker tracks. A newer caller turn cancels obsolete backend work
// before any delayed response can return to the live model.
func (v *liveLink) nextRevision(interrupt bool) error {
	if v.reviewCancel != nil {
		v.reviewCancel()
		v.reviewCancel = nil
	}
	v.delegation = ""
	if err := v.flushInput(); err != nil {
		return err
	}
	if err := v.flushOutput(); err != nil {
		return err
	}
	if interrupt {
		if err := v.emit("stale", "fast", "gpt-live-1.2", "Interrupted. Previous playback and review cancelled.", true); err != nil {
			return err
		}
		v.outputMuted = true
	}
	c := v.state
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.revision != v.rev || c.cancel == nil || v.ctx.Err() != nil {
		return context.Canceled
	}
	c.revision++
	v.rev = c.revision
	v.freshInput = false
	v.start = time.Now()
	return nil
}

func (v *liveLink) review(event liveEvent) error {
	if event.Delegation.Target != "client" || event.Delegation.ID == "" || v.seen[event.Delegation.ID] {
		return nil
	}
	v.seen[event.Delegation.ID] = true
	id := event.Delegation.ID
	if !v.freshInput || (event.Offset > 0 && event.Offset+500 < v.inputEnd) {
		return v.up(map[string]any{"type": "session.commentary.append", "delegation_id": id, "content": "There is no complete current request to check. Please ask for clarification."})
	}
	if v.reviewCancel != nil {
		return v.up(map[string]any{"type": "session.commentary.append", "delegation_id": id, "content": "A review of this instruction is already in progress."})
	}
	if err := v.flushInput(); err != nil {
		return err
	}
	work, err := v.s.cb.Context(v.ctx, v.id.room, v.opts.Job)
	if err != nil {
		return err
	}
	c := v.state
	c.mu.Lock()
	prior, err := c.prior()
	c.mu.Unlock()
	if err != nil {
		return err
	}
	v.delegation = id
	task, cancel := context.WithTimeout(v.ctx, 2*time.Minute)
	v.reviewCancel = cancel
	base := Event{Room: v.id.room, Session: v.id.session, Job: v.opts.Job, Revision: v.rev}
	prompt := "Room evidence:\n" + clip(work, 6500) + "\nVoice exchange:\n" + prior + "\nReview the latest caller request. Give a short, speakable summary and avoid private details."
	go lane(task, v.s.cb.Stream, base, "deep", v.opts.Deep, deepInstructions, prompt, v.results)
	return nil
}

func (v *liveLink) result(e Event) error {
	if e.Revision != v.rev || v.ctx.Err() != nil || v.reviewCancel == nil {
		return nil
	}
	if e.Kind == "delta" {
		return v.down(e)
	}
	v.reviewCancel()
	v.reviewCancel = nil
	if err := v.emit(e.Kind, e.Lane, e.Profile, e.Text, true); err != nil {
		return err
	}
	text := clip(e.Text, 800)
	if e.Kind == "error" {
		text = "The selected reviewer could not complete this request. Do not claim it was verified."
	}
	if v.delegation != "" {
		if err := v.up(map[string]any{"type": "session.commentary.append", "delegation_id": v.delegation, "content": text}); err != nil {
			return err
		}
		v.delegation = ""
	}
	return nil
}

func (v *liveLink) receive(e liveEvent) error {
	switch e.Type {
	case "session.started":
		if !v.ready {
			return v.readyStream()
		}
	case "error":
		return errors.New("voice service declined session")
	case "session.closed":
		return errEndLive
	}
	if !v.ready {
		return nil
	}
	switch e.Type {
	case "session.input_transcript.delta":
		if e.Delta == "" {
			return nil
		}
		if v.freshInput && (v.reviewCancel != nil || v.output != "" || v.input == "" && e.Start-v.inputEnd > 750) {
			if err := v.nextRevision(v.reviewCancel != nil || v.output != ""); err != nil {
				return err
			}
		}
		v.freshInput = true
		v.inputEnd = e.End
		v.lastInput = time.Now()
		v.input += e.Delta
		if len(v.input) > 64<<10 {
			return errors.New("voice input too long")
		}
		return v.emit("delta", "user", "", e.Delta, false)
	case "session.output_transcript.delta":
		if v.outputMuted && !v.freshInput {
			return nil
		}
		if v.outputMuted {
			if e.End != 0 && e.End < v.inputEnd {
				return nil
			}
			v.outputMuted = false
			if err := v.down(map[string]string{"kind": "playing"}); err != nil {
				return err
			}
		}
		if err := v.flushInput(); err != nil {
			return err
		}
		v.lastOutput = time.Now()
		v.output += e.Delta
		if len(v.output) > 128<<10 {
			return errors.New("voice output too long")
		}
		return v.emit("delta", "fast", "gpt-live-1.2", e.Delta, false)
	case "session.output_audio.delta":
		if v.outputMuted {
			return nil
		}
		data, err := base64.StdEncoding.DecodeString(e.Delta)
		if err != nil || len(data)%2 != 0 {
			return errors.New("invalid voice audio")
		}
		_ = v.device.SetWriteDeadline(time.Now().Add(4 * time.Second))
		return v.device.WriteMessage(websocket.BinaryMessage, data)
	case "session.delegation.created":
		return v.review(e)
	}
	return nil
}

var errEndLive = errors.New("call closed")

func (v *liveLink) run() error {
	v.seen = make(map[string]bool)
	if err := v.startStream(); err != nil {
		return err
	}
	// Only this loop writes to either socket. The remote reader keeps draining
	// after session.close so the final provider acknowledgement can be observed.
	client := make(chan inputPacket, 8)
	upstream := make(chan liveEvent, 16)
	go receiveLiveDevice(v.ctx, v.device, client)
	wireCtx, finish := context.WithCancel(context.Background())
	defer finish()
	go receiveLiveProvider(wireCtx, v.remote, upstream)
	acknowledged := false
	defer func() {
		if v.reviewCancel != nil {
			v.reviewCancel()
		}
		if !acknowledged {
			_ = v.remote.SetWriteDeadline(time.Now().Add(time.Second))
			_ = v.remote.WriteJSON(map[string]string{"type": "session.close"})
			timer := time.NewTimer(2 * time.Second)
			defer timer.Stop()
			for !acknowledged {
				select {
				case e, ok := <-upstream:
					if !ok || e.Type == "session.closed" {
						acknowledged = true
					}
				case <-timer.C:
					acknowledged = true
				}
			}
		}
		if !v.ready {
			return
		}
		_ = v.flushInput()
		_ = v.flushOutput()
		c := v.state
		c.mu.Lock()
		if c.revision == v.rev && c.cancel != nil {
			_ = v.s.persist(v.ctx, c, Event{At: now(), Room: v.id.room, Job: v.opts.Job, Session: v.id.session, Revision: v.rev, Kind: "done", Text: "Voice call ended."})
			c.cancel = nil
		}
		c.mu.Unlock()
	}()
	idle := time.NewTicker(150 * time.Millisecond)
	defer idle.Stop()
	lastMic := time.Now()
	var up upsample24
	for {
		if v.ctx.Err() != nil || v.s.localOnly(v.ctx) {
			return context.Canceled
		}
		select {
		case <-v.ctx.Done():
			return v.ctx.Err()
		case <-idle.C:
			if time.Since(lastMic) > 20*time.Second {
				return errors.New("microphone disconnected")
			}
			if v.input != "" && time.Since(v.lastInput) > 750*time.Millisecond {
				if err := v.flushInput(); err != nil {
					return err
				}
			}
			if v.output != "" && time.Since(v.lastOutput) > 850*time.Millisecond {
				if err := v.flushOutput(); err != nil {
					return err
				}
			}
		case frame, ok := <-client:
			if !ok || frame.kind == "close" {
				return nil
			}
			if !v.ready {
				return errors.New("live connection not ready")
			}
			switch frame.kind {
			case "audio":
				lastMic = time.Now()
				audio := up.add(frame.audio)
				if len(audio) > 0 {
					if err := v.up(map[string]string{"type": "session.input_audio.append", "audio": base64.StdEncoding.EncodeToString(audio)}); err != nil {
						return err
					}
				}
			case "interrupt":
				if err := v.nextRevision(true); err != nil {
					return err
				}
			case "commit":
				if err := v.flushInput(); err != nil {
					return err
				}
			default:
				return errors.New("invalid live control")
			}
		case event, ok := <-upstream:
			if !ok {
				return errors.New("live connection lost")
			}
			if v.ctx.Err() != nil {
				return v.ctx.Err()
			}
			err := v.receive(event)
			if errors.Is(err, errEndLive) {
				acknowledged = true
				_ = v.down(map[string]string{"kind": "closed"})
				return nil
			}
			if err != nil {
				return err
			}
		case event := <-v.results:
			if err := v.result(event); err != nil {
				return err
			}
		}
	}
}

func receiveLiveDevice(ctx context.Context, c *websocket.Conn, out chan<- inputPacket) {
	defer close(out)
	for {
		_ = c.SetReadDeadline(time.Now().Add(25 * time.Second))
		kind, buf, err := c.ReadMessage()
		if err != nil {
			return
		}
		frame := inputPacket{kind: "audio", audio: buf}
		if kind == websocket.TextMessage {
			var command struct{ Kind string }
			if json.Unmarshal(buf, &command) != nil || command.Kind == "audio" {
				return
			}
			frame.kind = command.Kind
		} else if len(buf) == 0 || len(buf)%2 != 0 {
			return
		}
		select {
		case out <- frame:
		case <-ctx.Done():
			return
		}
	}
}
func receiveLiveProvider(ctx context.Context, c *websocket.Conn, out chan<- liveEvent) {
	defer close(out)
	for {
		var e liveEvent
		_ = c.SetReadDeadline(time.Now().Add(45 * time.Second))
		if err := c.ReadJSON(&e); err != nil {
			return
		}
		select {
		case out <- e:
		case <-ctx.Done():
			return
		}
	}
}
