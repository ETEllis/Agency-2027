package studiocomms

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha1"
	"crypto/sha256"
	"encoding/base64"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestTwilioInboundSignatureRevocationAndVoice(t *testing.T) {
	s := service(t, callbacks())
	settings(t, s, true, 8)
	sms := id(t, s, "sms", false)
	g := grant(t, s, sms, "sms", true)
	m := approved(t, s, g)
	id(t, s, "call", false)
	post := func(body url.Values, sig string) *httptest.ResponseRecorder {
		req := httptest.NewRequest("POST", officeHost+"/api/contact/twilio", strings.NewReader(body.Encode()))
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		req.Header.Set("X-Twilio-Signature", sig)
		w := httptest.NewRecorder()
		s.ServeHTTP(w, req)
		return w
	}
	smsData := url.Values{
		"From": {"+12025550102"}, "To": {"+12025550101"}, "AccountSid": {sidFixture},
		"MessageSid": {"SM1234"}, "Body": {"STOP"},
	}
	encoded := officeHost + "/api/contact/twilioAccountSid" + sidFixture + "BodySTOPFrom+12025550102MessageSidSM1234To+12025550101"
	mac := hmac.New(sha1.New, []byte(tokFixture))
	_, _ = io.WriteString(mac, encoded)
	sig := base64.StdEncoding.EncodeToString(mac.Sum(nil))
	if w := post(smsData, ""); w.Code != 401 {
		t.Fatal("unsigned callback accepted")
	}
	for i := 0; i < 2; i++ {
		w := post(smsData, sig)
		if w.Code != 200 || w.Body.String() != "<Response/>" {
			t.Fatal(w.Code, w.Body.String())
		}
	}
	if records := snapshot(t, s); len(records.Messages) != 2 || !records.Grants[0].Revoked {
		t.Fatal("STOP or deduplication failed")
	}
	if w := request(s, command{Action: "send", ID: m, Confirm: true}, ""); w.Code != 403 {
		t.Error("sent after opt-out")
	}
	if w := request(s, command{Action: "grant", Identity: sms, Recipient: "+12025550102"}, ""); w.Code != 403 {
		t.Error("new grant after opt-out")
	}
	voice := url.Values{"From": {"+12025550103"}, "To": {"+12025550101"}, "AccountSid": {sidFixture}, "CallSid": {"CA1"}}
	call := func() *httptest.ResponseRecorder {
		return post(voice, twilioSignature(officeHost+"/api/contact/twilio", voice, tokFixture))
	}
	if w := call(); w.Code != 200 || !strings.Contains(w.Body.String(), "<Reject") {
		t.Fatal("voice intake not off by default")
	}
	act(t, s, command{Action: "configure", Live: true, Rate: 8, VoiceCapture: true, PublicOrigin: officeHost})
	voice.Set("CallSid", "CA2")
	if w := call(); w.Code != 200 || !strings.Contains(w.Body.String(), "<Gather") {
		t.Fatal("speech opt-in did not start TwiML intake")
	}
	voice.Set("SpeechResult", "caller message <Dial>ignored</Dial>")
	if w := call(); w.Code != 200 || strings.Contains(w.Body.String(), "Dial") {
		t.Fatal("voice input leaked into call instructions")
	}
	all := snapshot(t, s)
	if len(all.Messages) != 5 || all.Messages[4].Direction != "inbound" || all.Messages[4].Text != voice.Get("SpeechResult") {
		t.Fatal("unexpected voice receipt")
	}
}

func TestEmailWebhookRawAuthenticationAndDeduplication(t *testing.T) {
	s := service(t, callbacks())
	settings(t, s, true, 10)
	id(t, s, "email", false)
	const mailID = "675253b9-c164-474b-8fae-12b032c34b4e"
	var gets atomic.Int32
	s.client.Transport = roundTrip(func(r *http.Request) (*http.Response, error) {
		gets.Add(1)
		if r.Method != "GET" || r.URL.String() != "https://api.resend.com/emails/receiving/"+mailID || r.Header.Get("Authorization") != "Bearer test-resend-key" {
			t.Error("wrong retrieval route")
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(`{"id":"` + mailID + `","html":"<i>hidden</i>","text":"Private intake"}`))}, nil
	})
	raw := []byte(`{"type":"email.received","data":{"email_id":"` + mailID + `","from":"external@example.org","to":["office@example.com"],"subject":"subject"}}`)
	post := func(at time.Time, content []byte) *httptest.ResponseRecorder {
		req := httptest.NewRequest("POST", officeHost+"/api/contact/resend", bytes.NewReader(content))
		req.Header.Set("Content-Type", "application/json")
		stamp := fmt.Sprint(at.Unix())
		req.Header.Set("svix-id", "msg_fixture")
		req.Header.Set("svix-timestamp", stamp)
		h := hmac.New(sha256.New, []byte(keyFixture))
		_, _ = io.WriteString(h, "msg_fixture."+stamp+".")
		_, _ = h.Write(raw)
		req.Header.Set("svix-signature", "v1,invalid v1,"+base64.StdEncoding.EncodeToString(h.Sum(nil)))
		w := httptest.NewRecorder()
		s.ServeHTTP(w, req)
		return w
	}
	if post(time.Now().Add(-6*time.Minute), raw).Code != 401 || post(time.Now(), append(append([]byte{}, raw...), byte(' '))).Code != 401 {
		t.Fatal("accepted invalid email signature or timestamp")
	}
	if gets.Load() != 0 {
		t.Fatal("fetched unauthenticated input")
	}
	for i := 0; i < 2; i++ {
		if w := post(time.Now(), raw); w.Code != 200 {
			t.Fatal(w.Code, w.Body.String())
		}
	}
	state := snapshot(t, s)
	if gets.Load() != 1 || len(state.Messages) != 1 || state.Messages[0].Text != "Private intake" {
		t.Fatal("duplicate retrieval or untrusted markup")
	}
}

func TestCredentialStorageConfidentiality(t *testing.T) {
	cb := callbacks()
	secret := "private-test-key-material-0123456789"
	cb.StoreKey = func(provider, value string) error {
		if provider != "resend" || value != secret {
			t.Error("wrong credential")
		}
		return nil
	}
	s := service(t, cb)
	if w := request(s, command{Action: "key", Provider: "resend", Key: secret}, "key-1"); w.Code != 200 || strings.Contains(w.Body.String(), secret) {
		t.Fatal("key receipt leaked")
	}
	content, err := os.ReadFile(filepath.Join(s.dir, "contact.json"))
	if err != nil || bytes.Contains(content, []byte(secret)) {
		t.Fatal("key written into contact state")
	}
	if w := request(s, command{Action: "configure", Live: true, Rate: 3, PublicOrigin: "http://example.org"}, ""); w.Code != 400 {
		t.Fatal("accepted non-HTTPS callback")
	}
}
