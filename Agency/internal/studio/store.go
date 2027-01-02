package studio

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/ETEllis/teamcode/internal/agency"
	"github.com/google/uuid"
	_ "github.com/ncruces/go-sqlite3/driver"
	_ "github.com/ncruces/go-sqlite3/embed"
)

// diskState is the mutable projection. Events and content are immutable SQLite
// rows. An action, its replay receipt and all emitted events commit together.
type diskState struct {
	RoomPeers map[string]string
	State
	Node         string
	Keys         map[string]string
	ContactHome  map[string]string
	TeamVersions []Preset
	Clocks       map[string]clock
	Competing    map[string]frame
	Runs         map[string]Preset
	Receipts     map[string]receipt
	Tasks        map[string]map[string]string
}
type receipt struct {
	Pending bool
	Failure string
	Digest  string
	Reply   Reply
}
type Office struct {
	headless  bool
	chat      chatLogin
	starters  starters
	apple     *deviceModel
	login     setupLogin
	links     deviceLinks
	catalogs  sync.Map
	vault     *deviceStore
	routes    sync.Map
	mu        sync.RWMutex
	dir       string
	db        *sql.DB
	owner     string
	d         *diskState
	history   []Event
	changed   chan struct{}
	director  *agency.DirectorService
	ledger    *agency.LedgerService
	ctx       context.Context
	cancel    context.CancelFunc
	wg        sync.WaitGroup
	running   map[string]context.CancelFunc
	gateMu    sync.Mutex
	gates     map[string]*inflight
	sessionMu sync.Mutex
	sessions  map[string]browserSession
	secrets   sync.Map
}
type txn struct {
	base int64
	*diskState
	events   []Event
	imported map[string]bool
	content  map[string][]byte
	cancel   []string
}

func now() string            { return time.Now().UTC().Format(time.RFC3339Nano) }
func newID() string          { return uuid.NewString() }
func digest(b []byte) string { sum := sha256.Sum256(b); return hex.EncodeToString(sum[:]) }
func token() string {
	b := make([]byte, 32)
	if _, err := io.ReadFull(rand.Reader, b); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(b)
}
func short(s string, n int) string {
	r := []rune(strings.TrimSpace(s))
	if len(r) > n {
		return string(r[:n]) + "…"
	}
	return string(r)
}
func first(v ...string) string {
	for _, s := range v {
		if strings.TrimSpace(s) != "" {
			return s
		}
	}
	return ""
}
func byID[T any](items []T, id string, key func(T) string) *T {
	for i := range items {
		if key(items[i]) == id {
			return &items[i]
		}
	}
	return nil
}
func (d *diskState) job(id string) *Job { return byID(d.Jobs, id, func(v Job) string { return v.ID }) }
func (d *diskState) room(id string) *Room {
	return byID(d.Rooms, id, func(v Room) string { return v.ID })
}
func (d *diskState) preset(id string) *Preset {
	return byID(d.Presets, id, func(v Preset) string { return v.ID })
}
func (d *diskState) agent(id string) *Agent {
	return byID(d.Agents, id, func(v Agent) string { return v.ID })
}
func (d *diskState) decision(id string) *Decision {
	return byID(d.Decisions, id, func(v Decision) string { return v.ID })
}
func (d *diskState) profile(id string) *Profile {
	return byID(d.Profiles, id, func(v Profile) string { return v.ID })
}
func (d *diskState) device(id string) *Device {
	return byID(d.Devices, id, func(v Device) string { return v.ID })
}
func (d *diskState) schedule(id string) *Schedule {
	return byID(d.Schedules, id, func(v Schedule) string { return v.ID })
}
func (d *diskState) register(p Preset) {
	for _, a := range p.people() {
		if d.agent(a.ID) == nil {
			d.Agents = append(d.Agents, a)
		}
	}
}
func newState() *diskState {
	d := &diskState{State: State{Version: 1, Host: "This Mac", LocalOnly: true, Presets: presets(), Jobs: []Job{}, Rooms: []Room{}, Events: []Event{}, Decisions: []Decision{}, Devices: []Device{}, Agents: []Agent{}, Schedules: []Schedule{}, Profiles: defaultProfiles()}, Node: newID(), Keys: map[string]string{}, Runs: map[string]Preset{}, Receipts: map[string]receipt{}, Tasks: map[string]map[string]string{}}
	switch runtime.GOOS {
	case "ios", "android":
		d.Host = "This device"
	case "linux":
		d.Host = "Agency"
	case "js":
		d.Host = "This browser"
	}
	for _, p := range d.Presets {
		d.register(p)
	}
	d.Rooms = append(d.Rooms, Room{ID: "desk", Name: "My desk", Kind: "private", Members: []string{"owner", leader}, Preset: "director", Created: now()})
	return d
}
func Open(dir string) (*Office, error) {
	if dir == "" {
		return nil, errors.New("office directory is required")
	}
	dir, err := filepath.Abs(dir)
	if err != nil {
		return nil, err
	}
	if err = os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	if st, e := os.Lstat(dir); e != nil || !st.IsDir() || st.Mode().Perm()&0077 != 0 {
		return nil, errors.New("use a private office directory (permissions 0700)")
	}
	path := filepath.Join(dir, "owner.token")
	if f, e := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600); e == nil {
		_, err = f.WriteString(token() + "\n")
		if e = f.Close(); err == nil {
			err = e
		}
		if err != nil {
			return nil, err
		}
	} else if !os.IsExist(e) {
		return nil, e
	}
	key, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if len(strings.TrimSpace(string(key))) < 40 {
		return nil, errors.New("invalid local owner key")
	}
	database := filepath.Join(dir, "office.sqlite")
	if runtime.GOOS == "js" {
		database = "file:/agency?vfs=memdb"
	}
	db, err := sql.Open("sqlite3", database)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	ok := false
	defer func() {
		if !ok {
			db.Close()
		}
	}()
	// One writer per office. No two schedulers may acquire the same outstanding action.
	for _, q := range []string{
		"PRAGMA busy_timeout=2000", "PRAGMA locking_mode=EXCLUSIVE", "PRAGMA synchronous=FULL",
		"CREATE TABLE IF NOT EXISTS office(id INTEGER PRIMARY KEY CHECK(id=1), state BLOB NOT NULL)",
		"CREATE TABLE IF NOT EXISTS history(seq INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, data BLOB NOT NULL)",
		"CREATE TABLE IF NOT EXISTS artifacts(id TEXT PRIMARY KEY, data BLOB NOT NULL)",
		"BEGIN EXCLUSIVE", "COMMIT",
	} {
		if _, err = db.Exec(q); err != nil {
			return nil, fmt.Errorf("open office (is another server running?): %w", err)
		}
	}
	o := &Office{dir: dir, db: db, owner: digest([]byte(strings.TrimSpace(string(key)))), changed: make(chan struct{}), gates: map[string]*inflight{}, running: map[string]context.CancelFunc{}, sessions: map[string]browserSession{}, history: []Event{}}
	var data []byte
	if err = db.QueryRow("SELECT state FROM office WHERE id=1").Scan(&data); errors.Is(err, sql.ErrNoRows) {
		o.d = newState()
	} else if err != nil {
		return nil, err
	} else if err = json.Unmarshal(data, &o.d); err != nil {
		return nil, err
	}
	if o.d == nil || o.d.Version != 1 {
		return nil, errors.New("unknown office format, upgrade Agency first")
	}
	rows, err := db.Query("SELECT data FROM history ORDER BY seq")
	if err != nil {
		return nil, err
	}
	for rows.Next() {
		var e Event
		if err = rows.Scan(&data); err != nil {
			rows.Close()
			return nil, err
		}
		if err = json.Unmarshal(data, &e); err != nil {
			rows.Close()
			return nil, err
		}
		o.history = append(o.history, e)
	}
	if err = rows.Err(); err != nil {
		return nil, err
	}
	rows.Close()
	o.ledger, err = agency.NewLedgerService(filepath.Join(dir, "ledger"))
	if err != nil {
		return nil, err
	}
	o.director, err = agency.NewDirectorService(agency.DirectorConfig{BaseDir: dir, OrganizationID: o.d.Node, SharedWorkplace: filepath.Join(dir, "work"), Ledger: o.ledger})
	if err != nil {
		return nil, err
	}
	o.ctx, o.cancel = context.WithCancel(context.Background())
	if p := o.d.profile("starter"); p != nil && p.Provider == "starter" {
		pack, ok := findPack(p.Model)
		if !ok || !pack.present(o.dir) || !engineEnabled() {
			p.Ready = false
		}
	}
	// Native registrations do not survive an app or host restart.
	if p := o.d.profile("apple"); p != nil && p.Provider == "apple" {
		p.Ready = false
	}
	err = o.change(func(t *txn) error {
		for i := range t.Jobs {
			j := &t.Jobs[i]
			if j.Status == "running" && j.Home == t.Node {
				j.Status = "paused"
				j.Revision++
				t.emit(Event{Job: j.ID, Kind: "checkpoint", Actor: "system", Text: "Recovered an interrupted run. Review before resuming the last unfinished step."})
			}
		}
		return nil
	})
	if err != nil {
		o.cancel()
		return nil, err
	}
	ok = true
	return o, nil
}
func (o *Office) Close() error {
	o.cancel()
	o.links.close()
	o.starters.mu.Lock()
	o.starters.mu.Unlock()
	o.wg.Wait()
	o.starters.engine.Close()
	return o.db.Close()
}
func (o *Office) change(fn func(*txn) error) error {
	o.mu.Lock()
	defer o.mu.Unlock()
	return o.changeLocked(fn)
}
func (o *Office) changeLocked(fn func(*txn) error) error {
	// Only publish a projection after commit. A failed command can never leak a
	// partial in-memory edit to a reader or to a subsequent command.
	b, err := json.Marshal(o.d)
	if err != nil {
		return err
	}
	d := new(diskState)
	if err = json.Unmarshal(b, d); err != nil {
		return err
	}
	t := &txn{base: int64(len(o.history)), diskState: d, content: map[string][]byte{}}
	if err = fn(t); err != nil {
		return err
	}
	t.advance(o.d)
	d.Rev++
	tx, err := o.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	for i := range t.events {
		e := &t.events[i]
		e.Seq = int64(len(o.history) + 1 + i)
		b, err = json.Marshal(e)
		if err != nil {
			return err
		}
		if _, err = tx.Exec("INSERT INTO history(seq,id,data) VALUES(?,?,?)", e.Seq, e.ID, b); err != nil {
			return err
		}
	}
	for id, data := range t.content {
		if _, err = tx.Exec("INSERT INTO artifacts(id,data) VALUES(?,?)", id, data); err != nil {
			return err
		}
	}
	b, err = json.Marshal(d)
	if err != nil {
		return err
	}
	if _, err = tx.Exec("INSERT OR REPLACE INTO office(id,state) VALUES(1,?)", b); err != nil {
		return err
	}
	if err = tx.Commit(); err != nil {
		return err
	}
	o.d = d
	o.history = append(o.history, t.events...)
	for _, id := range t.cancel {
		if cancel := o.running[id]; cancel != nil {
			cancel()
		}
	}
	close(o.changed)
	o.changed = make(chan struct{})
	return nil
}
func (t *txn) emit(e Event) string {
	if e.ID == "" {
		e.ID = newID()
	}
	if e.At == "" {
		e.At = now()
	}
	if e.Origin == "" {
		e.Origin = t.Node
	}
	if j := t.job(e.Job); j != nil {
		e.Room = j.Room
		e.Progress = j.Progress
		e.Revision = j.Revision
		if j.Home == t.Node && j.TransferTo == "" {
			j.Updated = e.At
		}
	}
	t.events = append(t.events, e)
	return e.ID
}
func (t *txn) file(j *Job, name, kind string, b []byte) Artifact {
	a := Artifact{ID: newID(), Name: filepath.Base(name), Size: len(b), Type: kind, SHA256: digest(b)}
	t.content[a.ID] = b
	j.Artifacts = append(j.Artifacts, a)
	return a
}
func (o *Office) content(id string) ([]byte, error) {
	var data []byte
	err := o.db.QueryRow("SELECT data FROM artifacts WHERE id=?", id).Scan(&data)
	return data, err
}
func (o *Office) Snapshot(dev Device) State {
	o.mu.RLock()
	defer o.mu.RUnlock()
	s := o.d.State
	s.Events = o.history
	if dev.Owner {
		return s
	}
	s.Rooms = filter(s.Rooms, func(v Room) bool { return dev.sees(v.ID) })
	s.Jobs = filter(s.Jobs, func(v Job) bool { return dev.sees(v.Room) })
	s.Decisions = filter(s.Decisions, func(v Decision) bool { return dev.sees(v.Room) })
	s.Events = filter(s.Events, func(v Event) bool { return dev.sees(v.Room) })
	s.Schedules = filter(s.Schedules, func(v Schedule) bool { return dev.sees(v.Room) })
	s.Devices = []Device{dev}
	s.Profiles = slices.Clone(s.Profiles)
	if p := o.d.profile(s.DefaultModel); p == nil || !p.Local {
		s.DefaultModel = ""
	}
	for i := range s.Profiles {
		s.Profiles[i].BaseURL = ""
	}
	s.Presets = filter(s.Presets, func(p Preset) bool {
		return !p.Custom || slices.ContainsFunc(s.Rooms, func(r Room) bool { return r.Preset == p.ID })
	})
	s.Agents = filter(s.Agents, func(a Agent) bool {
		return slices.ContainsFunc(s.Rooms, func(r Room) bool { return slices.Contains(r.Members, a.ID) })
	})
	return s
}
func filter[T any](l []T, test func(T) bool) []T {
	r := make([]T, 0, len(l))
	for _, v := range l {
		if test(v) {
			r = append(r, v)
		}
	}
	return r
}
func (d Device) sees(room string) bool {
	return d.Owner || room != "" && slices.Contains(d.Rooms, room)
}
func report(err error) {
	if err != nil && !errors.Is(err, context.Canceled) {
		log.Printf("studio: %v", err)
	}
}
