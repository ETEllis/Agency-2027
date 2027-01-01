package studio

import (
	"bytes"
	"encoding/json"
	"errors"
	"maps"
	"net/http"
	"slices"
)

// A clock belongs to one job, not to a host's wall clock. A disconnected
// edit to an unrelated job must never block this job's integration.
type clock map[string]uint64

func (c clock) covers(other clock) bool {
	for k, n := range other {
		if c[k] < n {
			return false
		}
	}
	return true
}
func (c clock) union(other clock) clock {
	z := make(clock)
	maps.Copy(z, c)
	for k, n := range other {
		z[k] = max(z[k], n)
	}
	return z
}

type frame struct {
	Job       Job               `json:"job"`
	Team      Preset            `json:"team"`
	Decisions []Decision        `json:"decisions"`
	Steps     map[string]string `json:"steps"`
	Version   clock             `json:"version"`
}
type changeSet struct {
	Recipient   string            `json:"recipient,omitempty"`
	Held        []string          `json:"held,omitempty"`
	ContactHome string            `json:"contactHome"`
	Version     int               `json:"version"`
	Node        string            `json:"node"`
	Room        Room              `json:"room"`
	Jobs        []frame           `json:"jobs"`
	Events      []Event           `json:"events"`
	Files       map[string][]byte `json:"files"`
}

func (d *diskState) frame(j Job) frame {
	return frame{j, d.Runs[j.ID], filter(d.Decisions, func(dec Decision) bool { return dec.Job == j.ID }), d.Tasks[j.ID], d.Clocks[j.ID]}
}

func (t *txn) advance(prev *diskState) {
	if t.RoomPeers == nil {
		t.RoomPeers = map[string]string{}
	}
	if t.ContactHome == nil {
		t.ContactHome = map[string]string{}
	}
	if t.Clocks == nil {
		t.Clocks = map[string]clock{}
	}
	if t.Competing == nil {
		t.Competing = map[string]frame{}
	}
	for _, j := range t.Jobs {
		if t.imported[j.ID] {
			continue
		}
		old := prev.job(j.ID)
		if old != nil && len(t.Clocks[j.ID]) > 0 {
			a, _ := json.Marshal(*old)
			b, _ := json.Marshal(j)
			if bytes.Equal(a, b) {
				continue
			}
		}
		c := t.Clocks[j.ID]
		if c == nil {
			c = clock{}
		}
		c[t.Node]++
		t.Clocks[j.ID] = c
	}
}
func (o *Office) exportRoom(room string) (changeSet, error) {
	o.mu.RLock()
	defer o.mu.RUnlock()
	var x changeSet
	r := o.d.room(room)
	if r == nil {
		return x, missing
	}
	if room == "desk" {
		return x, errors.New("create an explicit project room to transfer work")
	}
	x = changeSet{ContactHome: first(o.d.ContactHome[room], o.d.Node), Version: 1, Node: o.d.Node, Room: *r, Files: map[string][]byte{}}
	x.Room.Members = []string{}
	for _, j := range o.d.Jobs {
		if j.Room != room {
			continue
		}
		if _, ok := o.d.Competing[j.ID]; ok {
			x.Held = append(x.Held, j.ID)
			continue
		}
		x.Jobs = append(x.Jobs, wireFrame(o.d.frame(j)))
		for _, a := range j.Artifacts {
			b, err := o.content(a.ID)
			if err != nil || digest(b) != a.SHA256 {
				return x, errors.New("missing or changed artifact")
			}
			x.Files[a.ID] = b
		}
	}
	x.Events = filter(o.history, func(e Event) bool { return e.Room == room && !slices.Contains(x.Held, e.Job) })
	return x, nil
}

func (t *txn) adopt(f frame) {
	j := f.Job
	if j.Home == t.Node && (j.Status == "queued" || j.Status == "running") {
		// Explicit acceptance on the target enforces local policy and prevents
		// imports from starting work with an unexpected cloud provider.
		j.Status = "paused"
	}
	if old := t.job(j.ID); old != nil {
		*old = j
	} else {
		t.Jobs = append(t.Jobs, j)
	}
	t.Decisions = slices.DeleteFunc(t.Decisions, func(d Decision) bool { return d.Job == j.ID })
	t.Decisions = append(t.Decisions, f.Decisions...)
	t.Runs[j.ID] = f.Team
	t.Tasks[j.ID] = f.Steps
	t.Clocks[j.ID] = f.Version
}
func (t *txn) authority(a Action, r *Reply) error {
	j := t.job(a.Job)
	if j == nil {
		return missing
	}
	r.ID = j.ID
	if a.Version > 0 && j.Revision != a.Version {
		return conflict
	}
	if a.Action == "transfer" {
		return t.offer(j, a.Target)
	}
	pending, ok := t.Competing[j.ID]
	if !ok {
		return missing
	}
	if a.Target != "incoming" && a.Target != "current" {
		return errors.New("choose current or incoming")
	}
	if pending.Job.Home != j.Home {
		return errors.New("ownership changed during the split. Confirm the transfer on the owning host first")
	}
	if j.Home != t.Node {
		return errors.New("resolve on the execution owner")
	}
	v := t.Clocks[j.ID].union(pending.Version)
	if a.Target == "incoming" {
		t.acceptEdit(j, pending.Job)
	} else if slices.ContainsFunc(t.Decisions, func(d Decision) bool { return d.Job == j.ID && d.Status == "pending" }) {
		j.Status = "waiting"
	}
	for _, file := range j.Artifacts {
		if a.Target == "current" && file.Type == "text/markdown; charset=utf-8" {
			t.Tasks[j.ID]["view."+file.ID] = "1"
		}
	}
	t.Clocks[j.ID] = v
	delete(t.Competing, j.ID)
	if j.Status != "waiting" && !slices.Contains([]string{"done", "cancelled"}, j.Status) {
		j.Status = "paused"
	}
	j.Revision++
	t.emit(Event{Job: j.ID, Kind: "resolve", Actor: "user", Text: "Adopted " + a.Target + " revision. " + a.Text})
	return nil
}

func (o *Office) exchangeRoutes(m *http.ServeMux) {
	m.HandleFunc("GET /api/exchange", func(w http.ResponseWriter, r *http.Request) {
		if !requestDevice(r.Context()).Owner {
			fail(w, 403, denied.Error())
			return
		}
		o.mu.RLock()
		defer o.mu.RUnlock()
		jsonOut(w, 200, payload{"node": o.d.Node, "version": 1, "peers": o.d.RoomPeers})
	})
	m.HandleFunc("GET /api/conflicts", func(w http.ResponseWriter, r *http.Request) {
		if !requestDevice(r.Context()).Owner {
			fail(w, 403, denied.Error())
			return
		}
		o.mu.RLock()
		defer o.mu.RUnlock()
		out := map[string]any{}
		for id, f := range o.d.Competing {
			out[id] = payload{"current": *o.d.job(id), "incoming": f.Job}
		}
		jsonOut(w, 200, out)
	})
	m.HandleFunc("GET /api/exchange/{room}", func(w http.ResponseWriter, r *http.Request) {
		if !requestDevice(r.Context()).Owner {
			fail(w, 403, denied.Error())
			return
		}
		x, err := o.exportRoom(r.PathValue("room"))
		if err != nil {
			if errors.Is(err, missing) {
				fail(w, 404, err.Error())
			} else {
				fail(w, 409, err.Error())
			}
			return
		}
		jsonOut(w, 200, x)
	})
	m.HandleFunc("POST /api/exchange/{room}", func(w http.ResponseWriter, r *http.Request) {
		if !requestDevice(r.Context()).Owner {
			fail(w, 403, denied.Error())
			return
		}
		var x changeSet
		if err := decodeBody(w, r, &x); err != nil {
			fail(w, 400, err.Error())
			return
		}
		if x.Recipient == "" {
			fail(w, 400, "confirm the target identity before sending a room")
			return
		}
		result, err := o.merge(r.PathValue("room"), x)
		if err != nil {
			fail(w, 409, err.Error())
			return
		}
		jsonOut(w, 200, result)
	})
}
