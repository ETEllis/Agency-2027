package studio

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/json"
	"errors"
	"math/big"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

// A five-minute, single-use invite grants a distinct revocable device identity.
// The primary owner credential and provider keys never leave the original office.
type pendingLink struct {
	issuer string
	name   string
	until  time.Time
}
type deviceLinks struct {
	mu          sync.Mutex
	pending     map[string]pendingLink
	server      *http.Server
	origin, pin string
	handler     http.Handler
}
type linkIdentity struct {
	Address string
	Port    int
	Leaf    []byte
	Key     []byte
}
type invitation struct {
	Origin string `json:"origin"`
	Pin    string `json:"pin"`
	Ticket string `json:"ticket"`
}

func (s *deviceLinks) close() {
	s.mu.Lock()
	if s.server != nil {
		_ = s.server.Close()
		s.server = nil
	}
	s.pending = nil
	s.mu.Unlock()
}

func localAddress() (net.IP, error) { return preferredAddress("") }

func newLinkIdentity(ip net.IP) (linkIdentity, error) {
	var saved linkIdentity
	secret, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return saved, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return saved, err
	}
	leaf := &x509.Certificate{SerialNumber: serial, Subject: pkix.Name{CommonName: "Agency office"}, NotBefore: time.Now().Add(-time.Minute), NotAfter: time.Now().AddDate(0, 6, 0), KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}, IPAddresses: []net.IP{ip}}
	saved.Address = ip.String()
	saved.Leaf, err = x509.CreateCertificate(rand.Reader, leaf, leaf, &secret.PublicKey, secret)
	if err != nil {
		return saved, err
	}
	saved.Key, err = x509.MarshalPKCS8PrivateKey(secret)
	return saved, err
}

func (o *Office) bindLinks(ip net.IP, create bool) (string, string, error) {
	s := &o.links
	s.mu.Lock()
	defer s.mu.Unlock()
	if o.ctx.Err() != nil {
		return "", "", errors.New("This office is closing.")
	}
	if s.server != nil && s.handler != nil {
		if strings.HasPrefix(s.origin, "https://"+ip.String()+":") {
			return s.origin, s.pin, nil
		}
		_ = s.server.Close()
		s.server = nil
		s.pending = nil
	}
	if s.handler == nil {
		return "", "", errors.New("Start the office before linking.")
	}
	file := filepath.Join(o.dir, "paired-network.json")
	var saved linkIdentity
	data, err := os.ReadFile(file)
	if err == nil {
		err = json.Unmarshal(data, &saved)
		if err != nil {
			return "", "", errors.New("Couldn’t read the saved network configuration.")
		}
	}
	needsNew := saved.Address != ip.String()
	if !needsNew {
		cert, e := x509.ParseCertificate(saved.Leaf)
		needsNew = e != nil || time.Now().After(cert.NotAfter) || cert.VerifyHostname(ip.String()) != nil
	}
	if needsNew {
		if !create {
			return "", "", errors.New("Reconnect to the original network or generate a new invitation.")
		}
		var e error
		saved, e = newLinkIdentity(ip)
		if e != nil {
			return "", "", e
		}
	}
	k, err := x509.ParsePKCS8PrivateKey(saved.Key)
	if err != nil {
		return "", "", err
	}
	addr := net.JoinHostPort(ip.String(), strconv.Itoa(saved.Port))
	listener, err := net.Listen("tcp4", addr)
	if err != nil && create && saved.Port != 0 {
		listener, err = net.Listen("tcp4", net.JoinHostPort(ip.String(), "0"))
	}
	if err != nil {
		return "", "", err
	}
	if port := listener.Addr().(*net.TCPAddr).Port; port != saved.Port || needsNew {
		saved.Port = port
		body, e := json.Marshal(saved)
		if e == nil {
			e = saveNetwork(file, body)
		}
		if e != nil {
			_ = listener.Close()
			return "", "", e
		}
	}
	endpoint := s.handler
	server := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/health" && !strings.HasPrefix(r.URL.Path, "/api/") {
			http.NotFound(w, r)
			return
		}
		endpoint.ServeHTTP(w, r)
	}), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 90 * time.Second, MaxHeaderBytes: 16 << 10, TLSConfig: &tls.Config{MinVersion: tls.VersionTLS12, Certificates: []tls.Certificate{{Certificate: [][]byte{saved.Leaf}, PrivateKey: k}}}}
	s.server = server
	s.origin = "https://" + listener.Addr().String()
	s.pin = digest(saved.Leaf)
	go func() { _ = server.ServeTLS(listener, "", "") }()
	return s.origin, s.pin, nil
}

func saveNetwork(path string, body []byte) error {
	file, err := os.CreateTemp(filepath.Dir(path), ".link-")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	_, err = file.Write(body)
	if e := file.Close(); err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(file.Name(), path)
}
func (o *Office) attachLinks(handler http.Handler) {
	s := &o.links
	s.mu.Lock()
	s.handler = handler
	s.mu.Unlock()
	// A local-network socket is opt-in. Relaunch reuses the same key and port
	// only after a device actually redeemed an invitation.
	if _, err := os.Stat(filepath.Join(o.dir, "paired-network.json")); err == nil && o.hasLinkedOwner() {
		var saved linkIdentity
		info, err := os.ReadFile(filepath.Join(o.dir, "paired-network.json"))
		if err == nil && json.Unmarshal(info, &saved) == nil {
			for _, n := range activeNetworks() {
				if n.ip.String() == saved.Address {
					_, _, _ = o.bindLinks(n.ip, false)
					break
				}
			}
		}
	}
}
func (o *Office) hasLinkedOwner() bool {
	o.mu.RLock()
	defer o.mu.RUnlock()
	for _, d := range o.d.Devices {
		if d.Owner && !d.Revoked {
			return true
		}
	}
	return false
}

func (o *Office) issueLink(dev Device, name, origin, pin string) (invitation, time.Time) {
	now := time.Now()
	until := now.Add(5 * time.Minute)
	t := token()
	o.links.mu.Lock()
	defer o.links.mu.Unlock()
	if o.links.pending == nil {
		o.links.pending = make(map[string]pendingLink)
	}
	for k, link := range o.links.pending {
		if link.issuer == dev.ID || !now.Before(link.until) {
			delete(o.links.pending, k)
		}
	}
	o.links.pending[digest([]byte(t))] = pendingLink{dev.ID, first(strings.TrimSpace(name), "My device"), until}
	return invitation{Origin: origin, Pin: pin, Ticket: t}, until
}

func (o *Office) setupInvite(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name    string `json:"name"`
		Network string `json:"network"`
	}
	if err := decodeBody(w, r, &body); err != nil {
		fail(w, 400, err.Error())
		return
	}
	if body.Network == "public" {
		u, e := url.Parse(os.Getenv("AGENCY_PUBLIC_URL"))
		if e != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || u.Port() != "" || u.Path != "" && u.Path != "/" || u.RawQuery != "" || u.Fragment != "" ||
			!(nativeOwner(o, r) || secureOrigin(r) && strings.EqualFold(r.Host, u.Host)) {
			fail(w, 403, "Open this office on its registered HTTPS address or its own host.")
			return
		}
		origin := "https://" + u.Host
		inv, until := o.issueLink(requestDevice(r.Context()), body.Name, origin, "")
		jsonOut(w, 200, payload{"webLink": origin + "/#pair=" + inv.Ticket, "expires": until.UTC().Format(time.RFC3339)})
		return
	}
	if body.Network != "" && body.Network != "private" && body.Network != "vpn" && body.Network != "lan" {
		fail(w, 400, "Choose a private network.")
		return
	}
	ip, err := preferredAddress(body.Network)
	if err != nil {
		fail(w, 400, "Check that both devices have joined the selected Wi-Fi or private network, then try again.")
		return
	}
	origin, pin, err := o.bindLinks(ip, true)
	if err != nil {
		fail(w, 503, "Allow local network access for Agency, then try again.")
		return
	}
	inv, until := o.issueLink(requestDevice(r.Context()), body.Name, origin, pin)
	b, _ := json.Marshal(inv)
	answer := payload{"link": "agency://connect#" + base64.RawURLEncoding.EncodeToString(b), "expires": until.UTC().Format(time.RFC3339)}
	// Only an explicitly configured, browser-trusted HTTPS origin may receive
	// a web invitation. Never build a bearer link out of an incoming Host header.
	if u, e := url.Parse(os.Getenv("AGENCY_PUBLIC_URL")); e == nil && u.Scheme == "https" && u.Host != "" && u.User == nil && (u.Path == "" || u.Path == "/") && u.RawQuery == "" && u.Fragment == "" && secureOrigin(r) && strings.EqualFold(r.Host, u.Host) {
		answer["webLink"] = "https://" + u.Host + "/#pair=" + inv.Ticket
	}
	jsonOut(w, 200, answer)
}
func (o *Office) redeem(ticket string) (Device, string, error) {
	if len(ticket) != 43 {
		return Device{}, "", denied
	}
	id := digest([]byte(ticket))
	o.links.mu.Lock()
	entry, ok := o.links.pending[id]
	delete(o.links.pending, id)
	o.links.mu.Unlock()
	if !ok || time.Now().After(entry.until) {
		return Device{}, "", denied
	}
	issuer, ok := o.access(entry.issuer)
	if !ok || !issuer.Owner {
		return Device{}, "", denied
	}
	r, err := o.Action(context.Background(), issuer, Action{Action: "pair", Owner: true, Name: entry.name}, "")
	if err != nil {
		return Device{}, "", err
	}
	dev, ok := o.access(r.ID)
	if !ok {
		return Device{}, "", denied
	}
	return dev, r.Token, nil
}
func (o *Office) claimInvite(w http.ResponseWriter, r *http.Request) {
	if !secureOrigin(r) {
		fail(w, 403, "A secure connection is required.")
		return
	}
	var body struct {
		Ticket string `json:"ticket"`
	}
	if decodeBody(w, r, &body) != nil || len(body.Ticket) != 43 || subtle.ConstantTimeCompare([]byte(body.Ticket), []byte(bearer(r))) != 1 {
		fail(w, 401, "Invalid or expired invitation.")
		return
	}
	_, key, err := o.redeem(body.Ticket)
	if err != nil {
		fail(w, 401, "This invitation has expired or was already used.")
		return
	}
	jsonOut(w, 200, payload{"token": key})
}
