package studio

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"slices"
	"strings"
	"testing"
)

func TestEndToEndProviderSelectionAndReasoning(t *testing.T) {
	o := encryptedOffice(t)
	t.Setenv("OPENAI_API_KEY", "ambient-test")
	t.Setenv("ANTHROPIC_API_KEY", "")
	t.Setenv("AGENCY_PROFILE_SAME_KEY", "unbound-test")
	p := Profile{ID: "same", Provider: "responses", BaseURL: endpoints["responses"], Model: "sample"}
	if got := o.modelKey(p); got != "ambient-test" {
		t.Fatal("unbound key took precedence")
	}
	t.Setenv("AGENCY_PROFILE_SAME_PROVIDER", "responses")
	t.Setenv("AGENCY_PROFILE_SAME_BASE_URL", p.BaseURL)
	if got := o.modelKey(p); got != "unbound-test" {
		t.Fatal("explicit binding ignored")
	}
	if err := o.saveKey(profileKey(p), "entered-test"); err != nil {
		t.Fatal(err)
	}
	if o.modelKey(p) != "entered-test" {
		t.Fatal("saved credential was not used")
	}
	p.Provider = "anthropic"
	p.BaseURL = endpoints[p.Provider]
	if o.modelKey(p) != "" {
		t.Fatal("a changed provider inherited a credential")
	}
	svc := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "GET" || r.URL.Path != "/models" {
			t.Error("unrequested generation")
		}
		if r.Header.Get("Authorization") == "Bearer reflect-test" {
			io.WriteString(w, `{"data":[{"id":"model","display_name":"reflect-test"}]}`)
			return
		}
		io.WriteString(w, `{"data":[{"id":"model","context_length":128000,"reasoning_efforts":["off","low","high","max"],"reasoning_default":"low"},{"id":"model-b","reasoning_efforts":["high"],"reasoning_default":"high"}]}`)
	}))
	defer svc.Close()
	provider := Profile{ID: "ref", Provider: "compatible", BaseURL: svc.URL, Local: true, Model: "model", Effort: "off"}
	list, err := catalog(context.Background(), provider, "entered-test", "")
	if err != nil || len(list) != 2 || !slices.Equal(list[0].Efforts, []string{"off", "low", "high", "max"}) || list[0].Default != "low" || list[1].Default != "high" {
		t.Fatal("lost catalog metadata", err)
	}
	if _, err = catalog(context.Background(), provider, "reflect-test", ""); err == nil {
		t.Fatal("reflected key")
	}
	o.rememberCatalog(provider, list)
	act(t, o, Action{Action: "profile", Profile: &provider})
	current, err := o.profileFor("ref")
	if err != nil || current.EffectiveEffort != "off" {
		t.Fatal("lost effort setting")
	}
	adapter := streamAdapter{p: current}
	_, body := adapter.body("test", "test")
	if body["reasoning_effort"] != "off" {
		t.Fatal("wrong provider effort")
	}
	adapter.p.Provider = "responses"
	if err := adapter.parse(strings.NewReader("data: {\"type\":\"response.output_text.delta\",\"delta\":\"partial\"}\n\ndata: [DONE]\n")); err == nil {
		t.Fatal("incomplete response treated as complete")
	}
}
func TestHostIntakeAndFourPreparedTargets(t *testing.T) {
	o := encryptedOffice(t)
	h := o.Handler(nil)
	for _, provider := range []string{"aws", "gcp", "oracle", "vps"} {
		for _, domain := range []string{"", "office.example.com"} {
			arch := "amd64"
			if provider == "oracle" {
				arch = "arm64"
			}
			b, _ := json.Marshal(payload{"provider": provider, "domain": domain, "arch": arch})
			rep := setupRequest(t, o, h, "setup/host", string(b))
			var guide struct {
				Script, ConsoleURL, Cleanup string
				Steps                       []string
			}
			if rep.Code != 200 || json.Unmarshal(rep.Body.Bytes(), &guide) != nil || len(guide.Steps) < 3 || guide.Cleanup == "" || !strings.HasPrefix(guide.ConsoleURL, "https://") {
				t.Fatal(provider, rep.Code)
			}
			for _, required := range []string{"127.0.0.1:7463", "sha256sum --strict --check", "LoadCredential=office.key", "Agency-Linux-" + arch, "/opt/agency-studio/connect", "/api/state"} {
				if !strings.Contains(guide.Script, required) {
					t.Fatal("missing", required)
				}
			}
			if len(guide.Script) > 16384 || strings.Contains(guide.Script, "/Volumes/") || strings.Contains(guide.Script, "0.0.0.0:7463") {
				t.Fatal("invalid launch data", len(guide.Script))
			}
			if domain == "" && strings.Contains(guide.Script, "systemctl enable --now agency-edge") {
				t.Fatal("unexpected public proxy")
			}
			if domain != "" && !strings.Contains(guide.Script, "AGENCY_PUBLIC_URL=https://"+domain) {
				t.Fatal("missing verified domain")
			}
			if bash, err := exec.LookPath("bash"); err == nil {
				cmd := exec.Command(bash, "-n")
				cmd.Stdin = strings.NewReader(guide.Script)
				if out, err := cmd.CombinedOutput(); err != nil {
					t.Fatalf("shell check %s", out)
				}
			}
		}
	}
	for _, v := range []string{"[::1]", "127.0.0.1", "add.user@foo.com", "site.example;true", "-bad.example", "name.example/anything"} {
		b, _ := json.Marshal(payload{"provider": "aws", "arch": "amd64", "domain": v})
		if setupRequest(t, o, h, "setup/host", string(b)).Code != 400 {
			t.Fatal("accepted bad domain")
		}
	}
	for _, a := range []struct {
		name, ip string
		ok       bool
	}{{"utun3", "100.69.1.3", true}, {"wg0", "10.1.1.2", true}, {"en0", "100.79.1.2", false}, {"tun0", "8.8.8.8", false}, {"tailscale0", "100.128.0.1", false}} {
		if _, ok := privateOverlay(a.name, net.ParseIP(a.ip)); ok != a.ok {
			t.Error("unsafe overlay match", a.name)
		}
	}
	t.Setenv("AGENCY_PUBLIC_URL", "https://office.example.com")
	r := setupRequest(t, o, h, "setup/invite", `{"network":"public","name":"Owner phone"}`)
	var v struct{ WebLink string }
	if r.Code != 200 || json.Unmarshal(r.Body.Bytes(), &v) != nil || !strings.HasPrefix(v.WebLink, "https://office.example.com/#pair=") {
		t.Fatal("public link")
	}
	ticket := strings.Split(v.WebLink, "#pair=")[1]
	claim := func() int {
		b, _ := json.Marshal(payload{"ticket": ticket})
		req := httptest.NewRequest("POST", "https://office.example.com/api/setup/claim", bytes.NewReader(b))
		req.Header.Set("Authorization", "Bearer "+ticket)
		req.Header.Set("Content-Type", "application/json")
		wr := httptest.NewRecorder()
		h.ServeHTTP(wr, req)
		return wr.Code
	}
	if claim() != 200 || claim() != 401 {
		t.Error("link is not single-use")
	}
}
func TestVerifiedDownloadResumeAndCorruptFileRecovery(t *testing.T) {
	root := t.TempDir()
	body := []byte("model test data")
	checksum := sha256.Sum256(body)
	p := modelPack{ID: "test", Revision: "fixed", Repo: "AA/BB", Files: []packFile{{Name: "test.gguf", Bytes: int64(len(body)), SHA256: hex.EncodeToString(checksum[:])}}}
	if err := os.MkdirAll(p.dir(root), 0700); err != nil {
		t.Fatal(err)
	}
	part := p.file(root, 0) + ".part"
	if err := os.WriteFile(part, body[:5], 0600); err != nil {
		t.Fatal(err)
	}
	bad := true
	s := starters{client: &http.Client{Transport: chatTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.Host != "huggingface.co" || r.Header.Get("Authorization") != "" {
			t.Error("unexpected release credential")
		}
		if bad {
			if r.Header.Get("Range") != "bytes=5-" {
				t.Error("no resume")
			}
			rep := chatResponse(strings.Repeat("z", len(body)-5))
			rep.StatusCode = 206
			rep.ContentLength = int64(len(body) - 5)
			rep.Header.Set("Content-Range", fmt.Sprintf("bytes 5-%d/%d", len(body)-1, len(body)))
			return rep, nil
		}
		rep := chatResponse(string(body))
		rep.ContentLength = int64(len(body))
		return rep, nil
	})}}
	if err := s.fetchFile(context.Background(), root, p, 0, 0); err == nil || p.present(root) || fileBytes(part) > 0 {
		t.Fatal("corrupt file accepted")
	}
	bad = false
	if err := s.fetchFile(context.Background(), root, p, 0, 0); err != nil || !p.present(root) {
		t.Fatal("verified retry", err)
	}
}
func TestExactWordCountsAndNoUnrelatedRequirements(t *testing.T) {
	for input, want := range map[string]int{"A ten-word invitation": 10, "Write a warm ten word invitation to our sunset picnic": 10, "Use exactly 40 words": 40, "I have 12 words to change": 0, "Write under 15 words": 0, "A 3-5 word title": 0, "In 25 words": 25, "Each post in 8 words": 0, "Write a 20 word poem in 3 words": 0} {
		if got := requestedWords(input); got != want {
			t.Errorf("%q: got %d, want %d", input, got, want)
		}
	}
}
