package cmd

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"slices"
	"strings"
	"time"
	"unicode"

	"github.com/ETEllis/teamcode/internal/studio"
	"github.com/charmbracelet/bubbles/textinput"
	tea "github.com/charmbracelet/bubbletea"
	"github.com/charmbracelet/lipgloss"
	"github.com/charmbracelet/x/ansi"
	"github.com/spf13/cobra"
)

var studioTabs = []string{"Work", "Team", "Time", "Decisions", "Rooms", "Models", "Schedules", "Evidence"}

type studioTUI struct {
	client              studioClient
	ctx                 context.Context
	snapshot            studio.State
	input               textinput.Model
	width, height, tab  int
	sel                 [8]int
	room, preset, model string
	busy, sound, online bool
	status              string
	confirm             *studio.Action
}
type stateReply struct {
	s   studio.State
	err error
}
type actionReply struct {
	r   studio.Reply
	err error
}
type refreshAt time.Time

func studioTerminal(c *studioClient) *cobra.Command {
	return &cobra.Command{Use: "tui", Short: "Direct live work, inspect handoffs and review decisions", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, _ []string) error {
		ctx, cancel := context.WithCancel(cmd.Context())
		defer cancel()
		input := textinput.New()
		input.CharLimit = 8000
		input.Width = 70
		input.Prompt = "› "
		input.Placeholder = "What should the team do?   /help"
		m := studioTUI{client: *c, ctx: ctx, sound: os.Getenv("AGENCY_TUI_SOUNDS") == "1", input: input, width: 90, height: 28, preset: "director", model: "local", status: "Connecting to the office…"}
		_, err := tea.NewProgram(m, tea.WithAltScreen(), tea.WithContext(ctx)).Run()
		return err
	}}
}
func (m studioTUI) fetch() tea.Msg {
	ctx, cancel := context.WithTimeout(m.ctx, 6*time.Second)
	defer cancel()
	state, err := m.client.state(ctx)
	return stateReply{state, err}
}
func (m studioTUI) Init() tea.Cmd { return m.fetch }
func (m *studioTUI) submit(a studio.Action) tea.Cmd {
	if m.busy {
		m.status = "Waiting for the previous action."
		return nil
	}
	m.busy = true
	m.status = "Sending " + a.Action + "…"
	c, ctx := m.client, m.ctx
	return func() tea.Msg { r, err := c.action(ctx, a); return actionReply{r, err} }
}
func (m studioTUI) job() studio.Job {
	jobs := m.snapshot.Jobs
	if len(jobs) == 0 {
		return studio.Job{}
	}
	return jobs[len(jobs)-1-min(m.sel[0], len(jobs)-1)]
}
func (m studioTUI) decisions() []studio.Decision {
	var out []studio.Decision
	for _, d := range m.snapshot.Decisions {
		if d.Status == "pending" {
			out = append(out, d)
		}
	}
	return out
}
func (m studioTUI) events() []studio.Event {
	var events []studio.Event
	id := m.job().ID
	for _, e := range m.snapshot.Events {
		if id != "" && e.Job == id {
			events = append(events, e)
		}
	}
	return events
}
func (m *studioTUI) line(s string) tea.Cmd {
	s = strings.TrimSpace(s)
	if s == "" {
		return nil
	}
	a := studio.Action{Action: "run", Brief: s, Room: m.room, Preset: m.preset, Model: m.model}
	if strings.HasPrefix(s, "/") {
		command, tail, _ := strings.Cut(s[1:], " ")
		tail = strings.TrimSpace(tail)
		a = studio.Action{Action: command, Job: m.job().ID}
		switch command {
		case "setup":
			launch, ctx := m.client, m.ctx
			return func() tea.Msg { return actionReply{studio.Reply{Text: "Opening Setup…"}, launch.openSetup(ctx)} }
		case "sound":
			switch tail {
			case "on":
				m.sound = true
				m.status = "Sounds on · /sound off to mute"
				return m.cue("select")
			case "off":
				m.sound = false
				m.status = "Sounds off"
			default:
				m.status = "/sound on or /sound off"
			}
			return nil
		case "help":
			m.status = "/setup  /sound on|off  /team ID  /model ID  /say TEXT  /to AGENT TEXT  /revise BRIEF  /switch ID  /reassign OLD NEW  /branch  /save NAME  /pause  /resume  /retry  /cancel"
			return nil
		case "team":
			m.preset = tail
			m.status = "Team · " + tail
			return m.cue("select")
		case "model":
			m.model = tail
			m.status = "Model · " + tail
			return nil
		case "new":
			m.room = ""
			m.status = "The next assignment will start a new project."
			return nil
		case "reassign":
			a.Actor, a.Target, _ = strings.Cut(tail, " ")
		case "switch":
			a.Model = tail
		case "revise":
			a.Brief = tail
		case "branch":
			a.Model = m.model
			a.Preset = m.preset
			a.Brief = tail
		case "save":
			a.Action = "saveTeam"
			a.Name = tail
		case "say", "to":
			a.Job = ""
			a.Room = m.room
			if a.Room == "" {
				a.Room = m.job().Room
			}
			a.Action = "message"
			a.Text = tail
			if command == "to" {
				a.Action = "delegate"
				a.Target, a.Text, _ = strings.Cut(tail, " ")
			}
		case "pause", "resume", "retry", "cancel":
		case "test":
			a.Job = ""
			a.Model = m.model
		case "json":
			if json.Unmarshal([]byte(tail), &a) != nil || a.Key != "" || a.Action == "pair" {
				m.status = "Use studio action on stdin for private credentials or pairing."
				return nil
			}
		default:
			m.status = "Unknown command. Type /help."
			return nil
		}
	}
	if a.Action == "decide" || a.Action == "cancel" {
		m.confirm = &a
		return nil
	}
	return m.submit(a)
}
func (m studioTUI) Update(msg tea.Msg) (tea.Model, tea.Cmd) {
	var c tea.Cmd
	priorTab, priorSelection := m.tab, m.sel[m.tab]
	var cue string
	switch v := msg.(type) {
	case stateReply:
		if m.online && m.sound && v.err == nil {
			cue = transitionSound(m.snapshot, v.s)
		}
		m.online = v.err == nil
		if v.err != nil {
			m.status = "Offline · " + v.err.Error()
		} else {
			if m.snapshot.Rev == 0 || strings.HasPrefix(m.status, "Offline") {
				m.status = "Connected · press i to start · /setup for models and voice"
				if v.s.DefaultModel != "" {
					m.model = v.s.DefaultModel
				}
			}
			id := m.job().ID
			m.snapshot = v.s
			if id != "" && m.sel[0] > 0 {
				for i, j := range v.s.Jobs {
					if j.ID == id {
						m.sel[0] = len(v.s.Jobs) - 1 - i
					}
				}
			}
		}
		c = tea.Tick(2*time.Second, func(t time.Time) tea.Msg { return refreshAt(t) })
	case refreshAt:
		c = m.fetch
	case actionReply:
		m.busy = false
		if v.err != nil {
			m.status = v.err.Error()
		} else {
			cue = "send"
			m.status = firstLine(v.r.Text, "Recorded · "+v.r.ID)
			if v.r.ID != "" {
				m.sel[0] = 0
			}
		}
	case tea.WindowSizeMsg:
		m.width = v.Width
		m.height = v.Height
		m.input.Width = max(8, v.Width-8)
	case tea.KeyMsg:
		key := v.String()
		if key == "ctrl+c" {
			return m, tea.Quit
		}
		if m.confirm != nil {
			if key == "y" {
				c = m.submit(*m.confirm)
			} else {
				m.status = "Choice cancelled"
			}
			m.confirm = nil
			return m, c
		}
		if m.input.Focused() {
			switch key {
			case "esc":
				m.input.Blur()
			case "enter":
				if !m.busy {
					c = m.line(m.input.Value())
					m.input.SetValue("")
					m.input.Blur()
				}
			default:
				m.input, c = m.input.Update(msg)
			}
			return m, c
		}
		switch key {
		case "q":
			return m, tea.Quit
		case "i", "/":
			if key == "/" {
				m.input.SetValue("/")
				m.input.CursorEnd()
			}
			c = m.input.Focus()
		case "left", "shift+tab", "h":
			m.tab = (m.tab + len(studioTabs) - 1) % len(studioTabs)
		case "right", "tab", "l":
			m.tab = (m.tab + 1) % len(studioTabs)
		case "down", "j":
			m.sel[m.tab]++
		case "up", "k":
			m.sel[m.tab] = max(0, m.sel[m.tab]-1)
		case "home":
			m.sel[m.tab] = 0
		case "1", "2", "3", "4", "5", "6", "7", "8":
			m.tab = int(key[0] - '1')
		case "a", "d":
			decisions := m.decisions()
			if m.tab == 3 && len(decisions) > 0 {
				d := decisions[min(m.sel[3], len(decisions)-1)]
				yes := key == "a"
				m.confirm = &studio.Action{Action: "decide", ID: d.ID, Approve: &yes}
			}
		case "enter":
			switch m.tab {
			case 0:
				m.tab = 2
				m.sel[2] = 0
			case 1:
				if n := len(m.snapshot.Presets); n > 0 {
					m.preset = m.snapshot.Presets[min(n-1, m.sel[1])].ID
					c = m.input.Focus()
				}
			case 2:
				ev := m.events()
				if len(ev) > 0 {
					e := ev[len(ev)-1-min(len(ev)-1, m.sel[2])]
					if e.Cause != "" {
						for i, prior := range ev {
							if prior.ID == e.Cause {
								m.sel[2] = len(ev) - 1 - i
								break
							}
						}
					}
				}
			case 4:
				if n := len(m.snapshot.Rooms); n > 0 {
					m.room = m.snapshot.Rooms[min(n-1, m.sel[4])].ID
					m.status = "Room selected. /say or /to to send a message."
				}
			case 5:
				if n := len(m.snapshot.Profiles); n > 0 {
					m.model = m.snapshot.Profiles[min(n-1, m.sel[5])].ID
					m.status = "Model selected for new work. /switch ID for a current job."
				}
			case 6:
				if n := len(m.snapshot.Schedules); n > 0 {
					c = m.submit(studio.Action{Action: "toggleSchedule", ID: m.snapshot.Schedules[min(n-1, m.sel[6])].ID})
				}
			case 7:
				if files := m.job().Artifacts; len(files) > 0 {
					m.status = "agency studio artifact " + files[min(m.sel[7], len(files)-1)].ID + " > artifact"
				}
			}
		case "p":
			cmd := "pause"
			if m.job().Status == "paused" {
				cmd = "resume"
			}
			c = m.line("/" + cmd)
		case "?":
			c = m.line("/help")
		}
	default:
		if m.input.Focused() {
			m.input, c = m.input.Update(msg)
		}
	}
	rows, _ := m.rows()
	m.sel[m.tab] = min(m.sel[m.tab], max(0, len(rows)-1))
	if _, key := msg.(tea.KeyMsg); key {
		if m.tab != priorTab {
			cue = "switch"
		} else if m.tab == 2 && m.sel[2] != priorSelection {
			cue = "step"
		}
	}
	if fx := m.cue(cue); fx != nil {
		c = tea.Batch(c, fx)
	}
	return m, c
}
func firstLine(v, fallback string) string {
	if v == "" {
		return fallback
	}
	s, _, _ := strings.Cut(v, "\n")
	return s
}
func cleanTerm(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsControl(r) || unicode.Is(unicode.Cf, r) {
			return ' '
		}
		return r
	}, s)
}
func (m studioTUI) rows() ([]string, []string) {
	var rows, details []string
	add := func(s, d string) { rows = append(rows, cleanTerm(s)); details = append(details, cleanTerm(d)) }
	s := m.snapshot
	switch m.tab {
	case 0:
		for i := len(s.Jobs) - 1; i >= 0; i-- {
			j := s.Jobs[i]
			add(fmt.Sprintf("%3d%%  %-10s  %s", j.Progress, j.Status, j.Title), j.Preset+" · "+j.Model+" · "+firstLine(j.Result, j.Brief))
		}
	case 1:
		for _, p := range s.Presets {
			var names []string
			for _, r := range p.Roles {
				names = append(names, r.Name)
			}
			add(p.Name+"   "+p.Summary, strings.Join(names, " → ")+"  ·  "+strings.Join(p.Access, ", "))
		}
	case 2:
		e := m.events()
		slices.Reverse(e)
		for _, v := range e {
			dest := ""
			if v.Target != "" {
				dest = " → " + v.Target
			}
			add(fmt.Sprintf("%3d%%  %-11s %s%s  %s", v.Progress, v.Kind, v.Actor, dest, v.Text), v.Text+"  "+v.Artifact)
		}
	case 3:
		for _, d := range m.decisions() {
			add(d.Title+"   "+d.Detail, d.Before+"  →  "+d.After)
		}
	case 4:
		for _, r := range s.Rooms {
			msg := ""
			for n := len(s.Events) - 1; n >= 0; n-- {
				if e := s.Events[n]; e.Room == r.ID {
					msg = e.Text
					break
				}
			}
			add(r.Name+"  ·  "+r.Kind+"   "+msg, strings.Join(r.Members, ", "))
		}
	case 5:
		for _, p := range s.Profiles {
			add(fmt.Sprintf("%s  ·  %s   %s   local %t   ready %t", p.ID, p.Name, p.Model, p.Local, p.Ready), p.Provider+" · "+p.BaseURL+" · "+p.Effort+" → "+p.EffectiveEffort)
		}
	case 6:
		for _, q := range s.Schedules {
			add(fmt.Sprintf("%s · %s · %s   paused %t", q.Name, q.Zone, q.At, q.Paused), q.Trigger+"  "+q.Brief)
		}
	case 7:
		for _, a := range m.job().Artifacts {
			add(fmt.Sprintf("%s   %d bytes", a.Name, a.Size), a.ID+" · "+a.SHA256)
		}
	}
	return rows, details
}
func (m studioTUI) View() string {
	mark := lipgloss.NewStyle().Foreground(lipgloss.AdaptiveColor{Light: "#101114", Dark: "#FFFFFF"}).Bold(true)
	gold := lipgloss.NewStyle().Foreground(lipgloss.Color("#E2B76D")).Bold(true)
	cyan := lipgloss.NewStyle().Foreground(lipgloss.Color("#5EB7C7"))
	subtle := lipgloss.NewStyle().Foreground(lipgloss.AdaptiveColor{Light: "#495466", Dark: "#A5AFBE"})
	width := max(14, m.width-4)
	fit := func(v string) string { return ansi.Truncate(v, width, "…") }
	var lines []string
	appendLine := func(v string) { lines = append(lines, "  "+fit(v)) }
	appendLine(mark.Render(" A G E N C Y ") + "  Your intent, multiplied.   " + cyan.Render(fmt.Sprintf("%d decisions", len(m.decisions()))))
	var tabs []string
	for k, label := range studioTabs {
		item := fmt.Sprintf("%d %s", k+1, label)
		if k == m.tab {
			item = gold.Render(item)
		}
		tabs = append(tabs, item)
	}
	if m.width < 92 {
		appendLine(tabs[m.tab] + "   ← / → change view")
	} else {
		appendLine(strings.Join(tabs, "  "))
	}
	appendLine(subtle.Render(strings.Repeat("─", width)))
	rows, details := m.rows()
	pos := min(m.sel[m.tab], max(0, len(rows)-1))
	count := max(2, m.height-12)
	offset := max(0, pos-count+1)
	for n := 0; n < count; n++ {
		i := n + offset
		switch {
		case len(rows) == 0 && n == 0:
			appendLine("Nothing here yet. Press 2 to choose a team.")
		case i >= len(rows):
			appendLine("")
		case i == pos:
			appendLine(cyan.Render(fit("› " + rows[i])))
		default:
			appendLine("  " + rows[i])
		}
	}
	detail := ""
	if len(details) > 0 {
		detail = details[pos]
	}
	wrapped := strings.Split(ansi.Hardwrap(detail, width, true), "\n")
	for n := 0; n < 3; n++ {
		if n < len(wrapped) {
			appendLine(wrapped[n])
		} else {
			appendLine("")
		}
	}
	appendLine(subtle.Render(strings.Repeat("─", width)))
	appendLine(gold.Render(cleanTerm(m.preset)) + "   " + cleanTerm(m.model) + "   " + cleanTerm(firstLine(m.room, "New project")))
	if m.confirm != nil {
		what := m.confirm.Action
		if m.confirm.Approve != nil {
			if *m.confirm.Approve {
				what = "Approve"
			} else {
				what = "Decline"
			}
		}
		appendLine(gold.Render(what + "?  y confirm · any other key cancels"))
	} else {
		appendLine(m.input.View())
	}
	appendLine(subtle.Render(cleanTerm(m.status)))
	controls := "i compose · / command · ↑↓ select · enter inspect · p pause · ? help · q quit"
	if m.tab == 3 {
		controls = "a approve · d decline · ↑↓ select · q quit"
	}
	appendLine(controls)
	return strings.Join(lines, "\n")
}
