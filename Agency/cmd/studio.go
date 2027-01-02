package cmd

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"

	"github.com/ETEllis/teamcode/internal/studio"
	"github.com/spf13/cobra"
)

type studioClient struct{ dir, origin, token string }

func (c studioClient) call(ctx context.Context, method, path string, data any, dst any) error {
	u, err := url.Parse(c.origin)
	if err != nil || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" || (u.Scheme != "https" && (u.Scheme != "http" || !isLoopback(u.Hostname()))) {
		return errors.New("use local HTTP or trusted HTTPS for the office URL")
	}
	secret := c.token
	if secret == "" {
		secret = os.Getenv("AGENCY_STUDIO_TOKEN")
	}
	if secret == "" {
		if !isLoopback(u.Hostname()) {
			return errors.New("set AGENCY_STUDIO_TOKEN to a paired device token")
		}
		b, err := os.ReadFile(filepath.Join(c.dir, "owner.token"))
		if err != nil {
			return errors.New("start the office with agency studio serve first")
		}
		secret = strings.TrimSpace(string(b))
	}
	var reader io.Reader
	if data != nil {
		b, err := json.Marshal(data)
		if err != nil {
			return err
		}
		reader = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimRight(c.origin, "/")+path, reader)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+secret)
	req.Header.Set("Content-Type", "application/json")
	if k := os.Getenv("AGENCY_REQUEST_ID"); k != "" {
		req.Header.Set("Idempotency-Key", k)
	}
	client := &http.Client{Timeout: 4 * time.Minute, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	if path == "/api/experiment" {
		client.Timeout = 0
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		var e struct{ Error string }
		_ = json.NewDecoder(io.LimitReader(resp.Body, 2048)).Decode(&e)
		return fmt.Errorf("%s: %s", resp.Status, e.Error)
	}
	if w, ok := dst.(io.Writer); ok {
		_, err = io.Copy(w, resp.Body)
		return err
	}
	return json.NewDecoder(resp.Body).Decode(dst)
}
func (c studioClient) action(ctx context.Context, a studio.Action) (studio.Reply, error) {
	var result studio.Reply
	err := c.call(ctx, "POST", "/api/action", a, &result)
	return result, err
}
func (c studioClient) state(ctx context.Context) (studio.State, error) {
	var state studio.State
	err := c.call(ctx, "GET", "/api/state", nil, &state)
	return state, err
}
func isLoopback(host string) bool {
	return net.ParseIP(host).IsLoopback() || strings.EqualFold(host, "localhost")
}
func studioPrint(v any) error {
	enc := json.NewEncoder(os.Stdout)
	enc.SetIndent("", "  ")
	return enc.Encode(v)
}
func (c studioClient) openSetup(ctx context.Context) error {
	u, err := url.Parse(c.origin)
	if err != nil || !isLoopback(u.Hostname()) {
		return errors.New("Open Settings → Setup in the connected office.")
	}
	var reply struct{ Ticket string }
	if err = c.call(ctx, "POST", "/api/setup/browser", struct{}{}, &reply); err != nil {
		return err
	}
	if len(reply.Ticket) != 43 {
		return errors.New("the office didn’t supply a sign-in link")
	}
	path := strings.TrimRight(c.origin, "/") + "/?setup=1#pair=" + url.QueryEscape(reply.Ticket)
	opener := "xdg-open"
	switch runtime.GOOS {
	case "darwin":
		opener = "open"
	case "windows":
		return exec.Command("rundll32", "url.dll,FileProtocolHandler", path).Run()
	}
	return exec.Command(opener, path).Run()
}

func init() {
	var c studioClient
	home, _ := os.UserHomeDir()
	dir := os.Getenv("AGENCY_STUDIO_HOME")
	if dir == "" {
		dir = filepath.Join(home, ".agency", "studio")
	}
	origin := os.Getenv("AGENCY_STUDIO_URL")
	if origin == "" {
		origin = "http://127.0.0.1:7463"
	}
	root := &cobra.Command{Use: "studio", Short: "Run the shared Agency office, review work and direct a team"}
	root.PersistentFlags().StringVar(&c.dir, "home", dir, "Private office data directory")
	root.PersistentFlags().StringVar(&c.origin, "url", origin, "Agency Studio server")
	var addr, cert, key, team, site string
	var launch, self bool
	serve := &cobra.Command{Use: "serve", Short: "Open an authenticated office on this host", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		return serveOffice(cmd.Context(), c.dir, addr, cert, key, launch, self, team, site)
	}}
	serve.Flags().StringVar(&site, "site", "", "Opt-in local campaign preview directory under /launch/")
	serve.Flags().StringVar(&team, "team", "", "Choose a team in the opened browser")
	serve.Flags().StringVar(&addr, "listen", "127.0.0.1:7463", "Host and port, TLS required outside loopback")
	serve.Flags().BoolVar(&launch, "open", false, "Launch a local browser with a one-use sign-in link")
	serve.Flags().BoolVar(&self, "pin", false, "Create or reuse a private TLS identity for paired devices")
	serve.Flags().StringVar(&cert, "cert", "", "Path to TLS certificate PEM")
	serve.Flags().StringVar(&key, "key", "", "Path to TLS key PEM")
	root.AddCommand(serve)
	root.AddCommand(&cobra.Command{Use: "setup", Short: "Open guided account, model and voice setup for this office", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, _ []string) error { return c.openSetup(cmd.Context()) }})
	root.AddCommand(&cobra.Command{Use: "state", Short: "Read the complete authorized office state as JSON", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, _ []string) error {
		state, err := c.state(cmd.Context())
		if err != nil {
			return err
		}
		return studioPrint(state)
	}})
	root.AddCommand(&cobra.Command{Use: "action [json]", Short: "Submit an office action from JSON or stdin", Args: cobra.MaximumNArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		var in io.Reader = os.Stdin
		if len(args) > 0 {
			in = strings.NewReader(args[0])
		}
		dec := json.NewDecoder(io.LimitReader(in, 1<<20))
		dec.DisallowUnknownFields()
		var a studio.Action
		if err := dec.Decode(&a); err != nil {
			return err
		}
		result, err := c.action(cmd.Context(), a)
		if err != nil {
			return err
		}
		return studioPrint(result)
	}})
	root.AddCommand(&cobra.Command{Use: "artifact <id>", Short: "Write an authorized artifact to stdout", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		return c.call(cmd.Context(), "GET", "/api/artifacts/"+url.PathEscape(args[0]), nil, os.Stdout)
	}})
	var run studio.Action
	kickoff := &cobra.Command{Use: "run <brief>", Short: "Give the selected team a brief, or read from stdin with -", Args: cobra.MinimumNArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		run.Brief = strings.Join(args, " ")
		if run.Brief == "-" {
			b, err := io.ReadAll(io.LimitReader(os.Stdin, 64001))
			if err != nil {
				return err
			}
			run.Brief = string(b)
		}
		run.Action = "run"
		result, err := c.action(cmd.Context(), run)
		if err != nil {
			return err
		}
		return studioPrint(result)
	}}
	kickoff.Flags().StringVar(&run.Preset, "team", "director", "Team ID")
	kickoff.Flags().StringVar(&run.Model, "model", "", "Model profile (defaults to the configured office model)")
	kickoff.Flags().StringVar(&run.Room, "room", "", "Room ID. Defaults to a new project")
	kickoff.Flags().IntVar(&run.Budget, "budget", 0, "Total token budget. Zero follows the profile")
	root.AddCommand(kickoff)
	root.AddCommand(&cobra.Command{Use: "replay JOB", Short: "Export a redacted run with its original public team as JSON", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		return c.call(cmd.Context(), "GET", "/api/jobs/"+url.PathEscape(args[0])+"/replay", nil, os.Stdout)
	}})
	var balanced bool
	experiment := &cobra.Command{Use: "compare PROFILE", Short: "Compare four team structures on local checkout and consent decisions", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		var data bytes.Buffer
		if err := c.call(cmd.Context(), "POST", "/api/experiment", map[string]any{"profile": args[0], "balanced": balanced}, io.MultiWriter(cmd.OutOrStdout(), &data)); err != nil {
			return err
		}
		for _, line := range bytes.Split(data.Bytes(), []byte("\n")) {
			var message struct{ Error string }
			if json.Unmarshal(line, &message) == nil && message.Error != "" {
				return errors.New(message.Error)
			}
		}
		return nil
	}}
	experiment.Flags().BoolVar(&balanced, "balanced", false, "Rotate decisions through every answer position (204 local calls)")
	root.AddCommand(experiment)
	syncCommands(root, &c)
	root.AddCommand(studioTerminal(&c), studioCode(&c))
	rootCmd.AddCommand(root)
}

func serveOffice(ctx context.Context, dir, addr, cert, key string, launch, self bool, team, site string) error {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return err
	}
	if !isLoopback(host) && !self && (cert == "" || key == "") {
		return errors.New("non-loopback listeners require --cert and --key or --pin")
	}
	if (cert == "") != (key == "") || self && cert != "" {
		return errors.New("specify either a TLS key pair or --pin")
	}
	l, err := net.Listen("tcp", addr)
	if err != nil {
		return err
	}
	defer l.Close()
	o, err := studio.OpenHost(dir)
	if err != nil {
		return err
	}
	defer o.Close()
	v, err := o.Voice()
	if err != nil {
		return err
	}
	if self {
		cert, key, err = officeTLS(dir, host)
		if err != nil {
			return err
		}
	}
	scheme := "http"
	comm, err := o.Contact()
	if err != nil {
		return err
	}
	handler, err := previewSite(site, host, o.Handler(v, comm))
	if err != nil {
		return err
	}
	server := &http.Server{Handler: handler, ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 90 * time.Second, MaxHeaderBytes: 16 << 10, TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12}}
	if cert != "" {
		scheme = "https"
		pair, e := tls.LoadX509KeyPair(cert, key)
		if e != nil {
			return e
		}
		fmt.Printf("Device certificate SHA-256  %x\n", sha256.Sum256(pair.Certificate[0]))
	}
	if err = o.Start(); err != nil {
		return err
	}
	base := scheme + "://" + l.Addr().String()
	fmt.Printf("Agency · Your intent, multiplied.\n%s\nPrivate credentials  %s\n", base, filepath.Join(dir, "owner.token"))
	if launch && isLoopback(host) {
		path := base + "/"
		if team != "" {
			path += "?team=" + url.QueryEscape(team)
		}
		path += "#pair=" + o.Bootstrap()
		var opener *exec.Cmd
		switch runtime.GOOS {
		case "darwin":
			opener = exec.Command("open", path)
		case "windows":
			opener = exec.Command("rundll32", "url.dll,FileProtocolHandler", path)
		default:
			opener = exec.Command("xdg-open", path)
		}
		if err = opener.Start(); err != nil {
			fmt.Fprintln(os.Stderr, "Open the printed URL to pair manually.")
		} else {
			go opener.Wait()
		}
	}
	ctx, stop := signal.NotifyContext(ctx, os.Interrupt, syscall.SIGTERM)
	defer stop()
	// The private desktop bundle owns the write end of this pipe. EOF also
	// reaches us after a crash, when AppKit cannot send a termination notice.
	// Terminal and server instances retain their independent lifetimes.
	if runtime.GOOS == "darwin" && os.Getenv("AGENCY_STUDIO_LIFETIME") == "parent-pipe" {
		go func() {
			_, _ = io.Copy(io.Discard, os.Stdin)
			stop()
		}()
	}
	done := make(chan error, 1)
	go func() {
		if cert != "" {
			done <- server.ServeTLS(l, cert, key)
		} else {
			done <- server.Serve(l)
		}
	}()
	select {
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 4*time.Second)
		defer cancel()
		if err = server.Shutdown(shutdown); err != nil {
			_ = server.Close()
		}
		return nil
	case err = <-done:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	}
}
func officeTLS(dir, host string) (string, string, error) {
	cert := filepath.Join(dir, "office.pem")
	key := filepath.Join(dir, "office-key.pem")
	if _, err := os.Stat(cert); err == nil {
		return cert, key, nil
	}
	secret, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return "", "", err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return "", "", err
	}
	template := x509.Certificate{SerialNumber: serial, Subject: pkix.Name{CommonName: "Agency office"}, NotBefore: time.Now().Add(-time.Minute), NotAfter: time.Now().AddDate(0, 6, 0), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}, DNSNames: []string{"localhost"}, IPAddresses: []net.IP{net.ParseIP("127.0.0.1")}}
	if ip := net.ParseIP(host); ip != nil {
		template.IPAddresses = append(template.IPAddresses, ip)
	} else if host != "" {
		template.DNSNames = append(template.DNSNames, host)
	}
	der, err := x509.CreateCertificate(rand.Reader, &template, &template, &secret.PublicKey, secret)
	if err != nil {
		return "", "", err
	}
	enc, err := x509.MarshalPKCS8PrivateKey(secret)
	if err != nil {
		return "", "", err
	}
	if err = os.WriteFile(key, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: enc}), 0600); err != nil {
		return "", "", err
	}
	err = os.WriteFile(cert, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}), 0600)
	return cert, key, err
}
