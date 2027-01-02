package studiovoice

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const (
	sampleRate = 16000
	maxAudio   = 60 * sampleRate * 2
)

func asWAV(pcm []byte, rate int) []byte {
	b := make([]byte, 44+len(pcm))
	copy(b, "RIFF")
	put := binary.LittleEndian.PutUint32
	put(b[4:], uint32(len(b)-8))
	copy(b[8:], "WAVEfmt ")
	put(b[16:], 16)
	binary.LittleEndian.PutUint16(b[20:], 1)
	binary.LittleEndian.PutUint16(b[22:], 1)
	put(b[24:], uint32(rate))
	put(b[28:], uint32(rate*2))
	binary.LittleEndian.PutUint16(b[32:], 2)
	binary.LittleEndian.PutUint16(b[34:], 16)
	copy(b[36:], "data")
	put(b[40:], uint32(len(pcm)))
	copy(b[44:], pcm)
	return b
}

// Extract just the PCM payload. Do not upload container metadata or accept
// compressed audio disguised as PCM input. macOS say can emit extra RIFF chunks.
func wavPCM(data []byte) ([]byte, error) {
	bad := errors.New("expected mono PCM16 WAV at 16000 Hz")
	le := binary.LittleEndian
	if len(data) < 44 || string(data[:4]) != "RIFF" || string(data[8:12]) != "WAVE" || uint64(le.Uint32(data[4:8]))+8 != uint64(len(data)) {
		return nil, bad
	}
	format := false
	for i := 12; i+8 <= len(data); {
		n := int(le.Uint32(data[i+4 : i+8]))
		if n < 0 || n > len(data)-i-8 {
			return nil, bad
		}
		payload := data[i+8 : i+8+n]
		switch string(data[i : i+4]) {
		case "fmt ":
			if format || len(payload) < 16 || le.Uint16(payload) != 1 || le.Uint16(payload[2:]) != 1 || le.Uint32(payload[4:]) != sampleRate || le.Uint16(payload[12:]) != 2 || le.Uint16(payload[14:]) != 16 {
				return nil, bad
			}
			format = true
		case "data":
			if !format || n == 0 || n%2 != 0 {
				return nil, bad
			}
			return payload, nil
		}
		i += n + 8 + (n & 1)
	}
	return nil, bad
}

func executable(name string) string {
	if p, err := exec.LookPath(name); err == nil && filepath.IsAbs(p) {
		return p
	}
	if runtime.GOOS == "darwin" {
		for _, dir := range []string{"/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"} {
			path := filepath.Join(dir, name)
			if _, err := exec.LookPath(path); err == nil {
				return path
			}
		}
	}
	return ""
}

func localTTS() string {
	if runtime.GOOS == "darwin" {
		return executable("say")
	}
	return executable("espeak-ng")
}

func whisperAvailable() bool {
	p := os.Getenv("AGENCY_WHISPER_MODEL")
	helper, backend := os.Getenv("AGENCY_WHISPER_HELPER"), os.Getenv("AGENCY_WHISPER_CPU_BACKEND")
	if helper != "" {
		if !filepath.IsAbs(helper) || !filepath.IsAbs(backend) || executable(helper) == "" {
			return false
		}
		if info, e := os.Stat(backend); e != nil || !info.Mode().IsRegular() {
			return false
		}
	}
	if !filepath.IsAbs(p) || (helper == "" && executable("whisper-cli") == "") {
		return false
	}
	info, err := os.Stat(p)
	return err == nil && info.Mode().IsRegular() && info.Size() > 1024*1024
}

var voiceLine = regexp.MustCompile(`^(.+?)\s+([a-zA-Z]{2,3}[_-][a-zA-Z0-9_-]+)\s+#`)

func hostVoices(ctx context.Context) []Voice {
	path := localTTS()
	if path == "" {
		return []Voice{}
	}
	result := []Voice{{ID: "local:default", Name: "System voice", Provider: "local", Description: "Voice on the Agency host", Preview: true}}
	seen := map[string]bool{}
	if runtime.GOOS != "darwin" {
		return result
	}
	ctx, cancel := context.WithTimeout(ctx, 6*time.Second)
	defer cancel()
	data, err := exec.CommandContext(ctx, path, "-v", "?").Output()
	if err != nil {
		return result
	}
	for _, line := range strings.Split(string(data), "\n") {
		parts := voiceLine.FindStringSubmatch(line)
		if len(parts) != 3 || !validVoiceID("local:"+parts[1]) {
			continue
		}
		if seen[parts[1]] {
			continue
		}
		seen[parts[1]] = true
		result = append(result, Voice{ID: "local:" + parts[1], Name: parts[1], Language: parts[2], Provider: "local", Preview: true})
	}
	return result
}

func (s *Service) hasLocalSpeech() bool { return s.cb.HasLocalSpeech != nil && s.cb.HasLocalSpeech() }
func (s *Service) localVoices(ctx context.Context) []Voice {
	voices := hostVoices(ctx)
	if !s.hasLocalSpeech() {
		return voices
	}
	return append([]Voice{
		{ID: "local:agency-female", Name: "Alto · Liquid", Language: "en", Provider: "local", Description: "On-device speech with LFM3 Omni", Preview: true},
		{ID: "local:agency-male", Name: "Baritone · Liquid", Language: "en", Provider: "local", Description: "On-device speech with LFM3 Omni", Preview: true},
	}, voices...)
}
func (s *Service) synthLocal(ctx context.Context, voice, text string, opts Options) ([]byte, error) {
	if strings.HasPrefix(voice, "agency-") || (voice == "default" && localTTS() == "" && s.hasLocalSpeech()) {
		if !s.hasLocalSpeech() || s.cb.LocalSpeech == nil {
			return nil, failure{409, "Reopen the downloaded voice model or choose a system voice."}
		}
		if voice == "default" {
			voice = "agency-female"
		}
		return s.cb.LocalSpeech(ctx, strings.TrimPrefix(voice, "agency-"), text)
	}
	p := localTTS()
	if p == "" {
		return nil, failure{503, "host speech synthesis unavailable"}
	}
	if voice != "default" {
		found := false
		for _, v := range hostVoices(ctx) {
			if v.ID == "local:"+voice {
				found = true
				break
			}
		}
		if !found {
			return nil, failure{400, "choose an installed voice"}
		}
	}
	speed := 1.0
	if opts.Speed != nil {
		speed = *opts.Speed
	}
	ctx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	// Voice names are selected from an allowlist, text is never a command-line
	// argument, and macOS inline speech commands are disabled.
	text = strings.NewReplacer("[[", "(", "]]", ")", "\x00", " ").Replace(text)
	var cmd *exec.Cmd
	if runtime.GOOS == "darwin" {
		tmp, err := os.CreateTemp(s.dir, "reply-*.wav")
		if err != nil {
			return nil, err
		}
		tmp.Close()
		defer os.Remove(tmp.Name())
		args := []string{"--file-format=WAVE", "--data-format=LEI16@16000", "-o", tmp.Name(), "-r", strconv.Itoa(int(180 * speed)), "-f", "-"}
		if voice != "default" {
			args = append(args, "-v", voice)
		}
		cmd = exec.CommandContext(ctx, p, args...)
		cmd.Stdin = strings.NewReader(text + "\n")
		if err := cmd.Run(); err != nil {
			return nil, errors.New("host speech generation failed")
		}
		f, err := os.Open(tmp.Name())
		if err != nil {
			return nil, err
		}
		defer f.Close()
		wav, err := io.ReadAll(io.LimitReader(f, 24<<20))
		if err != nil {
			return nil, err
		}
		pcm, err := wavPCM(wav)
		if err != nil {
			return nil, err
		}
		return asWAV(pcm, sampleRate), nil
	}
	cmd = exec.CommandContext(ctx, p, "-s", strconv.Itoa(int(175*speed)), "--stdout", "--stdin")
	cmd.Stdin = strings.NewReader(text + "\n")
	wav, err := cmd.Output()
	if err != nil || len(wav) < 44 {
		return nil, errors.New("host speech generation failed")
	}
	// espeak-ng writes streaming lengths. Replace them with the closed byte count.
	if string(wav[:4]) != "RIFF" || string(wav[36:40]) != "data" {
		return nil, errors.New("invalid host speech")
	}
	binary.LittleEndian.PutUint32(wav[4:8], uint32(len(wav)-8))
	binary.LittleEndian.PutUint32(wav[40:44], uint32(len(wav)-44))
	return wav, nil
}

func (s *Service) recognizeLocal(ctx context.Context, pcm []byte) (string, error) {
	if !whisperAvailable() && s.hasLocalSpeech() && s.cb.LocalListen != nil {
		if len(pcm) > sampleRate*2*30 {
			return "", failure{400, "Keep the recording under 30 seconds."}
		}
		return s.cb.LocalListen(ctx, asWAV(pcm, sampleRate))
	}
	if !whisperAvailable() {
		return "", failure{503, "configure whisper-cli and AGENCY_WHISPER_MODEL on the host"}
	}
	select {
	case s.decodeSlots <- struct{}{}:
	case <-ctx.Done():
		return "", ctx.Err()
	}
	defer func() { <-s.decodeSlots }()
	if helper := os.Getenv("AGENCY_WHISPER_HELPER"); helper != "" {
		ctx, cancel := context.WithTimeout(ctx, 60*time.Second)
		defer cancel()
		lang := os.Getenv("AGENCY_WHISPER_LANGUAGE")
		if lang == "" {
			lang = "en"
		}
		cmd := exec.CommandContext(ctx, helper, os.Getenv("AGENCY_WHISPER_MODEL"), os.Getenv("AGENCY_WHISPER_CPU_BACKEND"), lang)
		cmd.Stdin = bytes.NewReader(pcm)
		cmd.Env = []string{"PATH=/usr/bin:/bin", "TMPDIR=" + os.TempDir(), "OMP_NUM_THREADS=2", "VECLIB_MAXIMUM_THREADS=2", "AGENCY_WHISPER_BLAS=" + os.Getenv("AGENCY_WHISPER_BLAS")}
		data, e := cmd.Output()
		if e != nil {
			return "", fmt.Errorf("local speech worker: %w", e)
		}
		return strings.TrimSpace(string(data)), nil
	}
	tmp, err := os.CreateTemp(s.dir, "speech-*.wav")
	if err != nil {
		return "", err
	}
	defer os.Remove(tmp.Name())
	_, err = tmp.Write(asWAV(pcm, sampleRate))
	closeErr := tmp.Close()
	if err != nil || closeErr != nil {
		return "", errors.New("could not buffer speech")
	}
	ctx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()
	lang := os.Getenv("AGENCY_WHISPER_LANGUAGE")
	if lang == "" {
		lang = "en"
	}
	cmd := exec.CommandContext(ctx, executable("whisper-cli"), "-m", os.Getenv("AGENCY_WHISPER_MODEL"), "-l", lang, "-t", "2", "-ng", "-nt", "-np", "-f", tmp.Name())
	var out bytes.Buffer
	cmd.Stdout = &out
	if err := cmd.Run(); err != nil {
		return "", fmt.Errorf("whisper.cpp: %w", err)
	}
	return strings.TrimSpace(out.String()), nil
}
