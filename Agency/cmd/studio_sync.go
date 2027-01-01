package cmd

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"os/signal"
	"regexp"
	"strings"
	"time"

	"github.com/ETEllis/teamcode/internal/studio"
	"github.com/spf13/cobra"
)

func syncCommands(root *cobra.Command, c *studioClient) {
	for _, pair := range [][2]string{{"identity", "/api/exchange"}, {"conflicts", "/api/conflicts"}} {
		root.AddCommand(&cobra.Command{Use: pair[0], Short: "Review office " + pair[0], Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
			return c.call(cmd.Context(), "GET", pair[1], nil, os.Stdout)
		}})
	}
	var endpoint, direction, pin string
	var follow bool
	cmd := &cobra.Command{Use: "sync ROOM --peer URL", Short: "Reconcile one room with an explicitly authorized second office", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		peer := studioClient{origin: endpoint, token: os.Getenv("AGENCY_PEER_TOKEN")}
		if peer.token == "" || endpoint == "" {
			return errors.New("set AGENCY_PEER_TOKEN and specify --peer, using a trusted second host")
		}
		ctx, stop := signal.NotifyContext(cmd.Context(), os.Interrupt)
		defer stop()
		for {
			err := reconcilePair(ctx, *c, peer, args[0], direction, pin, cmd.OutOrStdout())
			if !follow || errors.Is(err, errPeerMismatch) {
				return err
			}
			if errors.Is(err, errResolve) {
				fmt.Fprintln(cmd.ErrOrStderr(), err)
			} else if err != nil {
				fmt.Fprintln(cmd.ErrOrStderr(), "Reconciliation deferred. Both histories retained.", err)
			}
			select {
			case <-ctx.Done():
				return nil
			case <-time.After(30 * time.Second):
			}
		}
	}}
	cmd.Flags().StringVar(&endpoint, "peer", "", "Trusted peer origin. Use HTTPS for remote connections")
	cmd.Flags().StringVar(&pin, "expect-node", "", "Check the peer ID before the first transfer")
	cmd.Flags().StringVar(&direction, "direction", "both", "both, push, or pull")
	cmd.Flags().BoolVar(&follow, "follow", false, "Reconcile on reconnect until interrupted")
	root.AddCommand(cmd)
}

var errResolve = errors.New("review conflicts on the execution host before resuming")

var errPeerMismatch = errors.New("confirm the peer identity and authorization on both offices before continuing")
var syncID = regexp.MustCompile("^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}$")

type syncIdentity struct {
	Node  string
	Peers map[string]string
}

func reconcile(ctx context.Context, here, there studioClient, id, direction string, out io.Writer) error {
	return reconcilePair(ctx, here, there, id, direction, "", out)
}

func reconcilePair(ctx context.Context, here, there studioClient, id, direction, expected string, out io.Writer) error {
	if !syncID.MatchString(id) || id == "desk" {
		return errors.New("sync requires an explicit project room")
	}
	if direction != "both" && direction != "push" && direction != "pull" {
		return errors.New("unknown sync direction")
	}
	if expected != "" && !syncID.MatchString(expected) {
		return errPeerMismatch
	}
	clients := [2]studioClient{here, there}
	nodes := [2]syncIdentity{}
	for i, c := range clients {
		u, err := url.Parse(c.origin)
		if err != nil || u.Host == "" || u.User != nil || u.Path != "" && u.Path != "/" || u.RawQuery != "" || u.Fragment != "" || u.Scheme != "https" && !(u.Scheme == "http" && isLoopback(u.Hostname())) {
			return errors.New("specify the exact HTTPS origin or loopback server, with no path or credentials")
		}
		if err = c.call(ctx, "GET", "/api/exchange", nil, &nodes[i]); err != nil {
			return err
		}
		if !syncID.MatchString(nodes[i].Node) {
			return errPeerMismatch
		}
	}
	if nodes[0].Node == nodes[1].Node || expected != "" && nodes[1].Node != expected {
		return errPeerMismatch
	}
	for i, n := range nodes {
		if bound := n.Peers[id]; bound != "" && bound != nodes[1-i].Node {
			return errPeerMismatch
		}
	}
	path := "/api/exchange/" + url.PathEscape(id)
	var unresolved bool
	// The receiving host authenticates the peer before committing local state.
	// Fetch a fresh copy for every hop. An interrupted exchange can be replayed
	// safely because offers, grants and event IDs are durable.
	copyRoom := func(i int, allowMissing bool) (found, offered bool, err error) {
		var doc map[string]json.RawMessage
		if err = clients[i].call(ctx, "GET", path, nil, &doc); err != nil {
			if allowMissing && strings.HasPrefix(err.Error(), "404 ") {
				return false, false, nil
			}
			return false, false, err
		}
		var source string
		var held []string
		var jobs []struct{ Job struct{ TransferTo string } }
		if json.Unmarshal(doc["node"], &source) != nil || source != nodes[i].Node || json.Unmarshal(doc["jobs"], &jobs) != nil {
			return false, false, errPeerMismatch
		}
		if data := doc["held"]; data != nil {
			if e := json.Unmarshal(data, &held); e != nil {
				return false, false, e
			}
			unresolved = unresolved || len(held) > 0
		}
		for _, j := range jobs {
			offered = offered || j.Job.TransferTo != ""
		}
		doc["recipient"], _ = json.Marshal(nodes[1-i].Node)
		var reply studio.Reply
		if err = clients[1-i].call(ctx, "POST", path, doc, &reply); err != nil {
			return true, offered, err
		}
		if reply.ID != nodes[1-i].Node {
			return true, offered, errPeerMismatch
		}
		fmt.Fprintln(out, reply.Text)
		unresolved = unresolved || !strings.HasSuffix(reply.Text, ", 0 conflicts")
		return true, offered, nil
	}
	if direction != "both" {
		i := 0
		if direction == "pull" {
			i = 1
		}
		if _, pending, err := copyRoom(i, false); err != nil {
			return err
		} else if pending {
			fmt.Fprintln(out, "Use a two-way sync to complete the pending handoff.")
		}
	} else {
		// A missing source may be created by the reverse leg. A pending offer
		// requires the recipient to echo the stored checkpoint before release.
		for pass := 0; pass < 2; pass++ {
			have, first, err := copyRoom(0, pass == 0)
			if err != nil {
				return err
			}
			_, second, err := copyRoom(1, false)
			if err != nil {
				return err
			}
			if have && !first && !second {
				break
			}
		}
	}
	if unresolved {
		return errResolve
	}
	return nil
}
