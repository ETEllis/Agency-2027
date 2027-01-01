package studio

import (
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
)

// A reassignment changes a single run. Never edit the persistent bot's
// contract or give the incoming identity the prior actor's stronger grants.
func (t *txn) assign(a Action, dev Device, r *Reply) error {
	if !dev.Owner {
		return denied
	}
	j := t.job(a.Job)
	if j == nil {
		return missing
	}
	if j.TransferTo != "" || j.Home != t.Node || j.Status == "done" || j.Status == "cancelled" || j.Status == "waiting" || j.Preset == "checkout" || a.Version != 0 && a.Version != j.Revision {
		return conflict
	}
	if _, ok := t.Competing[j.ID]; ok {
		return conflict
	}
	p := t.Runs[j.ID]
	source := t.agent(a.Target)
	if source == nil || !slices.Contains(source.Tools, "read") {
		return errors.New("select an available teammate with read access")
	}
	if slices.ContainsFunc(p.people(), func(h Agent) bool { return h.ID == source.ID }) {
		return errors.New("that agent already has a position in this team")
	}
	i := 0
	for _, role := range p.Roles {
		for k, prior := range role.Partners {
			if prior.ID != a.Actor {
				i++
				continue
			}
			if t.Tasks[j.ID]["step"+strconv.Itoa(i)] != "" {
				return errors.New("that step is complete. Branch the job to replace a contributor retroactively")
			}
			incoming := *source
			incoming.Tools = filter(source.Tools, func(s string) bool { return slices.Contains(prior.Tools, s) })
			if !slices.Contains(incoming.Tools, "read") {
				return denied
			}
			if p.ID == "pair" || p.ID == "overnight" {
				required := "write"
				if i == 1 {
					required = "test"
				}
				if !slices.Contains(incoming.Tools, required) {
					return fmt.Errorf("this position requires %s access", required)
				}
			}
			incoming.Memory = "job"
			incoming.MCP = []string{}
			incoming.Plugins = []string{}
			incoming.Data = []string{"brief", "job-artifacts"}
			incoming.Aliases = append(slices.Clone(prior.Aliases), prior.ID)
			incoming.Mission = prior.Mission
			incoming.Prompt = source.Prompt + "\nTemporary assignment: " + prior.Mission + " Only these operations remain available: " + strings.Join(incoming.Tools, ", ") + ". No cross-room access."
			incoming.Model = first(a.Model, incoming.Model, j.Model)
			if err := t.canUse(incoming.Model, dev); err != nil {
				return err
			}
			if t.Tasks[j.ID]["sources"] != "" && !t.profile(incoming.Model).Local {
				return denied
			}
			if t.Tasks[j.ID]["modelOverride"] != "" {
				incoming.Model = j.Model
			}
			role.Partners[k] = incoming
			t.Runs[j.ID] = p
			status := "queued"
			if j.Status == "paused" {
				status = "paused"
			}
			t.stop(j, status)
			r.ID = j.ID
			t.emit(Event{Job: j.ID, Actor: prior.ID, Target: incoming.ID, Model: incoming.Model, Kind: "reassign", Text: "One assignment only. Prior work retained. Access limited to " + strings.Join(incoming.Tools, ", ") + ". " + a.Text})
			return nil
		}
	}
	return errors.New("the outgoing agent is not on this assignment")
}
