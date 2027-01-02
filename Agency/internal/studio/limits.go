package studio

import (
	"context"
	"errors"
	"fmt"
)

type inflight struct {
	n       int
	changed chan struct{}
}

// A fresh profile lookup after every wake makes downward concurrency changes
// effective without abandoning in-flight requests or closing a live semaphore.
func (o *Office) acquire(ctx context.Context, p Profile) (func(), error) {
	group := p.ID
	if p.Provider == "ollama" {
		group = p.BaseURL
	}
	for {
		active, err := o.profileFor(p.ID)
		if err != nil {
			return nil, err
		}
		if active.BaseURL != p.BaseURL || active.Provider != p.Provider || active.BrowserLogin != p.BrowserLogin || active.Model != p.Model {
			return nil, errors.New("model profile changed during dispatch")
		}
		if err = ctx.Err(); err != nil {
			return nil, err
		}
		o.gateMu.Lock()
		g := o.gates[group]
		if g == nil {
			g = &inflight{changed: make(chan struct{})}
			o.gates[group] = g
		}
		if g.n < max(1, active.Concurrency) {
			g.n++
			o.gateMu.Unlock()
			return func() {
				o.gateMu.Lock()
				defer o.gateMu.Unlock()
				g.n--
				close(g.changed)
				g.changed = make(chan struct{})
			}, nil
		}
		wake := g.changed
		o.gateMu.Unlock()
		select {
		case <-wake:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

func resetWork(m map[string]string) map[string]string {
	n := map[string]string{}
	for _, k := range []string{"sources", "codeFiles", "modelOverride"} {
		if m[k] != "" {
			n[k] = m[k]
		}
	}
	return n
}
func (d *diskState) authorizedModel(j *Job, p Profile) error {
	if j.Home != d.Node || j.TransferTo != "" {
		return denied
	}
	if _, locked := d.Competing[j.ID]; locked {
		return conflict
	}
	if j.Owner != "owner" {
		dev := d.device(j.Owner)
		if dev == nil || dev.Revoked || !dev.sees(j.Room) || !dev.Owner && !p.Local {
			return denied
		}
	}
	if j.GuestOnly && !p.Local {
		return denied
	}
	if !p.Local {
		if d.LocalOnly {
			return errors.New("this office is local only")
		}
		m := d.Tasks[j.ID]
		if m["sources"] != "" {
			return errors.New("source work cannot be routed to a hosted model")
		}
		for _, a := range j.Artifacts {
			if a.Name == "sources.json" {
				return errors.New("job has local-only source artifacts")
			}
		}
	}
	return nil
}
func (r run) metered(ctx context.Context, a Agent, p Profile, system, text string, limit int) (completion, error) {
	reserved := len(system) + len(text) + limit + 128
	err := r.edit(func(t *txn, j *Job) error {
		if e := t.authorizedModel(j, p); e != nil {
			return e
		}
		if j.Budget > 0 && reserved > j.Budget-j.Spent-j.Reserved {
			return errors.New("remaining budget cannot cover one bounded call")
		}
		j.Reserved += reserved
		return nil
	})
	if err != nil {
		return completion{}, err
	}
	result, err := r.o.complete(ctx, p, system, text, limit, nil)
	// Settlement is independent of output acceptance. A late answer can be
	// charged without allowing a stale worker to write its proposed artifact.
	settlement := r.o.change(func(t *txn) error {
		j := t.job(r.job.ID)
		if j == nil || j.Home != t.Node || j.TransferTo != "" {
			return nil
		}
		if result.Tokens > 0 {
			j.Reserved = max(0, j.Reserved-reserved)
			j.Spent += result.Tokens
			j.Estimate += result.Cost
		} else {
			t.emit(Event{Job: j.ID, Kind: "unmetered", Actor: a.ID, Model: p.ID, Text: fmt.Sprintf("No usage receipt. Keeping a conservative reserve of %d tokens.", reserved)})
		}
		return nil
	})
	if settlement != nil {
		return completion{}, settlement
	}
	return result, err
}
