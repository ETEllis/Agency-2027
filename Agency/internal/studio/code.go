package studio

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"go/ast"
	"go/build"
	"go/parser"
	gotoken "go/token"
	"maps"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/pmezard/go-difflib/difflib"
	"github.com/tetratelabs/wazero"
	"github.com/tetratelabs/wazero/imports/wasi_snapshot_preview1"
	"github.com/tetratelabs/wazero/sys"
)

var sourceName = regexp.MustCompile("^[A-Za-z0-9_-][A-Za-z0-9._-]*$")
var privatePattern = regexp.MustCompile("(?i)(-----BEGIN [ A-Z]*PRIVATE KEY-----|sk-[a-z0-9_-]{24,}|gh[pousr]_[a-z0-9]{24,}|AKIA[A-Z0-9]{16}|Bearer [a-z0-9_-]{25,})")

// ValidateFiles enforces the same source envelope on client and host.
// The recognizers catch common secret formats; selection remains explicit.
func ValidateFiles(files map[string]string) error {
	if len(files) > 12 {
		return errors.New("select up to 12 text files per assignment")
	}
	limit := 80000
	seen := map[string]bool{}
	for name, text := range files {
		limit -= len(text)
		if limit < 0 || len(name) > 150 || !utf8.ValidString(text) || strings.ContainsRune(text, 0) {
			return errors.New("provide plain UTF-8 text files totalling at most 80 KB")
		}
		lower := strings.ToLower(name)
		if seen[lower] || privatePattern.MatchString(text) || strings.Contains(lower, "credential") || strings.Contains(lower, "secret") || strings.Contains(lower, ".env.") {
			return errors.New("duplicate paths or potentially sensitive material. Review selected files")
		}
		seen[lower] = true
		for _, piece := range strings.Split(name, "/") {
			if !sourceName.MatchString(piece) || strings.HasSuffix(piece, ".") {
				return errors.New("use safe relative paths without hidden components")
			}
		}
		if !slices.Contains(strings.Fields("go js mjs ts tsx jsx html css md json py rs swift kt java sh txt sql rb yaml yml toml vue c h cpp cs lua"), strings.TrimPrefix(path.Ext(lower), ".")) {
			return errors.New("unknown file type in the source selection")
		}
	}
	for name := range seen {
		for dir := path.Dir(name); dir != "."; dir = path.Dir(dir) {
			if seen[dir] {
				return errors.New("a source path collides with a directory")
			}
		}
	}
	return nil
}
func attachSource(t *txn, j *Job, files map[string]string) error {
	if len(files) == 0 {
		return nil
	}
	if err := ValidateFiles(files); err != nil {
		return err
	}
	if j.Preset != "pair" && j.Preset != "overnight" {
		return errors.New("select Coding pair or Overnight build & QA for source work")
	}
	b, err := json.Marshal(files)
	if err != nil {
		return err
	}
	a := t.file(j, "sources.json", "application/json", b)
	t.Tasks[j.ID]["sources"] = a.ID
	t.emit(Event{Job: j.ID, Kind: "artifact", Actor: "user", Text: fmt.Sprintf("Attached %d selected source files", len(files)), Artifact: a.ID})
	return nil
}

func codeDiff(before, after map[string]string) (string, error) {
	names := slices.Sorted(maps.Keys(after))
	var diff strings.Builder
	for _, name := range names {
		left := "a/" + name
		if _, ok := before[name]; !ok {
			left = "/dev/null"
		}
		patch, err := difflib.GetUnifiedDiffString(difflib.UnifiedDiff{A: difflib.SplitLines(before[name]), B: difflib.SplitLines(after[name]), FromFile: left, ToFile: "b/" + name, Context: 3})
		if err != nil {
			return "", err
		}
		diff.WriteString(patch)
	}
	return diff.String(), nil
}

type capped struct{ b bytes.Buffer }

func (c *capped) String() string { return c.b.String() }

func (c *capped) Write(b []byte) (int, error) {
	n := len(b)
	if c.b.Len() < 64000 {
		_, _ = c.b.Write(b[:min(n, 64000-c.b.Len())])
	}
	return n, nil
}

// A trusted Go compiler builds a single stdlib-only package for WASI. No guest
// code runs as a host process. The VM has no mounts, network, environment,
// process API, stdin, clock injection or host credentials.
func wasmTests(ctx context.Context, dir string, files map[string]string) (string, error) {
	if err := ValidateFiles(files); err != nil {
		return "", err
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return "", err
	}
	folder, err := os.MkdirTemp(dir, "package-")
	if err != nil {
		return "", err
	}
	defer os.RemoveAll(folder)
	var tests []string
	target := build.Default
	target.GOOS = "wasip1"
	target.GOARCH = "wasm"
	target.CgoEnabled = false
	for name, text := range files {
		if path.Dir(name) != "." || !strings.HasSuffix(name, ".go") {
			return "", errors.New("automatic verification requires a single Go package")
		}
		if strings.Contains(text, "//go:") || strings.Contains(text, "// +build") {
			return "", errors.New("compiler directives are not allowed")
		}
		if strings.HasSuffix(name, "_test.go") {
			unit, e := parser.ParseFile(gotoken.NewFileSet(), name, text, parser.SkipObjectResolution)
			if e != nil {
				return "", e
			}
			for _, decl := range unit.Decls {
				fn, ok := decl.(*ast.FuncDecl)
				if !ok || fn.Recv != nil {
					continue
				}
				label := fn.Name.Name
				if label == "TestMain" {
					return "", errors.New("custom TestMain is outside the automatic rehearsal contract")
				}
				if strings.HasPrefix(label, "Test") {
					suffix := strings.TrimPrefix(label, "Test")
					r, _ := utf8.DecodeRuneInString(suffix)
					if !unicode.IsLower(r) {
						tests = append(tests, label)
					}
				}
			}
		}
		if err = os.WriteFile(filepath.Join(folder, name), []byte(text), 0600); err != nil {
			return "", err
		}
		include, e := target.MatchFile(folder, name)
		if e != nil || !include {
			return "", fmt.Errorf("WASI cannot include %s. Isolate portable Go files before testing", name)
		}
	}
	if len(tests) == 0 {
		return "", errors.New("no Go regression tests supplied")
	}
	if err = os.WriteFile(filepath.Join(folder, "go.mod"), []byte("module example.org/agency/work\n\ngo 1.24\n"), 0600); err != nil {
		return "", err
	}
	compileCtx, stop := context.WithTimeout(ctx, 100*time.Second)
	defer stop()
	cmd := exec.CommandContext(compileCtx, "go", "test", "-c", "-p=1", "-trimpath", "-o", "candidate.wasm", ".")
	cmd.Dir = folder
	cmd.Env = []string{"GOWORK=off", "GOENV=off", "GOPROXY=off", "GOSUMDB=off", "GOTOOLCHAIN=local", "CGO_ENABLED=0", "GOMAXPROCS=1", "GOMEMLIMIT=160MiB", "GOOS=wasip1", "GOARCH=wasm", "HOME=" + folder, "GOPATH=" + folder + "/gopath"}
	for _, key := range []string{"PATH", "TMPDIR", "GOCACHE", "GOTMPDIR", "GOROOT", "SystemRoot", "TEMP", "TMP"} {
		if v := os.Getenv(key); v != "" {
			cmd.Env = append(cmd.Env, key+"="+v)
		}
	}
	if os.Getenv("GOCACHE") == "" {
		cmd.Env = append(cmd.Env, "GOCACHE="+filepath.Join(dir, "compile-cache"))
	}
	var log capped
	cmd.Stdout = &log
	cmd.Stderr = &log
	if err = cmd.Run(); err != nil {
		return strings.ReplaceAll(log.String(), folder, "<candidate>"), fmt.Errorf("compile: %w", err)
	}
	b, err := os.ReadFile(filepath.Join(folder, "candidate.wasm"))
	if err != nil {
		return "", err
	}
	out, e := runWasm(ctx, b)
	if e != nil {
		return out, e
	}
	for _, name := range tests {
		if !strings.Contains(out, "--- PASS: "+name+" (") {
			return out, fmt.Errorf("no observed pass for %s", name)
		}
	}
	return out, nil
}
func runWasm(parent context.Context, b []byte) (string, error) {
	ctx, cancel := context.WithTimeout(parent, 15*time.Second)
	defer cancel()
	engine := wazero.NewRuntimeWithConfig(ctx, wazero.NewRuntimeConfigInterpreter().WithMemoryLimitPages(1024).WithCloseOnContextDone(true))
	defer engine.Close(context.Background())
	if _, err := wasi_snapshot_preview1.Instantiate(ctx, engine); err != nil {
		return "", err
	}
	var out capped
	config := wazero.NewModuleConfig().WithStdout(&out).WithStderr(&out).WithArgs("candidate.test", "-test.v", "-test.timeout=8s")
	_, err := engine.InstantiateWithConfig(ctx, b, config)
	var code *sys.ExitError
	if errors.As(err, &code) && code.ExitCode() == 0 {
		err = nil
	}
	if err == nil && (!strings.Contains(out.String(), "--- PASS: Test") || !strings.Contains(out.String(), "PASS\n")) {
		err = errors.New("no completed test case in rehearsal")
	}
	return out.String(), err
}
