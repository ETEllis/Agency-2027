package cmd

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"

	"github.com/ETEllis/teamcode/internal/studio"
	"github.com/spf13/cobra"
)

// Select files on the client. An office server never acquires arbitrary read
// access to the person at the keyboard's machine.
func studioCode(c *studioClient) *cobra.Command {
	var base, model, room, team string
	var budget int
	var files []string
	cmd := &cobra.Command{Use: "code [--file PATH ...] BRIEF", Short: "Propose and test a patch using only selected project files", Args: cobra.MinimumNArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		if team != "pair" && team != "overnight" {
			return errors.New("use --team pair or --team overnight")
		}
		if len(files) > 12 {
			return errors.New("select up to 12 source files")
		}
		root, err := os.OpenRoot(base)
		if err != nil {
			return err
		}
		defer root.Close()
		items := map[string]string{}
		for _, name := range files {
			path := filepath.ToSlash(name)
			if _, found := items[path]; found {
				return errors.New("remove duplicate --file selections")
			}
			if err = studio.ValidateFiles(map[string]string{path: ""}); err != nil {
				return err
			}
			st, err := root.Lstat(name)
			if err != nil {
				return err
			}
			if !st.Mode().IsRegular() || st.Size() > 80000 {
				return fmt.Errorf("select a small regular source file: %s", name)
			}
			f, err := root.Open(name)
			if err != nil {
				return err
			}
			current, e := f.Stat()
			if e != nil || !current.Mode().IsRegular() || !os.SameFile(st, current) {
				f.Close()
				return fmt.Errorf("source changed while opening %s", name)
			}
			b, err := io.ReadAll(io.LimitReader(f, 80001))
			f.Close()
			if err != nil {
				return err
			}
			items[path] = string(b)
		}
		if err = studio.ValidateFiles(items); err != nil {
			return err
		}
		if len(items) > 0 {
			s, err := c.state(cmd.Context())
			if err != nil {
				return err
			}
			ok := false
			for _, p := range s.Profiles {
				if p.ID == model && p.Local {
					ok = true
				}
			}
			if !ok || !s.LocalOnly {
				return errors.New("source uploads from the CLI require a local-only office and model profile")
			}
		}
		r, err := c.action(cmd.Context(), studio.Action{Action: "run", Preset: team, Room: room, Model: model, Budget: budget, Brief: strings.Join(args, " "), Files: items})
		if err != nil {
			return err
		}
		return studioPrint(r)
	}}
	cmd.Flags().StringVar(&base, "project", ".", "Read source files relative to this folder")
	cmd.Flags().StringArrayVar(&files, "file", nil, "Explicit source path to include. Repeat for more files")
	cmd.Flags().StringVar(&team, "team", "pair", "Coding pair or overnight release team")
	cmd.Flags().IntVar(&budget, "budget", 0, "Maximum model tokens for the whole job, zero follows the selected profile")
	cmd.Flags().StringVar(&room, "room", "", "Existing project room")
	cmd.Flags().StringVar(&model, "model", "local", "Existing model profile")
	return cmd
}
