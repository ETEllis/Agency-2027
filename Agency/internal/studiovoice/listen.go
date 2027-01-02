package studiovoice

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"strings"
	"time"

	"github.com/gorilla/websocket"
)

func (s *Service) transcribe(w http.ResponseWriter, r *http.Request) {
	if !acquire(w, s.speechSlots) {
		return
	}
	defer func() { <-s.speechSlots }()
	provider := r.URL.Query().Get("provider")
	if provider == "" {
		provider = s.preferencesFor(r.Context()).STT
	}
	pcm, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxAudio+4096))
	if err != nil {
		fail(w, 413, "utterance exceeds one minute")
		return
	}
	format, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	switch format {
	case "audio/wav", "audio/x-wav":
		pcm, err = wavPCM(pcm)
		if err != nil {
			fail(w, 400, err.Error())
			return
		}
	case "audio/pcm":
	default:
		fail(w, 415, "send audio/pcm or audio/wav at 16 kHz mono")
		return
	}
	if len(pcm) < 320 || len(pcm) > maxAudio || len(pcm)%2 != 0 {
		fail(w, 400, "invalid PCM length")
		return
	}
	start := time.Now()
	var text string
	if provider == "local" {
		text, err = s.recognizeLocal(r.Context(), pcm)
	} else {
		text, err = s.recognizeFile(r.Context(), provider, pcm)
	}
	if err != nil {
		failed(w, err)
		return
	}
	write(w, 200, map[string]any{"text": text, "latencyMs": time.Since(start).Milliseconds()})
}

func (s *Service) recognizeFile(ctx context.Context, provider string, pcm []byte) (string, error) {
	var b bytes.Buffer
	form := multipart.NewWriter(&b)
	name := "file"
	var path, model string
	switch provider {
	case "fish":
		path = "/v1/asr"
		name = "audio"
		model = "transcribe-2-pro"
		_ = form.WriteField("diarize", "false")
		_ = form.WriteField("tag_audio_events", "false")
	case "elevenlabs":
		path = "/v1/speech-to-text"
		_ = form.WriteField("model_id", "scribe_v2")
	case "openai":
		path = "/v1/audio/transcriptions"
		_ = form.WriteField("model", "gpt-transcribe")
	default:
		return "", failure{400, "unknown speech provider"}
	}
	part, err := form.CreateFormFile(name, "utterance.wav")
	if err != nil {
		return "", err
	}
	if _, err = part.Write(asWAV(pcm, sampleRate)); err != nil {
		return "", err
	}
	if err = form.Close(); err != nil {
		return "", err
	}
	resp, err := s.request(ctx, provider, "POST", path, form.FormDataContentType(), model, &b)
	if err != nil {
		return "", err
	}
	v, err := retrieve[struct {
		Text string `json:"text"`
	}](resp, 1<<20)
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(v.Text), nil
}

type recognition struct {
	Kind      string `json:"kind"`
	Text      string `json:"text"`
	LatencyMs int64  `json:"latencyMs"`
}

type inputPacket struct {
	kind  string
	audio []byte
}

func readMicrophone(ctx context.Context, socket *websocket.Conn, packets chan<- inputPacket) {
	defer close(packets)
	socket.SetReadLimit(64 << 10)
	for {
		_ = socket.SetReadDeadline(time.Now().Add(90 * time.Second))
		kind, b, err := socket.ReadMessage()
		if err != nil {
			return
		}
		var in inputPacket
		switch kind {
		case websocket.BinaryMessage:
			if len(b) == 0 || len(b)%2 != 0 {
				in.kind = "invalid"
			} else {
				in.kind = "audio"
				in.audio = b
			}
		case websocket.TextMessage:
			var msg struct {
				Kind string `json:"kind"`
			}
			if json.Unmarshal(b, &msg) != nil || (msg.Kind != "commit" && msg.Kind != "clear") {
				in.kind = "invalid"
			} else {
				in.kind = msg.Kind
			}
		}
		select {
		case packets <- in:
		case <-ctx.Done():
			return
		}
	}
}

func (s *Service) listen(w http.ResponseWriter, r *http.Request) {
	provider := r.URL.Query().Get("provider")
	if provider == "" {
		provider = s.preferencesFor(r.Context()).STT
	}
	if provider == "local" {
		if !whisperAvailable() && !s.hasLocalSpeech() {
			fail(w, 503, "host speech recognition unavailable")
			return
		}
	} else if _, err := s.headers(r.Context(), provider); err != nil {
		failed(w, err)
		return
	}
	if !acquire(w, s.liveSlots) {
		return
	}
	defer func() { <-s.liveSlots }()
	upgrader := websocket.Upgrader{HandshakeTimeout: 8 * time.Second}
	socket, err := upgrader.Upgrade(w, r, http.Header{"Cache-Control": {"no-store"}})
	if err != nil {
		return
	}
	defer socket.Close()
	ctx, cancel := context.WithTimeout(r.Context(), 30*time.Minute)
	defer cancel()
	send := func(e recognition) error {
		_ = socket.SetWriteDeadline(time.Now().Add(8 * time.Second))
		return socket.WriteJSON(e)
	}
	packets := make(chan inputPacket, 8)
	go readMicrophone(ctx, socket, packets)
	if provider == "local" {
		err = s.listenLocal(ctx, packets, send)
	} else {
		err = s.listenRemote(ctx, provider, packets, send)
	}
	if err != nil {
		var f failure
		msg := "Speech stream ended. Reconnect to continue."
		if errors.As(err, &f) {
			msg = f.message
		}
		_ = send(recognition{Kind: "error", Text: msg})
	}
}

// The host performs bounded partial decodes while data is arriving. The latest
// completed snapshot supersedes old drafts. A commit cancels a shorter in-flight
// decode and processes exactly the committed PCM, with no prior speaker audio.
func (s *Service) listenLocal(ctx context.Context, in <-chan inputPacket, send func(recognition) error) error {
	if err := send(recognition{Kind: "ready"}); err != nil {
		return err
	}
	type result struct {
		epoch int
		e     recognition
		err   error
	}
	done := make(chan result, 2)
	var pcm []byte
	var epoch, last int
	var decoding, committing bool
	var abort context.CancelFunc
	clearBuffer := func() {
		if abort != nil {
			abort()
			abort = nil
		}
		epoch++
		pcm = nil
		last = 0
		decoding = false
		committing = false
	}
	defer clearBuffer()
	launch := func(kind string) {
		if abort != nil {
			abort()
		}
		var task context.Context
		task, abort = context.WithCancel(ctx)
		epoch++
		decoding = true
		last = len(pcm)
		go func(epoch int, buf []byte) {
			start := time.Now()
			text, err := s.recognizeLocal(task, buf)
			e := recognition{Kind: kind, Text: text, LatencyMs: time.Since(start).Milliseconds()}
			select {
			case done <- result{epoch, e, err}:
			case <-task.Done():
			}
		}(epoch, bytes.Clone(pcm))
	}
	for {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case p, ok := <-in:
			if !ok {
				return nil
			}
			if p.kind == "clear" {
				clearBuffer()
				continue
			}
			if committing {
				return failure{409, "wait for the final transcript before sending another utterance"}
			}
			switch p.kind {
			case "audio":
				if len(pcm)+len(p.audio) > maxAudio {
					return failure{413, "commit an utterance before it exceeds one minute"}
				}
				pcm = append(pcm, p.audio...)
				if !decoding && len(pcm)-last >= sampleRate*4 {
					launch("partial")
				}
			case "commit":
				if len(pcm) < 320 {
					return failure{400, "no audio to commit"}
				}
				committing = true
				launch("final")
			default:
				return failure{400, "invalid microphone frame"}
			}
		case res := <-done:
			if res.epoch != epoch {
				continue
			}
			decoding = false
			if res.err != nil {
				return res.err
			}
			if res.e.Kind == "final" {
				clearBuffer()
			}
			if res.e.Text != "" || res.e.Kind == "final" {
				if err := send(res.e); err != nil {
					return err
				}
			}
		}
	}
}

func (s *Service) openRecognizer(ctx context.Context, provider string) (*websocket.Conn, error) {
	var path string
	var config any
	switch provider {
	case "elevenlabs":
		path = "/v1/speech-to-text/realtime?model_id=scribe_v2_realtime&audio_format=pcm_16000&commit_strategy=manual"
	case "fish":
		path = "/v1/asr/realtime?model=transcribe-stream-2"
		config = map[string]any{"type": "config", "audio": map[string]any{"format": "pcm_s16le", "sample_rate": 16000, "channels": 1}, "turn_detection": map[string]any{"mode": "manual"}, "results": map[string]any{"drafts": true, "diarize": false, "tag_audio_events": false}}
	case "openai":
		path = "/v1/realtime?intent=transcription"
		config = map[string]any{"type": "session.update", "session": map[string]any{"type": "transcription", "audio": map[string]any{"input": map[string]any{"format": map[string]any{"type": "audio/pcm", "rate": 24000}, "transcription": map[string]any{"model": "gpt-live-transcribe"}, "turn_detection": nil}}}}
	default:
		return nil, failure{400, "unknown streaming provider"}
	}
	c, err := s.connect(ctx, provider, path)
	if err != nil {
		return nil, err
	}
	c.SetReadLimit(1 << 20)
	_ = c.SetWriteDeadline(time.Now().Add(8 * time.Second))
	if config != nil {
		if err = c.WriteJSON(config); err != nil {
			c.Close()
			return nil, err
		}
	}
	return c, nil
}

// Linear interpolation keeps the OpenAI 24 kHz stream on the same sample clock
// as the 16 kHz microphone across packet boundaries.
type upsample24 struct {
	prev    int32
	phase   int
	started bool
}

func (u *upsample24) add(b []byte) []byte {
	out := make([]byte, 0, len(b)*3/2+4)
	for i := 0; i+1 < len(b); i += 2 {
		v := int32(int16(binary.LittleEndian.Uint16(b[i : i+2])))
		if !u.started {
			u.prev = v
			u.started = true
			continue
		}
		for u.phase < 3 {
			value := u.prev + (v-u.prev)*int32(u.phase)/3
			out = binary.LittleEndian.AppendUint16(out, uint16(value))
			u.phase += 2
		}
		u.phase -= 3
		u.prev = v
	}
	return out
}

type upstreamRecognition struct {
	Type        string `json:"type"`
	MessageType string `json:"message_type"`
	Text        string `json:"text"`
	Transcript  string `json:"transcript"`
	Delta       string `json:"delta"`
}

func (s *Service) listenRemote(ctx context.Context, provider string, in <-chan inputPacket, send func(recognition) error) error {
	c, err := s.openRecognizer(ctx, provider)
	if err != nil {
		return err
	}
	defer c.Close()
	stop := context.AfterFunc(ctx, func() { _ = c.Close() })
	defer stop()
	events := make(chan upstreamRecognition, 8)
	go func() {
		defer close(events)
		for {
			var event upstreamRecognition
			_ = c.SetReadDeadline(time.Now().Add(90 * time.Second))
			if c.ReadJSON(&event) != nil {
				return
			}
			select {
			case events <- event:
			case <-ctx.Done():
				return
			}
		}
	}()
	var bytesIn int
	var lastAudio []byte
	var committing, ready bool
	var partial strings.Builder
	var start time.Time
	var up upsample24
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	writePacket := func(p inputPacket) error {
		_ = c.SetWriteDeadline(time.Now().Add(8 * time.Second))
		commit := p.kind == "commit"
		switch provider {
		case "elevenlabs":
			// Send the last chunk with the commit bit instead of sending a duplicate
			// audio packet or depending on support for empty audio.
			audio := lastAudio
			lastAudio = p.audio
			if len(audio) == 0 {
				return nil
			}
			return c.WriteJSON(map[string]any{"message_type": "input_audio_chunk", "sample_rate": 16000, "audio_base_64": base64.StdEncoding.EncodeToString(audio), "commit": commit})
		case "fish":
			if commit {
				return c.WriteJSON(map[string]string{"type": "finalize"})
			}
			return c.WriteMessage(websocket.BinaryMessage, p.audio)
		case "openai":
			if commit {
				return c.WriteJSON(map[string]string{"type": "input_audio_buffer.commit"})
			}
			audio := up.add(p.audio)
			if len(audio) == 0 {
				return nil
			}
			return c.WriteJSON(map[string]string{"type": "input_audio_buffer.append", "audio": base64.StdEncoding.EncodeToString(audio)})
		}
		return errors.New("unexpected provider")
	}
	for {
		if s.localOnly(ctx) {
			return failure{403, "hosted voice disconnected by local-only policy"}
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-ticker.C:
			if committing && time.Since(start) > 30*time.Second {
				return failure{504, "speech provider did not finalize in time"}
			}
		case p, ok := <-in:
			if !ok {
				return nil
			}
			if p.kind == "clear" {
				if bytesIn == 0 {
					continue
				}
				// Provider protocols vary in their ability to forget queued data.
				// A fresh session is the only universally safe reset.
				return failure{409, "speech buffer discarded, reconnect for the next utterance"}
			}
			if !ready || committing {
				return failure{409, "wait for speech recognition to be ready"}
			}
			if p.kind == "audio" {
				bytesIn += len(p.audio)
				if bytesIn > maxAudio {
					return failure{413, "utterance exceeds one minute"}
				}
			} else if p.kind == "commit" && bytesIn >= 3200 {
				committing = true
				start = time.Now()
			} else {
				return failure{400, "invalid microphone frame or insufficient audio"}
			}
			if s.localOnly(ctx) {
				return failure{403, "hosted voice disabled"}
			}
			if err = writePacket(p); err != nil {
				return err
			}
		case e, ok := <-events:
			if !ok {
				return errors.New("upstream stream closed")
			}
			if e.MessageType != "" {
				e.Type = e.MessageType
			}
			switch e.Type {
			case "session_started", "session.updated":
				if !ready {
					ready = true
					if err := send(recognition{Kind: "ready"}); err != nil {
						return err
					}
				}
			case "partial_transcript", "draft", "conversation.item.input_audio_transcription.delta":
				if e.Delta != "" {
					if partial.Len()+len(e.Delta) > 128<<10 {
						return errors.New("transcript exceeded limit")
					}
					partial.WriteString(e.Delta)
					e.Text = partial.String()
				}
				if err = send(recognition{Kind: "partial", Text: e.Text}); err != nil {
					return err
				}
			case "committed_transcript", "committed", "conversation.item.input_audio_transcription.completed":
				if e.Transcript != "" {
					e.Text = e.Transcript
				}
				var elapsed int64
				if committing {
					elapsed = time.Since(start).Milliseconds()
				}
				partial.Reset()
				bytesIn = 0
				committing = false
				lastAudio = nil
				up = upsample24{}
				if err = send(recognition{Kind: "final", Text: e.Text, LatencyMs: elapsed}); err != nil {
					return err
				}
			default:
				if strings.HasSuffix(e.Type, "error") || strings.HasSuffix(e.Type, "failed") || e.Type == "session_done" {
					return failure{502, "speech provider ended recognition"}
				}
			}
		}
	}
}
