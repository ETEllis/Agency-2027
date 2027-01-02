package studio

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"
)

var denied = errors.New("not authorized for this operation")
var missing = errors.New("requested item does not exist")
var conflict = errors.New("state changed. Refresh and review before trying again")

func (o *Office) Action(ctx context.Context, dev Device, a Action, key string) (Reply, error) {
	var r Reply
	if len(key) > 160 {
		return r, errors.New("idempotency key too long")
	}
	o.mu.Lock()
	defer o.mu.Unlock()
	if dev.ID != "owner" {
		d := o.d.device(dev.ID)
		if d == nil || d.Revoked {
			return r, denied
		}
		dev = *d
	}
	if !dev.Owner && !slices.Contains([]string{"run", "message", "handoff", "pause", "cancel", "resume", "retry", "branch", "revise", "switch"}, a.Action) {
		return r, denied
	}
	var fingerprint string
	if key != "" {
		key = dev.ID + ":" + key
		b, err := json.Marshal(a)
		if err != nil {
			return r, err
		}
		fingerprint = digest(b)
		if prev, ok := o.d.Receipts[key]; ok {
			if prev.Digest != fingerprint {
				return r, conflict
			}
			if prev.Pending {
				return r, errors.New("request already started. Check its outcome before issuing a new request")
			}
			if prev.Failure != "" {
				return r, errors.New(prev.Failure)
			}
			return prev.Reply, nil
		}
	}
	if a.Action == "test" || a.Action == "discover" {
		model := o.d.profile(a.Model)
		if model == nil {
			return r, missing
		}
		p := *model
		if !p.Local && o.d.LocalOnly {
			return r, denied
		}
		if key != "" {
			if err := o.changeLocked(func(t *txn) error { t.Receipts[key] = receipt{Digest: fingerprint, Pending: true}; return nil }); err != nil {
				return r, err
			}
		}
		var err error
		func() {
			o.mu.Unlock()
			defer o.mu.Lock()
			if a.Action == "test" {
				r, err = o.test(ctx, p)
			} else {
				r.ID = p.ID
				if p.Provider == "codex" && p.BrowserLogin {
					choices, e := o.chatCatalog(ctx, "")
					err = e
					for _, choice := range choices {
						r.Models = append(r.Models, choice.ID)
					}
				} else if p.Provider == "starter" || p.Provider == "apple" {
					r.Models = []string{p.Model}
				} else {
					r.Models, err = discover(ctx, p, o.modelKey(p))
				}
			}
		}()
		if key != "" {
			saved := receipt{Digest: fingerprint, Reply: r}
			if err != nil {
				saved.Failure = "Profile check failed. Review the connection before testing again."
			}
			if e := o.changeLocked(func(t *txn) error { t.Receipts[key] = saved; return nil }); e != nil {
				return Reply{}, e
			}
		}
		if dev.ID != "owner" {
			if d := o.d.device(dev.ID); d == nil || d.Revoked {
				return Reply{}, denied
			}
		}
		return r, err
	}
	if a.Action == "profile" {
		if a.Profile == nil {
			return r, errors.New("missing profile")
		}
		if a.Profile.ID == "starter" || a.Profile.ID == "apple" {
			return r, errors.New("Choose a different name. This profile is managed by your device.")
		}
		p, err := normalizeProfile(*a.Profile)
		if err != nil {
			return r, err
		}
		p.Ready = false
		if p.Provider == "codex" {
			p.BrowserLogin = o.hasChatRegistration()
			if p.BrowserLogin && !o.account().ready() {
				return r, errors.New("Reconnect the ChatGPT account for this office.")
			}
		}
		if !providerKeyMatches(p, a.Key) {
			return r, errors.New("Choose Refuseless for this key.")
		}
		if p.Provider == "codex" && a.Key != "" {
			return r, errors.New("ChatGPT sign-in never uses a pasted API key.")
		}
		if a.ID != "" && a.Key == "" && a.ID != p.ID {
			source := o.d.profile(a.ID)
			if source == nil || source.Provider != p.Provider || source.BaseURL != p.BaseURL {
				return r, errors.New("Choose the saved connection for this exact service.")
			}
			if p.Provider != "codex" {
				a.Key = o.secret(profileKey(*source))
			}
		}
		if item, ok := o.lookupChoice(p); ok {
			p.EffectiveEffort = effort(p, item.Efforts)
			if p.Provider == "ollama" && p.EffectiveEffort == "default" && item.Source == "model" && item.Default != "" {
				p.EffectiveEffort = item.Default
			}
			if item.Context > 0 && !p.Local && a.Profile.Context == 0 {
				p.Context = item.Context
			}
		}
		if a.Key != "" {
			if key != "" {
				if err = o.changeLocked(func(t *txn) error { t.Receipts[key] = receipt{Digest: fingerprint, Pending: true}; return nil }); err != nil {
					return r, err
				}
			}
			if err = o.saveKey(profileKey(p), a.Key); err != nil {
				return r, err
			}
			a.Key = ""
		}
		a.Profile = &p
	}
	err := o.changeLocked(func(t *txn) error {
		if err := o.apply(t, dev, a, &r); err != nil {
			return err
		}
		r.Rev = t.Rev + 1
		if key != "" {
			replay := r
			replay.Token = ""
			t.Receipts[key] = receipt{Digest: fingerprint, Reply: replay}
		}
		return nil
	})
	if err != nil {
		return Reply{}, err
	}
	return r, nil
}

func (t *txn) addRoom(name, kind, preset string, members []string) string {
	id := newID()
	if members == nil {
		members = []string{}
	}
	if !slices.Contains(members, "owner") {
		members = append(members, "owner")
	}
	t.Rooms = append(t.Rooms, Room{ID: id, Name: name, Kind: kind, Preset: preset, Members: members, Created: now()})
	t.emit(Event{Kind: "room", Actor: "user", Room: id, Text: "Opened " + name})
	return id
}
func (t *txn) canUse(id string, dev Device) error {
	p := t.profile(id)
	if p == nil {
		return fmt.Errorf("model profile %q unavailable", id)
	}
	if !p.Local && (t.LocalOnly || !dev.Owner) {
		return errors.New("external inference requires owner permission and remote routing enabled")
	}
	return nil
}
func (t *txn) start(a Action, dev Device, source string) (string, error) {
	return t.startWithTeam(a, dev, source, nil)
}

// A linked schedule may retain a single delegated agent. Use the validated
// original roster before adding any room members or emitting a start event.
func (t *txn) startWithTeam(a Action, dev Device, source string, frozen *Preset) (string, error) {
	a.Brief = strings.TrimSpace(a.Brief)
	if a.Brief == "" || len(a.Brief) > 64000 {
		return "", errors.New("send a brief of 1–64,000 bytes")
	}
	if len(a.Files) > 0 && (!t.LocalOnly || !dev.Owner) {
		return "", errors.New("source attachments require owner access and local-only mode")
	}
	if a.Budget < 0 {
		return "", errors.New("invalid token budget")
	}
	room := t.room(a.Room)
	if a.Room != "" && room == nil {
		return "", missing
	}
	if !dev.sees(a.Room) {
		return "", denied
	}
	if room != nil {
		a.Preset = first(a.Preset, room.Preset)
	}
	p := t.preset(first(a.Preset, "director"))
	if p == nil {
		return "", errors.New("choose a team")
	}
	if frozen != nil {
		if !dev.Owner || frozen.ID != p.ID || room == nil {
			return "", denied
		}
		p = frozen
	}
	if !dev.Owner && p.Custom && room.Preset != p.ID {
		return "", denied
	}
	model := a.Model
	if model == "" && dev.Owner {
		if def := t.profile(t.DefaultModel); def != nil && def.Ready && (!t.LocalOnly || def.Local) {
			model = def.ID
		}
	}
	model = first(model, "local")
	if err := t.canUse(model, dev); err != nil {
		return "", err
	}
	if room == nil {
		id := t.addRoom(short(a.Brief, 42), "project", p.ID, nil)
		room = t.room(id)
	}
	actors := p.people()
	for _, actor := range actors {
		if actor.Model != "" {
			if err := t.canUse(actor.Model, dev); err != nil {
				return "", err
			}
		}
		if !slices.Contains(room.Members, actor.ID) {
			room.Members = append(room.Members, actor.ID)
		}
	}
	stamp := now()
	j := Job{GuestOnly: !dev.Owner, ID: newID(), Brief: a.Brief, Title: short(strings.Join(strings.Fields(a.Brief), " "), 76), Created: stamp, Updated: stamp, Room: room.ID, Preset: p.ID, Status: "queued", Model: model, Revision: 1, Owner: dev.ID, Home: t.Node, Source: source, Budget: a.Budget, Artifacts: []Artifact{}, Goals: []string{a.Brief}}
	t.Jobs = append(t.Jobs, j)
	t.Runs[j.ID] = *p
	t.Tasks[j.ID] = map[string]string{}
	t.emit(Event{Room: j.Room, Job: j.ID, Kind: "start", Actor: dev.ID, Target: actors[0].ID, Text: a.Brief, Model: model})
	if err := attachSource(t, t.job(j.ID), a.Files); err != nil {
		return "", err
	}
	return j.ID, nil
}
func (t *txn) stop(j *Job, status string) {
	t.cancel = append(t.cancel, j.ID)
	j.Revision++
	j.Status = status
}
func (t *txn) request(j *Job, kind, actor, title, why, before, after, cause string) string {
	d := Decision{ID: newID(), Job: j.ID, Room: j.Room, Title: title, Detail: why, Before: before, After: after, Status: "pending", Created: now(), Kind: kind, Cause: cause}
	t.Decisions = append(t.Decisions, d)
	j.Status = "waiting"
	t.emit(Event{Job: j.ID, Kind: "decision", Actor: actor, Target: "user", Text: title, Cause: cause})
	return d.ID
}
func (t *txn) supersede(id string) {
	for i := range t.Decisions {
		d := &t.Decisions[i]
		if d.Job == id && d.Status == "pending" {
			d.Status = "superseded"
		}
	}
}
func (o *Office) apply(t *txn, dev Device, a Action, r *Reply) error {
	actor := dev.ID
	if actor == "owner" {
		actor = "user"
	}
	r.ID = a.ID
	switch a.Action {
	case "adopt":
		return t.adoptResult(a, dev, r)
	case "reassign":
		return t.assign(a, dev, r)
	case "transfer", "resolve":
		return t.authority(a, r)
	case "run":
		id, err := t.start(a, dev, "direct")
		r.ID = id
		return err
	case "room":
		kind := first(a.Kind, "private")
		if !slices.Contains([]string{"private", "project", "office", "shared"}, kind) || strings.TrimSpace(a.Name) == "" {
			return errors.New("choose a room type and name")
		}
		if a.Preset != "" && t.preset(a.Preset) == nil {
			return missing
		}
		r.ID = t.addRoom(short(a.Name, 80), kind, first(a.Preset, "director"), a.Members)
	case "invite", "leave", "message", "handoff", "delegate":
		room := t.room(a.Room)
		if room == nil {
			return missing
		}
		if !dev.sees(room.ID) {
			return denied
		}
		r.ID = room.ID
		if a.Job != "" {
			j := t.job(a.Job)
			if j == nil || j.Room != a.Room {
				return denied
			}
			if j.TransferTo != "" || j.Home != t.Node {
				a.Job = ""
			}
		}
		switch a.Action {
		case "invite", "leave":
			who := first(a.Actor, a.Target)
			if t.agent(who) == nil {
				return missing
			}
			if a.Action == "invite" && !slices.Contains(room.Members, who) {
				room.Members = append(room.Members, who)
			}
			if a.Action == "leave" {
				room.Members = slices.DeleteFunc(room.Members, func(m string) bool { return m == who })
			}
			t.emit(Event{Room: room.ID, Actor: actor, Target: who, Kind: a.Action, Text: room.Name})
		case "message", "delegate":
			if strings.TrimSpace(a.Text) == "" {
				return errors.New("message is empty")
			}
			if a.Target != "" && !slices.Contains(room.Members, a.Target) {
				return errors.New("invite the recipient first")
			}
			id := t.emit(Event{Room: room.ID, Actor: actor, Target: a.Target, Job: a.Job, Kind: "message", Text: a.Text})
			r.ID = id
			if a.Action == "delegate" || a.Target != "" && t.agent(a.Target) != nil {
				agent := t.agent(a.Target)
				if agent == nil {
					return missing
				}
				if agent.Model != "" {
					a.Model = agent.Model
				}
				a.Brief = a.Text
				a.Preset = "director"
				jid, err := t.start(a, dev, "delegated")
				if err != nil {
					return err
				}
				p := t.Runs[jid]
				p.Roles = []Role{{ID: agent.ID, Name: agent.Role, X: .5, Y: .5, Partners: []Agent{*agent}}}
				t.Runs[jid] = p
				r.ID = jid
			}
		case "handoff":
			if !dev.sees(a.Target) || t.room(a.Target) == nil || a.Target == a.Room || strings.TrimSpace(a.Text) == "" {
				return errors.New("choose a different authorized room and enter the exact text to share")
			}
			// Never copy source history, names, tools, credentials, identifiers or permissions.
			id := t.emit(Event{Room: room.ID, Actor: actor, Kind: "handoff", Job: a.Job, Text: a.Text})
			t.emit(Event{Room: a.Target, Actor: actor, Kind: "received", Text: a.Text})
			r.ID = id
		}
	case "pause", "cancel", "resume", "retry", "switch", "revise", "branch", "challenge":
		j := t.job(a.Job)
		if j == nil {
			return missing
		}
		if !dev.sees(j.Room) || !dev.Owner && j.Owner != dev.ID {
			return denied
		}
		if _, blocked := t.Competing[j.ID]; blocked || j.TransferTo != "" {
			return conflict
		}
		if j.Home != t.Node && a.Action != "branch" && a.Action != "revise" {
			return errors.New("only the execution host can control this job")
		}
		if a.Version > 0 && j.Revision != a.Version {
			return conflict
		}
		r.ID = j.ID
		msg := a.Action
		switch a.Action {
		case "pause":
			if j.Status != "running" && j.Status != "queued" {
				return conflict
			}
			t.stop(j, "paused")
		case "cancel":
			if j.Status == "done" || j.Status == "cancelled" {
				return conflict
			}
			t.supersede(j.ID)
			t.stop(j, "cancelled")
		case "resume", "retry":
			if j.Status != "paused" && j.Status != "failed" && !(a.Action == "retry" && j.Status == "cancelled") {
				return conflict
			}
			if a.Budget > 0 && dev.Owner {
				j.Budget = a.Budget
			}
			if p := t.profile(j.Model); p != nil {
				if err := t.authorizedModel(j, *p); err != nil {
					return err
				}
			}
			if err := t.canUse(j.Model, dev); err != nil {
				return err
			}
			t.stop(j, "queued")
		case "switch":
			if t.Tasks[j.ID]["sources"] != "" && (t.profile(a.Model) == nil || !t.profile(a.Model).Local) {
				return errors.New("source attachments must stay on the host")
			}
			if err := t.canUse(a.Model, dev); err != nil {
				return err
			}
			if j.Status == "cancelled" || j.Status == "done" {
				return conflict
			}
			msg = j.Model + " → " + a.Model
			if j.Status == "running" || j.Status == "failed" {
				t.stop(j, "queued")
			} else {
				j.Revision++
			}
			j.Model = a.Model
			t.Tasks[j.ID]["modelOverride"] = "true"
		case "revise":
			if strings.TrimSpace(a.Brief) == "" || len(a.Brief) > 64000 {
				return errors.New("send a complete revision")
			}
			if j.Status == "done" || j.Status == "cancelled" {
				return errors.New("branch a finished job")
			}
			t.supersede(j.ID)
			t.stop(j, "queued")
			if j.Home != t.Node {
				j.Status = "paused"
			}
			j.Goals = append(j.Goals, a.Brief)
			j.Brief = a.Brief
			msg = a.Brief
			j.Title = short(a.Brief, 76)
			j.Progress = 0
			j.Step = 0
			j.Result = ""
			j.Ticket = ""
			t.Tasks[j.ID] = resetWork(t.Tasks[j.ID])
		case "challenge":
			if j.Status != "running" && j.Status != "queued" && j.Status != "paused" {
				return conflict
			}
			if a.Brief == "" || a.Text == "" || a.Brief == j.Brief {
				return errors.New("provide contrary evidence and a proposed new goal")
			}
			t.stop(j, "waiting")
			cause := t.emit(Event{Job: j.ID, Kind: "evidence", Actor: actor, Text: a.Text})
			r.ID = t.request(j, "goal", leader, "Change the mandate?", a.Text, j.Brief, a.Brief, cause)
			return nil
		case "branch":
			a.Preset = first(a.Preset, j.Preset)
			a.Model = first(a.Model, j.Model)
			a.Brief = first(a.Brief, j.Brief)
			a.Room = j.Room
			if a.Cause != "" && !slices.ContainsFunc(o.history, func(e Event) bool { return e.ID == a.Cause && e.Job == j.ID }) {
				return errors.New("select a checkpoint from this run")
			}
			id, err := t.start(a, dev, "branch")
			if err != nil {
				return err
			}
			child := t.job(id)
			child.Parent = j.ID
			for _, e := range o.history {
				if e.Job == j.ID {
					if e.Artifact != "" && !slices.ContainsFunc(child.Artifacts, func(v Artifact) bool { return v.ID == e.Artifact }) {
						for _, file := range j.Artifacts {
							if file.ID == e.Artifact {
								child.Artifacts = append(child.Artifacts, file)
								t.Tasks[child.ID]["view."+file.ID] = "1"
								switch file.Name {
								case "sources.json":
									t.Tasks[child.ID]["sources"] = file.ID
								case "candidate-files.json":
									t.Tasks[child.ID]["codeFiles"] = file.ID
								}
							}
						}
					}
					if a.Cause != "" && a.Cause == e.ID {
						break
					}
				}
			}
			if p := t.profile(child.Model); p != nil {
				if err := t.authorizedModel(child, *p); err != nil {
					return err
				}
			}
			t.emit(Event{Job: id, Kind: "branch", Actor: actor, Text: "Branched from " + j.Title, Cause: a.Cause})
			r.ID = id
			return nil
		}
		t.emit(Event{Job: j.ID, Actor: actor, Kind: a.Action, Text: msg, Model: j.Model})
	case "decide":
		d := t.decision(a.ID)
		if d == nil || a.Approve == nil {
			return missing
		}
		if d.Status != "pending" {
			return conflict
		}
		j := t.job(d.Job)
		if j == nil || j.Home != t.Node || j.TransferTo != "" || j.Status != "waiting" {
			return conflict
		}
		if _, blocked := t.Competing[j.ID]; blocked {
			return conflict
		}
		d.Status = "denied"
		d.By = dev.ID
		if *a.Approve {
			d.Status = "approved"
		}
		j.Revision++
		switch d.Kind {
		case "goal":
			if *a.Approve {
				j.Goals = append(j.Goals, d.After)
				j.Brief = d.After
				j.Title = short(d.After, 76)
				j.Step = 0
				j.Progress = 0
				j.Result = ""
				j.Ticket = ""
				t.Tasks[j.ID] = resetWork(t.Tasks[j.ID])
			}
			j.Status = "queued"
		case "deliver":
			if *a.Approve {
				j.Status = "done"
				j.Progress = 100
			} else {
				j.Status = "paused"
				if err := t.reopen(j, a.Target, a.Text); err != nil {
					return err
				}
			}
		default:
			if *a.Approve {
				j.Status = "queued"
				t.Tasks[j.ID][d.Kind] = "approved"
			} else {
				j.Status = "paused"
			}
		}
		t.emit(Event{Job: j.ID, Kind: "approval", Actor: actor, Target: leader, Text: strings.TrimSpace(d.Title + " — " + d.Status + " " + a.Text), Cause: d.Cause})
		if j.Status == "done" {
			t.emit(Event{Job: j.ID, Kind: "complete", Actor: leader, Text: "Approved locally. Distribution remains separate."})
		}
	case "pair":
		if a.Name == "" {
			return errors.New("name the device")
		}
		rooms := a.Rooms
		if rooms == nil {
			rooms = []string{}
		}
		if !a.Owner && len(rooms) == 0 {
			rooms = []string{"desk"}
		}
		for _, id := range rooms {
			if t.room(id) == nil {
				return missing
			}
		}
		d := Device{ID: newID(), Name: short(a.Name, 80), Created: now(), Owner: a.Owner, Rooms: rooms}
		r.ID = d.ID
		r.Token = token()
		t.Keys[d.ID] = digest([]byte(r.Token))
		t.Devices = append(t.Devices, d)
		t.emit(Event{Kind: "pair", Actor: actor, Text: "Paired " + d.Name})
	case "revoke":
		d := t.device(a.ID)
		if d == nil {
			return missing
		}
		d.Revoked = true
		delete(t.Keys, d.ID)
		for i := range t.Jobs {
			j := &t.Jobs[i]
			if j.Owner == d.ID && (j.Status == "running" || j.Status == "queued") {
				t.stop(j, "paused")
			}
		}
		t.emit(Event{Kind: "revoke", Actor: actor, Text: d.Name})
	case "defaultModel":
		if err := t.canUse(a.Model, dev); err != nil {
			return err
		}
		p := t.profile(a.Model)
		if p == nil || !p.Ready {
			return errors.New("Test this model connection before using it as the default.")
		}
		t.DefaultModel = p.ID
		r.ID = p.ID
		t.emit(Event{Kind: "preference", Actor: actor, Text: "Default model · " + p.Name, Model: p.ID})
	case "localOnly":
		if a.Enabled == nil {
			return errors.New("choose a routing policy")
		}
		t.LocalOnly = *a.Enabled
		if p := t.profile(t.DefaultModel); t.LocalOnly && p != nil && !p.Local {
			t.DefaultModel = ""
		}
		if t.LocalOnly {
			for i := range t.Jobs {
				j := &t.Jobs[i]
				if j.Status != "running" && j.Status != "queued" {
					continue
				}
				unsafe := t.profile(j.Model) == nil || !t.profile(j.Model).Local
				for _, v := range t.Runs[j.ID].people() {
					if v.Model != "" && (t.profile(v.Model) == nil || !t.profile(v.Model).Local) {
						unsafe = true
					}
				}
				if unsafe {
					t.stop(j, "paused")
					t.emit(Event{Job: j.ID, Kind: "pause", Actor: "system", Text: "Local-only policy enabled"})
				}
			}
		}
		t.emit(Event{Kind: "policy", Actor: actor, Text: fmt.Sprintf("Local only %t", t.LocalOnly)})
	case "profile":
		p := *a.Profile
		if old := t.profile(p.ID); old == nil {
			t.Profiles = append(t.Profiles, p)
		} else {
			if *old != p {
				for i := range t.Jobs {
					j := &t.Jobs[i]
					if (j.Status == "running" || j.Status == "queued") && (j.Model == p.ID || slices.ContainsFunc(t.Runs[j.ID].people(), func(ag Agent) bool { return ag.Model == p.ID })) {
						t.stop(j, "paused")
						t.emit(Event{Job: j.ID, Kind: "pause", Actor: actor, Text: "Model connection edited. Review before resume."})
					}
				}
			}
			*old = p
		}
		r.ID = p.ID
		t.emit(Event{Kind: "profile", Actor: actor, Text: p.Name})
	case "schedule", "wake", "toggleSchedule":
		return t.scheduling(a, dev, r)
	case "createTeam", "saveTeam", "preset", "agent":
		return t.teams(a, r)
	default:
		return fmt.Errorf("unknown office action %q", a.Action)
	}
	return nil
}
