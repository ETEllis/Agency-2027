// Package officeai runs a verified local model inside the office process.
// It has no credentials, network access or access to other rooms' histories.
package officeai

import (
	"context"
	"encoding/json"
	"errors"
	"runtime"
	"strings"
	"sync"
	"time"
)

type Model struct {
	Path, Projector, Template string
	Context                   int
}
type Usage struct{ Input, Output int }
type Instance interface {
	Close()
	Run(context.Context, string, int, []byte, func(string) error) (Usage, error)
	Speak(context.Context, string) ([]byte, error)
}

type Engine struct {
	init     sync.Once
	access   chan struct{}
	model    Model
	instance Instance
	timer    *time.Timer
	epoch    uint64
}

func (e *Engine) lock(ctx context.Context) error {
	e.init.Do(func() { e.access = make(chan struct{}, 1) })
	select {
	case e.access <- struct{}{}:
		if e.timer != nil {
			e.timer.Stop()
			e.timer = nil
		}
		e.epoch++
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}
func (e *Engine) closeLocked() {
	if e.instance != nil {
		e.instance.Close()
		e.instance = nil
	}
}
func (e *Engine) unlock() {
	if e.instance != nil {
		version := e.epoch
		e.timer = time.AfterFunc(90*time.Second, func() {
			e.access <- struct{}{}
			if e.epoch == version {
				e.closeLocked()
			}
			<-e.access
		})
	}
	<-e.access
}
func (e *Engine) Close() { _ = e.lock(context.Background()); e.closeLocked(); e.unlock() }
func (e *Engine) load(ctx context.Context, m Model) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if e.instance != nil && e.model == m {
		return nil
	}
	e.closeLocked()
	instance, err := open(m)
	if err != nil {
		return err
	}
	e.instance, e.model = instance, m
	return ctx.Err()
}
func clean(text string) string {
	return strings.NewReplacer("<|", "< |", "<__media__>", "[media]", "\x00", " ").Replace(text)
}
func prompt(tmpl, system, user string, media bool) string {
	if runtime.GOOS == "js" {
		b, _ := json.Marshal([]string{system, user})
		return string(b)
	}
	bos, ending := "", ""
	switch tmpl {
	case "lfm3":
		bos = "<|startoftext|>"
		ending = "<think></think>"
	case "qwen3", "qwen35":
		ending = "<think>\n\n</think>\n\n"
	}
	user = clean(user)
	if media {
		user = "<__media__>" + user
	}
	return bos + "<|im_start|>system\n" + clean(system) + "<|im_end|>\n<|im_start|>user\n" + user + "<|im_end|>\n<|im_start|>assistant\n" + ending
}
func (e *Engine) Reply(ctx context.Context, m Model, system, text string, limit int, media []byte, emit func(string) error) (Usage, error) {
	if limit <= 0 || text == "" && len(media) == 0 {
		return Usage{}, errors.New("Write a brief or add a photo or recording.")
	}
	if err := e.lock(ctx); err != nil {
		return Usage{}, err
	}
	defer e.unlock()
	if err := e.load(ctx, m); err != nil {
		return Usage{}, err
	}
	return e.instance.Run(ctx, prompt(m.Template, system, text, len(media) > 0), limit, media, emit)
}
func (e *Engine) Speech(ctx context.Context, m Model, voice, words string) ([]byte, error) {
	if m.Template != "lfm3" || m.Projector == "" || voice != "female" && voice != "male" {
		return nil, errors.New("Choose a local speech model and voice.")
	}
	if err := e.lock(ctx); err != nil {
		return nil, err
	}
	defer e.unlock()
	if err := e.load(ctx, m); err != nil {
		return nil, err
	}
	line := prompt("lfm3", "Perform TTS in English using a "+voice+" voice.", words, false) + "<|audio_start|>"
	if runtime.GOOS == "js" {
		b, _ := json.Marshal([]string{voice, words})
		line = string(b)
	}
	return e.instance.Speak(ctx, line)
}
