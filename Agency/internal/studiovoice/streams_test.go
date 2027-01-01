package studiovoice

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gorilla/websocket"
)

// Replace only the provider transport with a loopback peer. The Studio HTTP
// handler, WebSocket upgrades, session state, cancellation and wire encoding
// remain on their production paths. These tests never contact paid services.
func voiceFixture(t *testing.T, s *Service, peer func(*websocket.Conn)) string {
	t.Helper()
	if peer != nil {
		fake := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			u := websocket.Upgrader{}
			c, err := u.Upgrade(w, r, nil)
			if err != nil {
				t.Error(err)
				return
			}
			defer c.Close()
			_ = c.SetReadDeadline(time.Now().Add(6 * time.Second))
			peer(c)
		}))
		t.Cleanup(fake.Close)
		s.dial = func(ctx context.Context, wire string, h http.Header) (*websocket.Conn, *http.Response, error) {
			if !strings.HasPrefix(wire, "wss://api.") || !strings.Contains(h.Get("Authorization")+h.Get("xi-api-key"), "-not-real") {
				t.Error("invalid provider auth or transport")
			}
			return websocket.DefaultDialer.DialContext(ctx, "ws"+strings.TrimPrefix(fake.URL, "http"), nil)
		}
	}
	front := httptest.NewServer(handler(s))
	t.Cleanup(front.Close)
	return "ws" + strings.TrimPrefix(front.URL, "http") + "/api/voice/"
}

func deviceSocket(t *testing.T, endpoint string) *websocket.Conn {
	t.Helper()
	socket, _, err := websocket.DefaultDialer.Dial(endpoint, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { socket.Close() })
	_ = socket.SetReadDeadline(time.Now().Add(12 * time.Second))
	return socket
}

func message(t *testing.T, c *websocket.Conn) map[string]any {
	t.Helper()
	var data map[string]any
	if err := c.ReadJSON(&data); err != nil {
		t.Errorf("read: %v", err)
	}
	return data
}
func expectKind(t *testing.T, c *websocket.Conn, kind string) map[string]any {
	t.Helper()
	msg := message(t, c)
	if msg["kind"] != kind {
		t.Fatalf("expected %s, got %v", kind, msg)
	}
	return msg
}

func TestStreamRecognitionAdapters(t *testing.T) {
	for _, provider := range []string{"elevenlabs", "fish", "openai"} {
		t.Run(provider, func(t *testing.T) {
			s := newTestService(t, cloudCallbacks())
			sent := make(chan struct{})
			endpoint := voiceFixture(t, s, func(c *websocket.Conn) {
				defer close(sent)
				switch provider {
				case "fish":
					config := message(t, c)
					if config["type"] != "config" || config["turn_detection"].(map[string]any)["mode"] != "manual" {
						t.Error(config)
					}
					_ = c.WriteJSON(map[string]string{"type": "session_started"})
					n, data, err := c.ReadMessage()
					if err != nil || n != websocket.BinaryMessage || len(data) != 3200 {
						t.Errorf("fish PCM: %d %v", len(data), err)
					}
					_ = c.WriteJSON(map[string]string{"type": "draft", "text": "testing"})
					if data := message(t, c); data["type"] != "finalize" {
						t.Error(data)
					}
					_ = c.WriteJSON(map[string]string{"type": "committed", "text": "testing one two"})
				case "elevenlabs":
					_ = c.WriteJSON(map[string]string{"message_type": "session_started"})
					data := message(t, c)
					if data["message_type"] != "input_audio_chunk" || data["commit"] != true || data["sample_rate"] != float64(16000) {
						t.Error("bad Scribe commit")
					}
					_ = c.WriteJSON(map[string]string{"message_type": "partial_transcript", "text": "testing"})
					_ = c.WriteJSON(map[string]string{"message_type": "committed_transcript", "text": "testing one two"})
				case "openai":
					config := message(t, c)
					if config["type"] != "session.update" {
						t.Error(config)
					}
					_ = c.WriteJSON(map[string]string{"type": "session.updated"})
					data := message(t, c)
					pcm, err := base64.StdEncoding.DecodeString(fmt.Sprint(data["audio"]))
					if err != nil || len(pcm) < 4796 || len(pcm) > 4800 {
						t.Errorf("invalid 24kHz audio %d %v", len(pcm), err)
					}
					if data := message(t, c); data["type"] != "input_audio_buffer.commit" {
						t.Error(data)
					}
					_ = c.WriteJSON(map[string]string{"type": "conversation.item.input_audio_transcription.delta", "delta": "testing"})
					_ = c.WriteJSON(map[string]string{"type": "conversation.item.input_audio_transcription.completed", "transcript": "testing one two"})
				}
			})
			client := deviceSocket(t, endpoint+"listen?provider="+provider)
			expectKind(t, client, "ready")
			if err := client.WriteMessage(websocket.BinaryMessage, make([]byte, 3200)); err != nil {
				t.Fatal(err)
			}
			if err := client.WriteJSON(map[string]string{"kind": "commit"}); err != nil {
				t.Fatal(err)
			}
			if e := expectKind(t, client, "partial"); e["text"] != "testing" {
				t.Fatal(e)
			}
			if e := expectKind(t, client, "final"); e["text"] != "testing one two" {
				t.Fatal(e)
			}
			<-sent
		})
	}
}

func TestNativeNoConsentNoSession(t *testing.T) {
	var attempts atomic.Int32
	cb := cloudCallbacks()
	cb.Stream = func(context.Context, string, string, string, func(string) error) error { return nil }
	s := newTestService(t, cb)
	endpoint := voiceFixture(t, s, func(c *websocket.Conn) { attempts.Add(1) })
	c := deviceSocket(t, endpoint+"live")
	_ = c.WriteJSON(liveStart{Kind: "start", Provider: "openai", Room: "office", Deep: "local"})
	expectKind(t, c, "error")
	if attempts.Load() != 0 {
		t.Fatal("unconsented live session began")
	}
}

func TestLiveSessionDelegateAudioAndClose(t *testing.T) {
	cb := cloudCallbacks()
	cb.Stream = func(ctx context.Context, id, system, text string, emit func(string) error) error {
		if id != "chosen" || !strings.Contains(text, "What is pending?") || ctx.Value(testIdentity{}) != "paired" {
			t.Errorf("review mismatch %s %s", id, text)
		}
		return emit("Waiting for review.")
	}
	s := newTestService(t, cb)
	closed := make(chan struct{})
	endpoint := voiceFixture(t, s, func(c *websocket.Conn) {
		defer close(closed)
		cfg := message(t, c)
		if cfg["type"] != "session.start" {
			t.Error(cfg)
			return
		}
		session := cfg["session"].(map[string]any)
		if session["model"] != "gpt-live-1.2" || session["delegation"].(map[string]any)["type"] != "client" {
			t.Error("bad live session configuration")
		}
		_ = c.WriteJSON(liveEvent{Type: "session.started"})
		m := message(t, c)
		if m["type"] != "session.input_audio.append" {
			t.Error(m)
			return
		}
		_ = c.WriteJSON(liveEvent{Type: "session.input_transcript.delta", Delta: "What is pending?", Start: 110, End: 900})
		_ = c.WriteJSON(map[string]any{"type": "session.delegation.created", "offset_ms": 960, "delegation": map[string]string{"target": "client", "id": "r1"}})
		note := message(t, c)
		if note["type"] != "session.commentary.append" || note["delegation_id"] != "r1" || note["content"] != "Waiting for review." {
			t.Error(note)
		}
		_ = c.WriteJSON(liveEvent{Type: "session.output_transcript.delta", Delta: "Waiting for review.", Start: 1200, End: 1600})
		_ = c.WriteJSON(liveEvent{Type: "session.output_audio.delta", Delta: base64.StdEncoding.EncodeToString([]byte{1, 0, 2, 0})})
		if msg := message(t, c); msg["type"] != "session.close" {
			t.Error(msg)
		}
		_ = c.WriteJSON(liveEvent{Type: "session.closed"})
	})
	c := deviceSocket(t, endpoint+"live")
	_ = c.WriteJSON(liveStart{Kind: "start", Provider: "openai", Room: "office", Deep: "chosen", Consent: true})
	expectKind(t, c, "route")
	expectKind(t, c, "ready")
	_ = c.WriteMessage(websocket.BinaryMessage, make([]byte, 3200))
	expectKind(t, c, "delta")
	expectKind(t, c, "transcript")
	expectKind(t, c, "delta")
	review := expectKind(t, c, "final")
	if review["lane"] != "deep" {
		t.Fatal(review)
	}
	expectKind(t, c, "delta")
	n, b, err := c.ReadMessage()
	if err != nil || n != websocket.BinaryMessage || !bytes.Equal(b, []byte{1, 0, 2, 0}) {
		t.Fatalf("expected provider audio: %v %s", err, b)
	}
	_ = c.WriteJSON(map[string]string{"kind": "close"})
	select {
	case <-closed:
	case <-time.After(5 * time.Second):
		t.Fatal("no provider close")
	}
	for i := 0; i < 10; i++ {
		if _, _, err := c.ReadMessage(); err != nil {
			break
		}
	}
	transcript := call(s, "transcript?room=office", "")
	if !strings.Contains(transcript.Body.String(), "Voice call ended.") || strings.Count(transcript.Body.String(), "Waiting for review.") != 2 {
		t.Fatal(transcript.Body.String())
	}
}

func TestNativeInterruptionSuppressesStaleDelegation(t *testing.T) {
	cb := cloudCallbacks()
	start := make(chan struct{})
	canceled := make(chan struct{})
	cb.Stream = func(ctx context.Context, id, system, text string, emit func(string) error) error {
		close(start)
		<-ctx.Done()
		if emit("stale text") == nil {
			t.Error("stale output accepted")
		}
		close(canceled)
		return ctx.Err()
	}
	s := newTestService(t, cb)
	closed := make(chan struct{})
	endpoint := voiceFixture(t, s, func(c *websocket.Conn) {
		defer close(closed)
		_ = message(t, c)
		_ = c.WriteJSON(liveEvent{Type: "session.started"})
		_ = c.WriteJSON(liveEvent{Type: "session.input_transcript.delta", Delta: "Review my first draft.", End: 100})
		_ = c.WriteJSON(map[string]any{"type": "session.delegation.created", "delegation": map[string]string{"target": "client", "id": "old"}})
		if msg := message(t, c); msg["type"] != "session.close" {
			t.Error("stale provider commentary", msg)
		}
		_ = c.WriteJSON(liveEvent{Type: "session.closed"})
	})
	c := deviceSocket(t, endpoint+"live")
	_ = c.WriteJSON(liveStart{Kind: "start", Provider: "openai", Room: "office", Deep: "chosen", Consent: true})
	expectKind(t, c, "route")
	expectKind(t, c, "ready")
	expectKind(t, c, "delta")
	expectKind(t, c, "transcript")
	select {
	case <-start:
	case <-time.After(3 * time.Second):
		t.Fatal("review not started")
	}
	_ = c.WriteJSON(map[string]string{"kind": "interrupt"})
	expectKind(t, c, "stale")
	select {
	case <-canceled:
	case <-time.After(3 * time.Second):
		t.Fatal("review not cancelled")
	}
	_ = c.WriteJSON(map[string]string{"kind": "close"})
	select {
	case <-closed:
	case <-time.After(3 * time.Second):
		t.Fatal("provider left running")
	}
}

func TestNativeRealtimeReadAloud(t *testing.T) {
	s := newTestService(t, cloudCallbacks())
	_ = voiceFixture(t, s, func(c *websocket.Conn) {
		e := message(t, c)
		if e["type"] != "response.create" {
			t.Error(e)
		}
		_ = c.WriteJSON(map[string]string{"type": "response.output_audio.delta", "delta": base64.StdEncoding.EncodeToString([]byte{1, 0, 2, 0})})
		_ = c.WriteJSON(map[string]any{"type": "response.done", "response": map[string]string{"status": "completed"}})
	})
	rec := call(s, "speak", `{"voice":"openai:marin","text":"hello"}`)
	if rec.Code != 200 || len(rec.Body.Bytes()) != 48 || !bytes.HasPrefix(rec.Body.Bytes(), []byte("RIFF")) {
		t.Fatal(rec.Code)
	}
}

func TestAudioCodecAndResampler(t *testing.T) {
	b := make([]byte, 3200)
	for i := range b {
		b[i] = byte(i % 255)
	}
	result, err := wavPCM(asWAV(b, 16000))
	if err != nil || !bytes.Equal(result, b) {
		t.Fatal(err)
	}
	if _, err := wavPCM(asWAV(b, 24000)); err == nil {
		t.Error("accepted 24k input")
	}
	corrupt := asWAV(b, 16000)
	corrupt[43] = 255
	if _, err := wavPCM(corrupt); err == nil {
		t.Error("accepted corrupt chunk")
	}
	var x, y upsample24
	all := x.add(b)
	partial := append(y.add(b[:250]), y.add(b[250:])...)
	if !bytes.Equal(all, partial) {
		t.Error("resampling not stable across frame boundaries")
	}
}

func TestLocalSpeechRoundTrip(t *testing.T) {
	if os.Getenv("AGENCY_TEST_LOCAL_AUDIO") != "1" {
		t.Skip("opt in with AGENCY_TEST_LOCAL_AUDIO=1")
	}
	if localTTS() == "" || !whisperAvailable() {
		t.Fatal("host TTS or whisper.cpp unavailable")
	}
	s := newTestService(t, Callbacks{Context: access})
	start := time.Now()
	voice := os.Getenv("AGENCY_TEST_VOICE")
	if voice == "" {
		voice = "local:default"
	}
	b, _ := json.Marshal(speechRequest{Voice: voice, Text: "Agency, build the launch campaign and compare both approaches."})
	w := call(s, "speak", string(b))
	if w.Code != 200 {
		t.Fatal(w.Code, w.Body.String())
	}
	pcm, err := wavPCM(w.Body.Bytes())
	if err != nil {
		t.Fatal(err)
	}
	t.Logf("host synthesis %s, audio %.2fs", time.Since(start), float64(len(pcm))/32000)
	endpoint := voiceFixture(t, s, nil)
	c := deviceSocket(t, endpoint+"listen?provider=local")
	expectKind(t, c, "ready")
	for len(pcm) > 0 {
		bytes := min(3200, len(pcm))
		if err := c.WriteMessage(websocket.BinaryMessage, pcm[:bytes]); err != nil {
			t.Fatal(err)
		}
		pcm = pcm[bytes:]
	}
	commit := time.Now()
	if err := c.WriteJSON(map[string]string{"kind": "commit"}); err != nil {
		t.Fatal(err)
	}
	for {
		var e recognition
		if err := c.ReadJSON(&e); err != nil {
			t.Fatal(err)
		}
		if e.Kind == "partial" {
			continue
		}
		if e.Kind != "final" || !strings.Contains(strings.ToLower(e.Text), "launch campaign") || !strings.Contains(strings.ToLower(e.Text), "compare both approaches") {
			t.Fatal(e)
		}
		t.Logf("host recognition over loopback, commit to final %s, result %s", time.Since(commit), e.Text)
		break
	}
	items, err := os.ReadDir(s.dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, entry := range items {
		if strings.HasSuffix(entry.Name(), ".wav") {
			t.Error("retained raw microphone data")
		}
	}
}
