//go:build agencyllama && cgo

package officeai

import (
	"bytes"
	"context"
	"encoding/json"
	"image"
	"image/color"
	"image/png"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestLocalPacks(t *testing.T) {
	root := os.Getenv("AGENCY_TEST_PACKS")
	if root == "" {
		t.Skip("Requires verified model downloads")
	}
	var packs []struct {
		ID, Template string
		Context      int
		Files        []struct{ Name string }
	}
	data, err := os.ReadFile("../studio/starter-packs.json")
	if err != nil {
		t.Fatal(err)
	}
	if err = json.Unmarshal(data, &packs); err != nil {
		t.Fatal(err)
	}
	var engine Engine
	defer engine.Close()
	for _, pack := range packs {
		t.Run(pack.ID, func(t *testing.T) {
			m := Model{Path: filepath.Join(root, pack.Files[0].Name), Template: pack.Template, Context: pack.Context}
			if len(pack.Files) > 1 {
				m.Projector = filepath.Join(root, pack.Files[1].Name)
			}
			check := func(system, question string, media []byte) string {
				ctx, cancel := context.WithTimeout(context.Background(), 100*time.Second)
				defer cancel()
				start := time.Now()
				first := time.Duration(0)
				var reply strings.Builder
				usage, err := engine.Reply(ctx, m, system, question, 120, media, func(piece string) error {
					if first == 0 {
						first = time.Since(start)
					}
					reply.WriteString(piece)
					return nil
				})
				text := strings.TrimSpace(reply.String())
				t.Logf("first %s, total %s, tokens %d/%d, %q", first, time.Since(start), usage.Input, usage.Output, text)
				if err != nil || usage.Input == 0 || usage.Output == 0 || text == "" {
					t.Fatal(err)
				}
				return text
			}
			answer := check("Give just the requested answer.", "What is two plus three? Answer with the number.", nil)
			if !strings.Contains(answer, "5") && !strings.Contains(strings.ToLower(answer), "five") {
				t.Error("unexpected answer")
			}
			if m.Projector != "" {
				img := image.NewRGBA(image.Rect(0, 0, 256, 256))
				for y := 0; y < 256; y++ {
					for x := 0; x < 256; x++ {
						img.Set(x, y, color.RGBA{R: 220, G: 4, B: 8, A: 255})
					}
				}
				var picture bytes.Buffer
				if err := png.Encode(&picture, img); err != nil {
					t.Fatal(err)
				}
				label := check("Name the main color of the image.", "What color fills this image? Answer in one word.", picture.Bytes())
				if !strings.Contains(strings.ToLower(label), "red") {
					t.Errorf("color missing: %s", label)
				}
			}
			if m.Template == "lfm3" {
				ctx, cancel := context.WithTimeout(context.Background(), 180*time.Second)
				defer cancel()
				start := time.Now()
				audio, err := engine.Speech(ctx, m, "female", "Please bring a picnic basket to the park.")
				if err != nil {
					t.Fatal(err)
				}
				if !bytes.HasPrefix(audio, []byte("RIFF")) {
					t.Fatal("no WAV")
				}
				t.Logf("Generated %d WAV bytes in %s", len(audio), time.Since(start))
				if dest := os.Getenv("AGENCY_TEST_SPEECH"); dest != "" {
					if err := os.WriteFile(dest, audio, 0600); err != nil {
						t.Fatal(err)
					}
				}
				words := check("Perform ASR in English.", "", audio)
				if !strings.Contains(strings.ToLower(words), "picnic") {
					t.Error("transcription did not contain picnic")
				}
			}
		})
	}
}
