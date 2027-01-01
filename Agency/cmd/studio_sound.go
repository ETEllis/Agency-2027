package cmd

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"runtime"
	"sync"
	"time"

	"github.com/ETEllis/teamcode/internal/studio"
	tea "github.com/charmbracelet/bubbletea"
)

// The remote host supplies state, never a sound path or a command. Playback
// is opt-in and entirely local to this terminal. Drop bursts instead of
// queueing an outdated sequence of signals.
var cuePlaying sync.Mutex

func (m studioTUI) cue(name string) tea.Cmd {
	if !m.sound || m.ctx == nil || name == "" {
		return nil
	}
	return func() tea.Msg {
		if !cuePlaying.TryLock() {
			return nil
		}
		defer cuePlaying.Unlock()
		if m.ctx.Err() != nil {
			return nil
		}
		data, err := studio.Cue(name)
		if err != nil {
			return nil
		}
		ctx, cancel := context.WithTimeout(m.ctx, 2*time.Second)
		defer cancel()
		switch runtime.GOOS {
		case "darwin":
			f, err := os.CreateTemp("", "agency-cue-*.wav")
			if err != nil {
				return nil
			}
			defer os.Remove(f.Name())
			_, err = f.Write(data)
			if f.Close() != nil || err != nil {
				return nil
			}
			_ = exec.CommandContext(ctx, "/usr/bin/afplay", "-v", "0.5", f.Name()).Run()
		case "linux":
			for _, app := range []string{"/usr/bin/paplay", "/usr/bin/aplay"} {
				if _, err := os.Stat(app); err != nil {
					continue
				}
				player := exec.CommandContext(ctx, app)
				player.Stdin = bytes.NewReader(data)
				_ = player.Run()
				break
			}
		}
		return nil
	}
}

func transitionSound(previous, next studio.State) string {
	if previous.Rev == 0 || next.Rev <= previous.Rev {
		return ""
	}
	decisions := make(map[string]bool, len(previous.Decisions))
	for _, d := range previous.Decisions {
		decisions[d.ID] = true
	}
	for _, d := range next.Decisions {
		if d.Status == "pending" && !decisions[d.ID] {
			return "review"
		}
	}
	active := make(map[string]bool)
	for _, j := range previous.Jobs {
		switch j.Status {
		case "running", "queued", "paused", "waiting":
			active[j.ID] = true
		}
	}
	var cue string
	for _, j := range next.Jobs {
		if !active[j.ID] {
			continue
		}
		switch j.Status {
		case "failed":
			return "attention"
		case "done":
			cue = "complete"
		}
	}
	return cue
}
