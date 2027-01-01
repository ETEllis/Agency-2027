package studiocomms

import (
	"context"
	"crypto/hmac"
	"crypto/sha1" // Twilio's documented default webhook algorithm.
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"mime"
	"net"
	"net/http"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/google/uuid"
)

type arrival struct {
	ID      string `json:"id"`
	Channel string `json:"channel"`
	From    string `json:"from"`
	To      string `json:"to"`
	Subject string `json:"subject"`
	Text    string `json:"text"`
}

func (a arrival) key() string { return digest(a.Channel + "\x00" + a.ID + "\x00" + a.To) }

func (s *Service) accept(ctx context.Context, d *disk, a arrival, sandbox bool) (string, Event, error) {
	var e Event
	if !requestID.MatchString(a.ID) {
		return "", e, reject(400, "invalid event ID")
	}
	to, err := normalize(a.Channel, a.To, true)
	if err != nil {
		return "", e, err
	}
	from, err := normalize(a.Channel, a.From, true)
	if err != nil {
		return "", e, err
	}
	a.To = to
	if saved := d.Inbound[a.key()]; saved != "" {
		return saved, e, nil
	}
	i := d.address(a.Channel, to)
	if i == nil || !s.allowed(ctx, i.Room, i.Actor) {
		return "", e, reject(403, "the selected channel has no active recipient")
	}
	if err := verifyText(a.Channel, a.Subject, a.Text); err != nil {
		return "", e, err
	}
	if !permit(&d.Arrivals, d.Rate) {
		return "", e, reject(429, "inbound rate reached")
	}
	m := Message{ID: uuid.NewString(), Identity: i.ID, Room: i.Room, Actor: i.Actor, Channel: i.Channel,
		Direction: "inbound", From: from, To: to, Text: a.Text, Subject: a.Subject, Created: now(), Status: "received", Sandbox: sandbox, ProviderID: a.ID}
	d.Messages = append(d.Messages, m)
	d.Inbound[a.key()] = m.ID
	// STOP can revoke future access. Neither an incoming START nor any other
	// caller-controlled input can create, restore or extend a grant.
	if !sandbox && a.Channel == "sms" {
		switch strings.ToUpper(strings.TrimSpace(a.Text)) {
		case "STOP", "STOPALL", "UNSUBSCRIBE", "CANCEL", "END", "QUIT", "REVOKE", "OPTOUT":
			d.Blocked[i.ID+"|"+from] = true
			for j := range d.Grants {
				g := &d.Grants[j]
				if g.Identity == i.ID && g.Recipient == from {
					g.Revoked = true
				}
			}
		}
	}
	note := "Untrusted inbound communication awaits private owner review."
	if sandbox {
		note = "Simulated inbound communication awaits private owner review."
	}
	e = d.note(m, "received", note)
	return m.ID, e, nil
}

func (s *Service) receive(ctx context.Context, a arrival) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.local() || !s.store.Live {
		return "", reject(403, "external intake disabled")
	}
	d := s.store.clone()
	id, e, err := s.accept(ctx, &d, a, false)
	if err != nil || e.ID == "" {
		return id, err
	}
	if err := s.save(d); err != nil {
		return "", err
	}
	if err := s.record(ctx, e); err != nil {
		return "", reject(503, "message stored but notification unavailable")
	}
	return id, nil
}

// Allow direct TLS and a same-host TLS proxy only. The public origin comes
// from owner settings, never from a spoofable forwarded-host header.
func (s *Service) origin(r *http.Request) (string, bool, error) {
	s.mu.Lock()
	live, origin, voice := s.store.Live, s.store.PublicOrigin, s.store.VoiceCapture
	s.mu.Unlock()
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	protected := r.TLS != nil || (net.ParseIP(host).IsLoopback() && r.Header.Get("X-Forwarded-Proto") == "https")
	if !protected || s.local() || !live || origin == "" || !strings.EqualFold(origin, "https://"+r.Host) || r.URL.RawQuery != "" {
		return "", false, reject(403, "external intake disabled")
	}
	return origin, voice, nil
}

func (s *Service) relay(w http.ResponseWriter, r *http.Request) {
	if _, _, err := s.origin(r); err != nil {
		sendError(w, err)
		return
	}
	secret := s.key("inbound")
	auth, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
	if !ok || len(secret) < 32 || !hmac.Equal([]byte(auth), []byte(secret)) {
		fail(w, 401, "invalid inbound credential")
		return
	}
	var a arrival
	if !jsonIn(w, r, &a) {
		return
	}
	if len(a.ID) > 145 || !requestID.MatchString(a.ID) {
		fail(w, 400, "invalid inbound event ID")
		return
	}
	a.ID = "relay:" + a.ID
	if _, err := s.receive(r.Context(), a); err != nil {
		sendError(w, err)
		return
	}
	write(w, 200, map[string]bool{"received": true})
}

func bodyBytes(w http.ResponseWriter, r *http.Request, expected string) ([]byte, error) {
	media, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if media != expected {
		return nil, reject(415, "unsupported webhook format")
	}
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 128<<10))
	if err != nil {
		return nil, reject(413, "webhook too large")
	}
	return body, nil
}

func twilioSignature(originPath string, values url.Values, token string) string {
	mac := hmac.New(sha1.New, []byte(token))
	_, _ = io.WriteString(mac, originPath)
	names := make([]string, 0, len(values))
	for name := range values {
		names = append(names, name)
	}
	slices.Sort(names)
	for _, name := range names {
		_, _ = io.WriteString(mac, name)
		_, _ = io.WriteString(mac, values.Get(name))
	}
	return base64.StdEncoding.EncodeToString(mac.Sum(nil))
}

func (s *Service) twilio(w http.ResponseWriter, r *http.Request) {
	origin, capture, err := s.origin(r)
	if err != nil {
		sendError(w, err)
		return
	}
	body, err := bodyBytes(w, r, "application/x-www-form-urlencoded")
	if err != nil {
		sendError(w, err)
		return
	}
	values, err := url.ParseQuery(string(body))
	if err != nil {
		fail(w, 400, "invalid form body")
		return
	}
	for _, v := range values {
		if len(v) != 1 {
			fail(w, 400, "ambiguous form body")
			return
		}
	}
	token, account := s.key("twilio"), s.key("twilioSid")
	expected := twilioSignature(origin+"/api/contact/twilio", values, token)
	if token == "" || !sid.MatchString(account) || account != values.Get("AccountSid") || !hmac.Equal([]byte(expected), []byte(r.Header.Get("X-Twilio-Signature"))) {
		fail(w, 401, "invalid Twilio signature")
		return
	}
	a := arrival{From: values.Get("From"), To: values.Get("To")}
	reply := "<Response/>"
	switch {
	case values.Get("MessageSid") != "":
		a.ID = "twilio:" + values.Get("MessageSid")
		a.Text = values.Get("Body")
		a.Channel = "sms"
		if strings.EqualFold(values.Get("OptOutType"), "STOP") {
			a.Text = "STOP"
		}
		if a.Text == "" {
			a.Text = "[Message has no text. Media was not downloaded.]"
		}
	case values.Get("CallSid") != "":
		a.ID = "twilio:" + values.Get("CallSid")
		a.Channel = "call"
		a.Text = values.Get("SpeechResult")
		reply = "<Response><Hangup/></Response>"
		if a.Text == "" {
			a.ID += ":ring"
			a.Text = "[Incoming call. No speech was captured.]"
			reply = `<Response><Reject reason="rejected"/></Response>`
			if capture {
				// Only the owner can enable hosted speech intake. Content from the
				// caller is never used to create the response instructions.
				var action strings.Builder
				_ = xml.EscapeText(&action, []byte(origin+"/api/contact/twilio"))
				reply = `<Response><Gather input="speech" action="` + action.String() + `" method="POST" speechTimeout="auto"><Say>Your message will be transcribed by Twilio for the office. To leave a message, speak after this notice. Otherwise, please hang up.</Say></Gather><Hangup/></Response>`
			}
		} else if !capture {
			fail(w, 403, "hosted speech intake disabled")
			return
		}
	default:
		fail(w, 400, "unsupported Twilio event")
		return
	}
	if _, err = s.receive(r.Context(), a); err != nil {
		sendError(w, err)
		return
	}
	w.Header().Set("Content-Type", "application/xml")
	_, _ = io.WriteString(w, reply)
}

func verifySvix(headers http.Header, body []byte, secret string, at time.Time) bool {
	encoded, ok := strings.CutPrefix(secret, "whsec_")
	if !ok {
		return false
	}
	key, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || len(key) < 16 {
		return false
	}
	id, stamp := headers.Get("svix-id"), headers.Get("svix-timestamp")
	n, err := strconv.ParseInt(stamp, 10, 64)
	if !requestID.MatchString(id) || err != nil || n < at.Unix()-300 || n > at.Unix()+300 {
		return false
	}
	mac := hmac.New(sha256.New, key)
	_, _ = fmt.Fprintf(mac, "%s.%s.", id, stamp)
	_, _ = mac.Write(body)
	expected := mac.Sum(nil)
	for _, chunk := range strings.Fields(headers.Get("svix-signature")) {
		if b64, ok := strings.CutPrefix(chunk, "v1,"); ok {
			provided, err := base64.StdEncoding.DecodeString(b64)
			if err == nil && hmac.Equal(provided, expected) {
				return true
			}
		}
	}
	return false
}

func (s *Service) matchRecipient(recipients []string, id string) (string, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var address string
	for _, raw := range recipients {
		candidate, err := normalize("email", raw, true)
		if err != nil || s.store.address("email", candidate) == nil {
			continue
		}
		if address != "" && address != candidate {
			return "", false, reject(409, "multiple room destinations require manual review")
		}
		address = candidate
	}
	if address == "" {
		return "", false, reject(403, "email recipient unavailable")
	}
	key := arrival{ID: id, To: address, Channel: "email"}.key()
	return address, s.store.Inbound[key] != "", nil
}

func (s *Service) resend(w http.ResponseWriter, r *http.Request) {
	if _, _, err := s.origin(r); err != nil {
		sendError(w, err)
		return
	}
	raw, err := bodyBytes(w, r, "application/json")
	if err != nil {
		sendError(w, err)
		return
	}
	if !verifySvix(r.Header, raw, s.key("resendWebhook"), time.Now()) {
		fail(w, 401, "invalid email webhook signature")
		return
	}
	var event struct {
		Type string `json:"type"`
		Data struct {
			EmailID       string `json:"email_id"`
			From, Subject string
			To            []string
		} `json:"data"`
	}
	if json.Unmarshal(raw, &event) != nil || event.Type != "email.received" {
		fail(w, 400, "expected email.received")
		return
	}
	if _, err := uuid.Parse(event.Data.EmailID); err != nil || len(event.Data.EmailID) != 36 {
		fail(w, 400, "invalid inbound email id")
		return
	}
	a := arrival{Channel: "email", From: event.Data.From, ID: "resend:" + event.Data.EmailID, Subject: event.Data.Subject}
	to, seen, err := s.matchRecipient(event.Data.To, a.ID)
	if err != nil {
		sendError(w, err)
		return
	}
	if !seen {
		a.To = to
		a.Text, err = s.emailBody(r.Context(), event.Data.EmailID)
		if err != nil {
			sendError(w, err)
			return
		}
		if _, err = s.receive(r.Context(), a); err != nil {
			sendError(w, err)
			return
		}
	}
	write(w, 200, map[string]bool{"received": true})
}

func (s *Service) emailBody(ctx context.Context, id string) (string, error) {
	key := s.key("resend")
	if key == "" || s.local() {
		return "", reject(409, "configure email intake")
	}
	req, err := http.NewRequestWithContext(ctx, "GET", "https://api.resend.com/emails/receiving/"+id, nil)
	if err != nil {
		return "", err
	}
	req.Header.Set("Authorization", "Bearer "+key)
	resp, err := s.client.Do(req)
	if err != nil {
		return "", reject(502, "email intake unavailable")
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 {
		return "", reject(502, "cannot fetch received email")
	}
	var msg struct{ ID, Text string }
	if json.NewDecoder(io.LimitReader(resp.Body, 2<<20)).Decode(&msg) != nil || msg.ID != id {
		return "", errors.New("unexpected email response")
	}
	if strings.TrimSpace(msg.Text) == "" {
		return "[No plain text supplied. HTML and attachments were not imported.]", nil
	}
	if len(msg.Text) > 64<<10 {
		return "[Message exceeds the intake limit. Review it through the provider.]", nil
	}
	return msg.Text, nil
}
