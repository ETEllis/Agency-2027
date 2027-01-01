package studio

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

func TestSetupDeviceCodeProtocol(t *testing.T) {
	ok := `{"id":1,"result":{}}
{"id":2,"result":{"type":"chatgptDeviceCode","verificationUrl":"https://auth.openai.com/codex/device","loginId":"trial","userCode":"TEST-0000"}}
{"method":"account/login/completed","params":{"loginId":"another","success":false}}
{"method":"account/login/completed","params":{"loginId":"trial","success":true}}
`
	var output bytes.Buffer
	n := 0
	if err := loginProtocol(&output, strings.NewReader(ok), func(address, code string) {
		n++
		if !safeLoginURL(address) || code != "TEST-0000" {
			t.Fatal("wrong code")
		}
	}); err != nil || n != 1 {
		t.Fatal(err)
	}
	if !strings.Contains(output.String(), "chatgptDeviceCode") || strings.Contains(output.String(), "TEST-0000") {
		t.Fatal("unexpected account payload")
	}
	for _, value := range []string{"http://auth.openai.com/codex/device", "https://auth.openai.com.example.org/codex/device", "https://auth.openai.com/codex/device?token=unsafe", "https://user@auth.openai.com/codex/device", "https://auth.openai.com/codex/other"} {
		wire := strings.Replace(ok, "https://auth.openai.com/codex/device", value, 1)
		if loginProtocol(io.Discard, strings.NewReader(wire), func(string, string) { t.Fatal("offered invalid auth link") }) == nil {
			t.Fatal(value)
		}
	}
}

func TestSetupCatalogEffortsAndPayloads(t *testing.T) {
	var count int
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		count++
		switch r.URL.Path {
		case "/api/tags":
			io.WriteString(w, `{"models":[{"name":"private:4b"},{"name":"hidden:cloud"}]}`)
		case "/api/show":
			io.WriteString(w, `{"thinking":{"values":[false,true],"default":false},"serving_context_length":32768}`)
		case "/models":
			io.WriteString(w, `{"data":[{"id":"custom","supported_reasoning_levels":["low","high","ultra","strange","low"]},{"id":"standard"}]}`)
		default:
			t.Errorf("unexpected inference during discovery %s", r.URL.Path)
			w.WriteHeader(400)
		}
	}))
	defer srv.Close()
	p := Profile{Provider: "ollama", BaseURL: srv.URL, Local: true, Model: "private:4b"}
	found, err := catalog(context.Background(), p, "", "")
	if err != nil || len(found) != 1 || !slices.Equal(found[0].Efforts, []string{"none", "high"}) || found[0].Context != 32768 || found[0].Default != "none" {
		t.Fatal(found, err)
	}
	p.Provider = "compatible"
	found, err = catalog(context.Background(), p, "", "")
	if err != nil || len(found) != 2 || !slices.Equal(found[0].Efforts, []string{"low", "high", "ultra"}) || len(found[1].Efforts) != 0 || count != 3 {
		t.Fatal(found, err)
	}
	for provider, key := range map[string]string{"anthropic": "output_config", "gemini": "generationConfig", "ollama": "think", "responses": "reasoning", "openai": "reasoning_effort", "compatible": "reasoning_effort"} {
		adapter := streamAdapter{p: Profile{Provider: provider, Model: "sample", EffectiveEffort: "high"}}
		_, payload := adapter.body("A", "B")
		if _, ok := payload[key]; !ok {
			t.Fatal(provider, key)
		}
	}
}

func TestSetupInviteUsesFreshRevocableIdentity(t *testing.T) {
	o := office(t)
	handler := o.Handler(nil)
	origin, pin, err := o.bindLinks(net.IPv4(127, 0, 0, 1), true)
	if err != nil {
		t.Fatal(err)
	}
	cert := o.links.server.TLSConfig.Certificates[0].Certificate[0]
	leaf, err := x509.ParseCertificate(cert)
	if err != nil || digest(cert) != pin {
		t.Fatal("missing fingerprint")
	}
	roots := x509.NewCertPool()
	roots.AddCert(leaf)
	tr := &http.Transport{TLSClientConfig: &tls.Config{MinVersion: tls.VersionTLS12, RootCAs: roots}}
	client := &http.Client{Transport: tr, Timeout: 4 * time.Second}
	defer tr.CloseIdleConnections()
	link, _ := o.issueLink(ownerDevice, "Office tablet", origin, pin)
	body, _ := json.Marshal(payload{"ticket": link.Ticket})
	call := func() (int, string) {
		r, _ := http.NewRequest("POST", origin+"/api/setup/claim", bytes.NewReader(body))
		r.Header.Set("Authorization", "Bearer "+link.Ticket)
		r.Header.Set("Content-Type", "application/json")
		result, err := client.Do(r)
		if err != nil {
			t.Error(err)
			return 0, ""
		}
		defer result.Body.Close()
		var reply struct{ Token string }
		_ = json.NewDecoder(result.Body).Decode(&reply)
		return result.StatusCode, reply.Token
	}
	// A ticket cannot act as a device or be sent to a cleartext endpoint.
	if _, ok := o.authorize(link.Ticket, false); ok {
		t.Fatal("ticket already authorized")
	}
	r := httptest.NewRequest("POST", "http://127.0.0.1/api/setup/claim", bytes.NewReader(body))
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("Authorization", "Bearer "+link.Ticket)
	w := httptest.NewRecorder()
	handler.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatal("cleartext claim permitted")
	}
	var group sync.WaitGroup
	results := make(chan string, 2)
	for i := 0; i < 2; i++ {
		group.Add(1)
		go func() {
			defer group.Done()
			status, k := call()
			if status == 200 {
				results <- k
			} else if status != 401 {
				t.Errorf("claim %d", status)
			}
		}()
	}
	group.Wait()
	close(results)
	if len(results) != 1 {
		t.Fatal("invitation redeemed more or less than once")
	}
	key := <-results
	dev, ok := o.authorize(key, false)
	if !ok || !dev.Owner || dev.ID == ownerDevice.ID || key == link.Ticket {
		t.Fatal("expected distinct owner")
	}
	act(t, o, Action{Action: "revoke", ID: dev.ID})
	if _, ok := o.authorize(key, false); ok {
		t.Fatal("revocation failed")
	}
	// The external browser endpoint cannot turn a ticket into an unpinned new identity.
	old, _ := o.issueLink(ownerDevice, "Older", origin, pin)
	now, _ := o.issueLink(ownerDevice, "Latest", origin, pin)
	if _, _, e := o.redeem(old.Ticket); e == nil {
		t.Fatal("superseded link")
	}
	o.links.mu.Lock()
	k := digest([]byte(now.Ticket))
	item := o.links.pending[k]
	item.until = time.Now().Add(-time.Second)
	o.links.pending[k] = item
	o.links.mu.Unlock()
	if _, _, e := o.redeem(now.Ticket); e == nil {
		t.Fatal("expired link")
	}
}

func TestSetupDefaultFollowsOfficeAndRespectsPolicy(t *testing.T) {
	o := office(t)
	act(t, o, Action{Action: "profile", Profile: &Profile{ID: "remote", Provider: "responses", Model: "sample"}})
	no := false
	yes := true
	act(t, o, Action{Action: "localOnly", Enabled: &no})
	if _, err := o.Action(context.Background(), ownerDevice, Action{Action: "defaultModel", Model: "remote"}, ""); err == nil {
		t.Fatal("default without connection")
	}
	if e := o.change(func(tx *txn) error { tx.profile("remote").Ready = true; return nil }); e != nil {
		t.Fatal(e)
	}
	act(t, o, Action{Action: "defaultModel", Model: "remote"})
	d := act(t, o, Action{Action: "pair", Owner: true, Name: "Second device"})
	guest := act(t, o, Action{Action: "pair", Name: "Guest"})
	device, _ := o.access(d.ID)
	limited, _ := o.access(guest.ID)
	if o.Snapshot(device).DefaultModel != "remote" || o.Snapshot(limited).DefaultModel != "" {
		t.Fatal("default leaked or lost")
	}
	if _, err := o.Action(context.Background(), limited, Action{Action: "defaultModel", Model: "remote"}, ""); err == nil {
		t.Fatal("guest set default")
	}
	act(t, o, Action{Action: "localOnly", Enabled: &yes})
	if o.Snapshot(device).DefaultModel != "" {
		t.Fatal("hosted default survived new policy")
	}
}

func TestDeviceProviderStorePersistsWithoutPlaintext(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "mobile")
	key := base64.StdEncoding.EncodeToString(bytes.Repeat([]byte{1}, 32))
	o, err := OpenDevice(dir, key)
	if err != nil {
		t.Fatal(err)
	}
	example := "fixture-credential-for-checking-storage"
	if err = o.saveKey("speech.fish", example); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(o.vault.path("speech.fish"))
	if err != nil || bytes.Contains(b, []byte(example)) {
		t.Fatal("storage failure")
	}
	if err = o.Close(); err != nil {
		t.Fatal(err)
	}
	o, err = OpenDevice(dir, key)
	if err != nil {
		t.Fatal(err)
	}
	defer o.Close()
	if o.secret("speech.fish") != example {
		t.Fatal("key not restored")
	}
	if err = o.saveKey("speech.fish", ""); err != nil || o.secret("speech.fish") != "" {
		t.Fatal("remove key")
	}
}

func TestBrowserBootstrapHonorsRevocation(t *testing.T) {
	o := office(t)
	identity := act(t, o, Action{Action: "pair", Owner: true, Name: "Owner device"})
	code := o.bootstrapFor(identity.ID)
	act(t, o, Action{Action: "revoke", ID: identity.ID})
	if _, ok := o.authorize(code, true); ok {
		t.Fatal("bootstrap outlived authority")
	}
}

func TestCatalogDefaultMatchesLocalToggle(t *testing.T) {
	o := office(t)
	p, err := normalizeProfile(Profile{ID: "reasoner", Provider: "ollama", Model: "example", Effort: "auto"})
	if err != nil {
		t.Fatal(err)
	}
	o.catalogs.Store(choiceKey(p), modelChoice{ID: p.Model, Source: "model", Efforts: []string{"none", "high"}, Default: "high"})
	act(t, o, Action{Action: "profile", Profile: &p})
	saved := *o.d.profile("reasoner")
	a := streamAdapter{p: saved}
	_, body := a.body("", "")
	if saved.EffectiveEffort != "high" || body["think"] != true {
		t.Fatal("toggle default ignored")
	}
	fallback, _ := providerHint("anthropic", "claude-sonnet-4-6")
	if !slices.Contains(fallback, "max") || slices.Contains(fallback, "xhigh") {
		t.Fatal("reported wrong reasoning choices")
	}
}
