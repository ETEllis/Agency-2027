package studio

import (
	"errors"
	"slices"
	"strings"
	"time"
	_ "time/tzdata"
)

func (t *txn) scheduling(a Action, dev Device, r *Reply) error {
	if a.Action == "schedule" {
		if a.Schedule == nil {
			return errors.New("provide a schedule")
		}
		s := *a.Schedule
		s.Zone = first(s.Zone, "UTC")
		s.Owner = dev.ID
		s.Model = first(s.Model, "local")
		s.Preset = first(s.Preset, "director")
		if s.Room != "" && t.room(s.Room) == nil || t.preset(s.Preset) == nil || s.Brief == "" {
			return errors.New("provide a valid team, room and brief")
		}
		if err := t.canUse(s.Model, dev); err != nil {
			return err
		}
		if s.Interval < 0 || s.Interval > 31536000 || s.Interval > 0 && s.Interval < 60 || s.Budget < 0 {
			return errors.New("recurring schedules need an interval between one minute and one year")
		}
		loc, err := time.LoadLocation(s.Zone)
		if err != nil {
			return errors.New("select an IANA time zone")
		}
		if s.At != "" {
			at, err := time.Parse(time.RFC3339, s.At)
			if err != nil {
				at, err = time.ParseInLocation("2006-01-02T15:04", s.At, loc)
				if err != nil {
					return errors.New("choose an ISO date and time")
				}
				s.At = at.UTC().Format(time.RFC3339)
			}
		}
		if s.QuietStart != "" || s.QuietEnd != "" {
			for _, v := range []string{s.QuietStart, s.QuietEnd} {
				if _, err := time.Parse("15:04", v); err != nil {
					return errors.New("quiet hours use HH:MM in the selected zone")
				}
			}
		}
		if s.ID == "" {
			s.ID = newID()
		}
		if !validID.MatchString(s.ID) {
			return errors.New("invalid schedule ID")
		}
		if s.Parent != "" && s.Room == "" {
			if parent := t.schedule(s.Parent); parent != nil {
				s.Room = parent.Room
			}
		}
		if s.Parent != "" {
			for id := s.Parent; id != ""; {
				par := t.schedule(id)
				if par == nil || par.ID == s.ID || par.Room != s.Room {
					return errors.New("parent must be in the same room and cannot create a cycle")
				}
				id = par.Parent
			}
		}
		if s.Trigger == "time" || s.Trigger == "once" || s.Trigger == "recurring" {
			s.Trigger = ""
		}
		if s.Trigger != "" && !slices.Contains([]string{"message", "received", "inbound", "complete", "failed", "evidence", "approval", "context", "manual"}, s.Trigger) {
			return errors.New("choose message, received, inbound, context, approval, complete, failed, evidence, manual or time")
		}
		if s.Room == "" {
			if s.Trigger != "" && s.Trigger != "manual" {
				return errors.New("choose a room for the event trigger")
			}
			// Keep every wake, including nested schedules, in the assigned room.
			s.Room = t.addRoom(first(s.Name, short(s.Brief, 48)), "project", s.Preset, nil)
		}
		if old := t.schedule(s.ID); old != nil && old.Room != s.Room {
			for _, child := range t.Schedules {
				if child.Parent == s.ID {
					return errors.New("move linked schedules together")
				}
			}
		}
		s.Cursor = t.base + int64(len(t.events))
		if s.At == "" && s.Trigger == "" && s.Parent == "" {
			s.At = now()
		}
		if s.Name == "" {
			s.Name = short(s.Brief, 48)
		}
		if old := t.schedule(s.ID); old != nil {
			s.Last = old.Last
			*old = s
		} else {
			s.Last = ""
			t.Schedules = append(t.Schedules, s)
		}
		r.ID = s.ID
		t.emit(Event{Room: s.Room, Actor: "user", Kind: "schedule", Text: s.Name})
		return nil
	}
	s := t.schedule(a.ID)
	if s == nil {
		return missing
	}
	if a.Action == "toggleSchedule" {
		s.Paused = !s.Paused
		t.emit(Event{Room: s.Room, Actor: "user", Kind: "schedule", Text: "Changed schedule · " + s.Name})
		return nil
	}
	id, err := t.wake(s, time.Now(), dev, "manual")
	r.ID = id
	return err
}
func quiet(s Schedule, at time.Time) bool {
	if s.QuietStart == "" {
		return false
	}
	loc, err := time.LoadLocation(s.Zone)
	if err != nil {
		return true
	}
	h := at.In(loc).Format("15:04")
	if s.QuietStart <= s.QuietEnd {
		return h >= s.QuietStart && h < s.QuietEnd
	}
	return h >= s.QuietStart || h < s.QuietEnd
}
func (t *txn) wake(s *Schedule, at time.Time, dev Device, trigger string) (string, error) {
	if s.Paused || quiet(*s, at) {
		return "", errors.New("schedule is paused or inside quiet hours")
	}
	id, err := t.start(Action{Brief: s.Brief, Preset: s.Preset, Model: s.Model, Room: s.Room, Budget: s.Budget}, dev, "schedule/"+s.ID)
	if err != nil {
		return "", err
	}
	s.Cursor = t.base
	s.Last = at.UTC().Format(time.RFC3339Nano)
	if s.Interval > 0 {
		loc, _ := time.LoadLocation(s.Zone)
		next, _ := time.Parse(time.RFC3339, s.At)
		if next.IsZero() {
			next = at
		}
		next = next.In(loc)
		if s.Interval%86400 == 0 {
			for !next.After(at) {
				next = next.AddDate(0, 0, s.Interval/86400)
			}
		} else if !next.After(at) {
			span := time.Duration(s.Interval) * time.Second
			next = next.Add((1 + at.Sub(next)/span) * span)
		}
		s.At = next.UTC().Format(time.RFC3339)
	} else if s.Trigger == "" && s.Parent == "" {
		s.Paused = true
	}
	t.emit(Event{Job: id, Kind: "wake", Actor: "scheduler", Target: leader, Text: s.Name + " · " + trigger})
	return id, nil
}
func (d *diskState) due(s Schedule, events []Event, at time.Time) string {
	if s.Paused || quiet(s, at) {
		return ""
	}

	if s.At != "" {
		next, _ := time.Parse(time.RFC3339, s.At)
		if next.After(at) {
			return ""
		}
	}
	for _, j := range d.Jobs {
		if j.Source == "schedule/"+s.ID && (j.Status == "running" || j.Status == "queued" || j.Status == "waiting") {
			return ""
		}
	}
	if s.Trigger == "" && s.Parent == "" {
		return "time"
	}
	if s.Trigger == "manual" {
		return ""
	}
	for i := len(events) - 1; i >= 0; i-- {
		e := events[i]
		if e.Seq <= s.Cursor {
			break
		}
		if e.Room != s.Room {
			continue
		}
		if e.Origin != "" && e.Origin != d.Node {
			continue
		}
		j := d.job(e.Job)
		if s.Parent != "" {
			if j != nil && e.Kind == "complete" && j.Source == "schedule/"+s.Parent {
				return "after " + s.Parent
			}
			continue
		}
		// Scheduled actions cannot recursively trigger unrelated scheduled work.
		if j != nil && strings.HasPrefix(j.Source, "schedule/") {
			continue
		}
		if s.Trigger == "inbound" && e.Kind == "contact.received" {
			return "on verified intake metadata"
		}
		if e.Kind == s.Trigger || s.Trigger == "context" && (e.Kind == "received" || e.Kind == "message") {
			return "on " + e.Kind
		}
	}
	return ""
}
func (o *Office) tick(at time.Time) {
	o.mu.Lock()
	defer o.mu.Unlock()
	for _, s := range o.d.Schedules {
		trigger := o.d.due(s, o.history, at)
		if trigger == "" {
			continue
		}
		report(o.changeLocked(func(t *txn) error {
			x := t.schedule(s.ID)
			dev := ownerDevice
			if x.Owner != "owner" {
				d := t.device(x.Owner)
				if d == nil || d.Revoked {
					x.Paused = true
					return nil
				}
				dev = *d
			}
			if _, err := t.wake(x, at, dev, trigger); err != nil {
				x.Paused = true
				t.emit(Event{Room: x.Room, Actor: "scheduler", Kind: "blocked", Text: err.Error()})
			}
			return nil
		}))
	}
}
