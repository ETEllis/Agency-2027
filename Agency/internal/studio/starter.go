package studio

import (
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/ETEllis/teamcode/internal/officeai"
	"github.com/ETEllis/teamcode/internal/studiovoice"
)

// The app never executes downloaded code. These immutable manifests name only
// model data; the native inference library ships in the signed application.
//
//go:embed starter-packs.json
var starterManifest []byte

type packFile struct {
	Name, SHA256 string
	Bytes        int64
}
type modelPack struct {
	ID, Name, Repo, Revision, Template, Detail, License string
	Context                                             int
	Files                                               []packFile
}

var packs = func() []modelPack {
	var list []modelPack
	if err := json.Unmarshal(starterManifest, &list); err != nil || len(list) == 0 {
		panic("invalid built-in model manifest")
	}
	return list
}()

func engineEnabled() bool { return officeai.Enabled }
func findPack(id string) (modelPack, bool) {
	for _, p := range packs {
		if p.ID == id {
			return p, true
		}
	}
	return modelPack{}, false
}
func (p modelPack) size() int64 {
	var n int64
	for _, f := range p.Files {
		n += f.Bytes
	}
	return n
}
func (p modelPack) dir(root string) string { return filepath.Join(root, "models", p.ID, p.Revision) }
func (p modelPack) file(root string, index int) string {
	return filepath.Join(p.dir(root), p.Files[index].Name)
}
func (p modelPack) model(root string) officeai.Model {
	if runtime.GOOS == "js" {
		m := officeai.Model{Path: p.ID, Context: p.Context, Template: p.Template}
		if len(p.Files) > 1 {
			m.Projector = p.ID
		}
		return m
	}
	m := officeai.Model{Path: p.file(root, 0), Template: p.Template, Context: p.Context}
	if len(p.Files) > 1 {
		m.Projector = p.file(root, 1)
	}
	return m
}
func fileBytes(path string) int64 {
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() {
		return 0
	}
	return info.Size()
}
func (p modelPack) present(root string) bool {
	if browserInstalled != nil {
		return browserInstalled(p.ID)
	}
	for i, f := range p.Files {
		if fileBytes(p.file(root, i)) != f.Bytes {
			return false
		}
	}
	return true
}

type starterChoice struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	State     string `json:"state"`
	Detail    string `json:"detail"`
	ProfileID string `json:"profileID"`
	Bytes     int64  `json:"bytes"`
	License   string `json:"license"`
	Source    string `json:"source"`
}
type starterStatus struct {
	starterChoice
	Received int64           `json:"received"`
	Choices  []starterChoice `json:"choices"`
}

var browserInstalled func(string) bool
var browserFetch func(context.Context, modelPack, int, func(int64)) error

type starters struct {
	mu                sync.Mutex
	id, state, detail string
	downloaded        int64
	cancel            context.CancelFunc
	verified          sync.Map
	engine            officeai.Engine
	client            *http.Client
}

func (s *starters) update(n int64, msg string) {
	s.mu.Lock()
	s.downloaded = n
	s.detail = msg
	s.mu.Unlock()
}
func (o *Office) starterInfo() starterStatus {
	o.starters.mu.Lock()
	selected, phase, detail, received := o.starters.id, o.starters.state, o.starters.detail, o.starters.downloaded
	o.starters.mu.Unlock()
	o.mu.RLock()
	active := ""
	if p := o.d.profile("starter"); p != nil && p.Provider == "starter" && p.Ready {
		active = p.Model
	}
	o.mu.RUnlock()
	result := starterStatus{Choices: []starterChoice{}}
	if !officeai.Enabled {
		result.State = "unavailable"
		result.Detail = "Use the full Agency app for model downloads, or connect a service."
		return result
	}
	selected = first(selected, active)
	space := freeBytes(o.dir)
	for _, p := range packs {
		row := starterChoice{ID: p.ID, Name: p.Name, Bytes: p.size(), Detail: p.Detail, State: "available", Source: "https://huggingface.co/" + p.Repo, License: p.License}
		switch {
		case p.ID == active && p.present(o.dir):
			row.State = "ready"
			row.ProfileID = "starter"
		case p.present(o.dir):
			row.State = "installed"
		case space > 0 && space < p.size()+(160<<20):
			row.State = "unavailable"
			row.Detail = "Free some space to download this model."
		}
		if p.ID == selected || (selected == "" && result.ID == "" && row.State != "unavailable") {
			result.starterChoice = row
		}
		result.Choices = append(result.Choices, row)
	}
	if result.ID == "" {
		result.starterChoice = result.Choices[0]
	}
	if phase == "installing" || phase == "failed" {
		result.State = phase
		result.Detail = detail
		result.Received = received
	}
	if result.State == "ready" {
		result.Received = result.Bytes
		result.Detail = "Ready on this device."
	}
	return result
}

func (o *Office) starterHandler(h http.Handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		current := o.starterInfo()
		if r.Method == "GET" {
			jsonOut(w, 200, current)
			return
		}
		var in struct {
			ID     string
			Action string
		}
		if err := decodeBody(w, r, &in); err != nil {
			fail(w, 400, "Choose one of these models.")
			return
		}
		if !officeai.Enabled {
			fail(w, 409, current.Detail)
			return
		}
		s := &o.starters
		if in.Action == "cancel" {
			s.mu.Lock()
			if s.cancel != nil {
				s.cancel()
			}
			s.mu.Unlock()
			jsonOut(w, 200, o.starterInfo())
			return
		}
		if in.Action != "" && in.Action != "install" {
			fail(w, 400, "Choose Install or Cancel.")
			return
		}
		p, ok := findPack(first(in.ID, current.ID))
		if !ok {
			fail(w, 400, "Choose one of these models.")
			return
		}
		for _, row := range current.Choices {
			if row.ID == p.ID && row.State == "unavailable" {
				fail(w, 409, row.Detail)
				return
			}
		}
		s.mu.Lock()
		if s.state == "installing" {
			same := s.id == p.ID
			s.mu.Unlock()
			if same {
				jsonOut(w, 200, o.starterInfo())
			} else {
				fail(w, 409, "Another model is downloading. Wait for it or cancel its download.")
			}
			return
		}
		if o.ctx.Err() != nil {
			s.mu.Unlock()
			fail(w, 409, "Reopen the office to continue.")
			return
		}
		ctx, cancel := context.WithCancel(o.ctx)
		s.id, s.state, s.detail, s.downloaded, s.cancel = p.ID, "installing", "Preparing the model…", 0, cancel
		o.wg.Add(1)
		s.mu.Unlock()
		device := requestDevice(r.Context()).ID
		go func() {
			defer o.wg.Done()
			defer cancel()
			err := o.installPack(ctx, p, device, h)
			s.mu.Lock()
			defer s.mu.Unlock()
			s.cancel = nil
			if err == nil {
				s.state = "ready"
				s.detail = "Ready on this device."
				return
			}
			s.state = "failed"
			s.detail = err.Error()
			if ctx.Err() != nil {
				s.detail = "Download paused. Select this model to resume."
			}
		}()
		jsonOut(w, 200, o.starterInfo())
	}
}

func remoteForPack() *http.Client {
	return &http.Client{Timeout: 45 * time.Minute, CheckRedirect: func(r *http.Request, prior []*http.Request) error {
		host := strings.ToLower(r.URL.Hostname())
		if len(prior) > 6 || r.URL.Scheme != "https" || r.URL.User != nil || r.URL.Port() != "" ||
			!(host == "huggingface.co" || strings.HasSuffix(host, ".huggingface.co") || strings.HasSuffix(host, ".hf.co")) {
			return http.ErrUseLastResponse
		}
		return nil
	}}
}
func verifyFile(p string, f packFile) bool {
	if fileBytes(p) != f.Bytes {
		return false
	}
	file, err := os.Open(p)
	if err != nil {
		return false
	}
	defer file.Close()
	hash := sha256.New()
	n, err := io.Copy(hash, io.LimitReader(file, f.Bytes+1))
	return err == nil && n == f.Bytes && hex.EncodeToString(hash.Sum(nil)) == f.SHA256
}

type byteMeter struct {
	base    int64
	current int64
	last    time.Time
	owner   *starters
}

func (b *byteMeter) Write(p []byte) (int, error) {
	b.current += int64(len(p))
	if time.Since(b.last) > 160*time.Millisecond {
		b.owner.update(b.base+b.current, "Downloading…")
		b.last = time.Now()
	}
	return len(p), nil
}
func (s *starters) fetchFile(ctx context.Context, dir string, p modelPack, index int, base int64) error {
	f := p.Files[index]
	dst := p.file(dir, index)
	part := dst + ".part"
	if browserFetch != nil {
		return browserFetch(ctx, p, index, func(n int64) { s.update(base+n, "Downloading into this browser…") })
	}
	if verifyFile(dst, f) {
		return nil
	}
	if fileBytes(part) >= f.Bytes {
		if verifyFile(part, f) {
			if os.Rename(part, dst) == nil {
				return nil
			}
		}
		if os.Remove(part) != nil {
			return errors.New("Unable to replace a partial download. Check storage.")
		}
	}
	offset := fileBytes(part)
	if info, err := os.Lstat(part); err == nil && !info.Mode().IsRegular() {
		return errors.New("The download folder is unavailable.")
	}
	req, err := http.NewRequestWithContext(ctx, "GET", "https://huggingface.co/"+p.Repo+"/resolve/"+p.Revision+"/"+f.Name, nil)
	if err != nil {
		return errors.New("Invalid download manifest.")
	}
	req.Header.Set("Accept-Encoding", "identity")
	if offset > 0 {
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", offset))
	}
	client := s.client
	if client == nil {
		client = remoteForPack()
	}
	resp, err := client.Do(req)
	if err != nil {
		return errors.New("Couldn’t reach the model library. Check your network and resume.")
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusOK:
		offset = 0
	case http.StatusPartialContent:
		if resp.Header.Get("Content-Range") != fmt.Sprintf("bytes %d-%d/%d", offset, f.Bytes-1, f.Bytes) {
			return errors.New("This download could not resume safely. Retry.")
		}
	default:
		return errors.New("The model library is unavailable. Choose another model or retry.")
	}
	if resp.ContentLength >= 0 && resp.ContentLength != f.Bytes-offset {
		return errors.New("Download size mismatch. No model was installed.")
	}
	flags := os.O_WRONLY | os.O_CREATE | os.O_APPEND
	if offset == 0 {
		flags = os.O_WRONLY | os.O_CREATE | os.O_TRUNC
	}
	out, err := os.OpenFile(part, flags, 0600)
	if err != nil {
		return errors.New("Check available storage on the device.")
	}
	meter := &byteMeter{owner: s, base: base, current: offset}
	written, copyErr := io.Copy(io.MultiWriter(out, meter), io.LimitReader(resp.Body, f.Bytes-offset+1))
	closeErr := out.Close()
	if copyErr != nil || closeErr != nil || written != f.Bytes-offset {
		return errors.New("Transfer interrupted. Check your storage and connection, then resume.")
	}
	s.update(base+f.Bytes, "Checking the download…")
	if !verifyFile(part, f) {
		_ = os.Remove(part)
		return errors.New("The download failed its integrity check. Please retry.")
	}
	if err = os.Rename(part, dst); err != nil {
		return errors.New("Couldn’t finish saving the model.")
	}
	return nil
}
func (o *Office) installPack(ctx context.Context, p modelPack, device string, h http.Handler) error {
	dir := p.dir(o.dir)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return errors.New("Allow access to the Agency folder and check storage.")
	}
	var n int64
	for i, f := range p.Files {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if who, ok := o.access(device); !ok || !who.Owner {
			return denied
		}
		if err := o.starters.fetchFile(ctx, o.dir, p, i, n); err != nil {
			return err
		}
		n += f.Bytes
	}
	o.starters.update(n, "Loading and checking the model…")
	model := p.model(o.dir)
	var answer strings.Builder
	_, err := o.starters.engine.Reply(ctx, model, "Answer with one short word.", "Write the word Ready.", 80, nil, func(s string) error { answer.WriteString(s); return nil })
	if err != nil || strings.TrimSpace(answer.String()) == "" {
		return errors.New("The model could not complete its first reply. Try a smaller download.")
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	o.starters.verified.Store(p.ID, true)
	if err = o.change(func(t *txn) error {
		if device != "owner" {
			if d := t.device(device); d == nil || !d.Owner || d.Revoked {
				return denied
			}
		}
		next := Profile{ID: "starter", Name: p.Name, Model: p.ID, Provider: "starter", Ready: true, Local: true, Context: p.Context, Concurrency: 1, EffectiveEffort: "default"}
		if old := t.profile("starter"); old != nil {
			if old.Provider != "starter" {
				return errors.New("Rename the existing profile named starter before adding a model.")
			}
			if old.Model != p.ID {
				for i := range t.Jobs {
					j := &t.Jobs[i]
					if (j.Status == "running" || j.Status == "queued") && (j.Model == "starter" || slices.ContainsFunc(t.Runs[j.ID].people(), func(a Agent) bool { return a.Model == "starter" })) {
						t.stop(j, "paused")
						t.emit(Event{Job: j.ID, Kind: "pause", Actor: device, Text: "Local model changed. Review the handoff before continuing."})
					}
				}
			}
			*old = next
		} else {
			t.Profiles = append(t.Profiles, next)
		}
		t.DefaultModel = "starter"
		t.emit(Event{Kind: "preference", Actor: device, Text: "Using " + p.Name + " on this device", Model: "starter"})
		return nil
	}); err != nil {
		return err
	}
	if voice, ok := h.(*studiovoice.Service); ok {
		if err := voice.ChooseLocalModel("starter", true); err != nil {
			return errors.New("The model is ready. Reopen voice settings to finish choosing your voice.")
		}
	}
	return nil
}
func (o *Office) packModel(id string) (officeai.Model, error) {
	p, ok := findPack(id)
	if !ok || !officeai.Enabled || !p.present(o.dir) {
		return officeai.Model{}, errors.New("Reopen setup to install this model.")
	}
	if _, ok := o.starters.verified.Load(id); !ok && browserFetch == nil {
		for i, f := range p.Files {
			if !verifyFile(p.file(o.dir, i), f) {
				return officeai.Model{}, errors.New("The model failed verification. Download it again.")
			}
		}
		o.starters.verified.Store(id, true)
	}
	return p.model(o.dir), nil
}
func (o *Office) starterReply(ctx context.Context, s *streamAdapter, system, text string) error {
	m, err := o.packModel(s.p.Model)
	if err != nil {
		return err
	}
	usage, err := o.starters.engine.Reply(ctx, m, system, text, s.limit, nil, s.add)
	s.stats.Input = usage.Input
	s.stats.Output = usage.Output
	return err
}
