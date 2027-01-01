package studiocomms

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/mail"
	"net/url"
	"regexp"
	"slices"
	"strings"
	"unicode/utf8"

	"github.com/google/uuid"
)

type command struct {
	Action, ID, Name, Room, Actor, Channel, Address, Identity string
	Grant, Recipient, Subject, Text, ReplyTo, From            string
	Provider, Key, PublicOrigin                               string
	Live, VoiceCapture, Shared, Durable, Confirm              bool
	Approve                                                   *bool
	Rate                                                      int
}

type problem struct {
	code    int
	message string
}

func (p problem) Error() string         { return p.message }
func reject(code int, msg string) error { return problem{code, msg} }
func sendError(w http.ResponseWriter, err error) {
	var p problem
	if errors.As(err, &p) {
		fail(w, p.code, p.message)
		return
	}
	fail(w, 500, "contact operation failed")
}

var phone = regexp.MustCompile(`^\+[1-9][0-9]{7,14}$`)
var sid = regexp.MustCompile(`^AC[a-fA-F0-9]{32}$`)
var requestID = regexp.MustCompile(`^[A-Za-z0-9._:-]{1,160}$`)

func normalize(channel, raw string, incoming bool) (string, error) {
	raw = strings.TrimSpace(raw)
	if strings.ContainsAny(raw, "\r\n\x00") || len(raw) > 512 {
		return "", reject(400, "invalid address")
	}
	switch channel {
	case "email":
		addr, err := mail.ParseAddress(raw)
		if err != nil || len(addr.Address) > 254 || (!incoming && addr.Address != raw) {
			return "", reject(400, "use a single email address")
		}
		local, domain, ok := strings.Cut(addr.Address, "@")
		if !ok || !strings.Contains(domain, ".") || strings.ContainsAny(local+domain, "<>,;\t '") {
			return "", reject(400, "invalid email address")
		}
		return local + "@" + strings.ToLower(domain), nil
	case "sms", "call":
		if phone.MatchString(raw) {
			return raw, nil
		}
		return "", reject(400, "provide one phone number in international +E.164 format")
	}
	return "", reject(400, "unknown contact channel")
}

func validOrigin(raw string) bool {
	if raw == "" {
		return true
	}
	u, err := url.Parse(raw)
	return err == nil && u.Scheme == "https" && u.User == nil && u.Hostname() != "" && u.RawQuery == "" && u.Path == "" && u.Fragment == "" && u.Port() == "" && !u.ForceQuery && u.Host == u.Hostname() && raw == "https://"+u.Host
}

func verifyText(channel, subject, text string) error {
	if strings.ContainsAny(subject, "\r\n\x00") || len(subject) > 300 || strings.ContainsRune(text, 0) || strings.TrimSpace(text) == "" || !utf8.ValidString(text) {
		return reject(400, "invalid message or subject")
	}
	if len(text) > 64<<10 || channel == "sms" && utf8.RuneCountInString(text) > 1600 || channel == "call" && len(text) > 600 {
		return reject(400, "shorten the message for this channel")
	}
	return nil
}

func (s *Service) action(w http.ResponseWriter, r *http.Request) {
	var a command
	if !jsonIn(w, r, &a) {
		return
	}
	key := r.Header.Get("Idempotency-Key")
	if len(key) > 200 {
		fail(w, 400, "idempotency key too long")
		return
	}
	if key != "" {
		key = digest(key)
	}
	response, err := s.apply(r.Context(), a, key)
	if err != nil {
		sendError(w, err)
		return
	}
	success(w, response)
}

func (s *Service) apply(ctx context.Context, a command, key string) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var fingerprint string
	if key != "" && a.Action != "key" {
		if a.Key != "" {
			return "", reject(400, "unexpected key")
		}
		commandData, err := json.Marshal(a)
		if err != nil {
			return "", err
		}
		fingerprint = digest(string(commandData))
		if receipt, ok := s.store.Receipts[key]; ok {
			if receipt.Digest != fingerprint {
				return "", reject(409, "idempotency key belongs to a different operation")
			}
			if a.Action == "send" {
				m := s.store.message(receipt.ID)
				if m == nil || m.Status != "accepted" && m.Status != "sandbox" {
					return "", reject(409, "delivery already attempted. Check its receipt before taking further action")
				}
			}
			return receipt.ID, nil
		}
	}
	d := s.store.clone()
	var id string
	var event Event
	switch a.Action {
	case "key":
		if !slices.Contains(providers, a.Provider) || len(a.Key) > 8192 || strings.ContainsAny(a.Key, "\r\n\x00") {
			return "", reject(400, "unsupported credential")
		}
		value := strings.TrimSpace(a.Key)
		if value == "" && !a.Confirm {
			return "", reject(400, "a blank credential requires explicit deletion confirmation")
		}
		if value != "" {
			if a.Provider == "twilioSid" && !sid.MatchString(value) {
				return "", reject(400, "use a valid Twilio account SID")
			}
			if a.Provider == "inbound" && len(value) < 32 {
				return "", reject(400, "use a random inbound token of at least 32 characters")
			}
		}
		if s.cb.StoreKey == nil || s.cb.StoreKey(a.Provider, value) != nil {
			return "", reject(503, "credential store unavailable")
		}
		id = a.Provider
		event = d.note(Message{}, "credential", "The owner updated a delivery credential.")
	case "configure":
		a.PublicOrigin = strings.TrimSuffix(strings.TrimSpace(a.PublicOrigin), "/")
		if !validOrigin(a.PublicOrigin) || a.Rate < 1 || a.Rate > 60 {
			return "", reject(400, "use a public HTTPS origin without a path or port and a rate from 1 to 60")
		}
		if a.Live && s.local() {
			return "", reject(403, "live communication requires the owner to disable local-only policy")
		}
		if a.VoiceCapture && (a.PublicOrigin == "" || !a.Live) {
			return "", reject(400, "speech intake requires a public HTTPS origin")
		}
		d.Live = a.Live
		d.PublicOrigin = a.PublicOrigin
		d.Rate = a.Rate
		d.VoiceCapture = a.VoiceCapture
		id = "configuration"
		label := "Sandbox delivery enabled."
		if a.Live {
			label = "Owner enabled live delivery. Each message still needs separate approval."
		}
		event = d.note(Message{}, "policy", label)
	case "identity":
		name := strings.TrimSpace(a.Name)
		if name == "" || len(name) > 128 || strings.ContainsAny(name, "\r\n\x00") {
			return "", reject(400, "name this identity")
		}
		if !s.allowed(ctx, a.Room, a.Actor) {
			return "", reject(403, "choose an actor in the selected room")
		}
		address, err := normalize(a.Channel, a.Address, false)
		if err != nil {
			return "", err
		}
		if d.address(a.Channel, address) != nil {
			return "", reject(409, "this channel and address already have an owner")
		}
		i := Identity{ID: uuid.NewString(), Name: name, Room: a.Room, Actor: a.Actor, Address: address, Channel: a.Channel, Shared: a.Shared}
		d.Identities = append(d.Identities, i)
		id = i.ID
		event = d.note(Message{Room: i.Room, Actor: i.Actor, Channel: i.Channel}, "identity", "The owner assigned a communication identity.")
	case "grant":
		i := d.identity(a.Identity)
		if i == nil {
			return "", reject(404, "unknown communication identity")
		}
		if a.Actor == "" {
			a.Actor = i.Actor
		}
		if (!i.Shared && a.Actor != i.Actor) || !s.allowed(ctx, i.Room, a.Actor) {
			return "", reject(403, "the actor cannot use this identity")
		}
		recipient, err := normalize(i.Channel, a.Recipient, false)
		if err != nil {
			return "", err
		}
		if d.Blocked[i.ID+"|"+recipient] {
			return "", reject(403, "this recipient opted out")
		}
		if d.Live && s.local() {
			return "", reject(403, "live communication disabled")
		}
		g := Grant{ID: uuid.NewString(), Identity: i.ID, Actor: a.Actor, Recipient: recipient, Remaining: 1, Sandbox: !d.Live}
		if a.Durable {
			g.Remaining = -1
		}
		d.Grants = append(d.Grants, g)
		id = g.ID
		event = d.note(Message{Room: i.Room, Actor: g.Actor, Channel: i.Channel}, "grant", "The owner granted access to one named recipient.")
	case "revoke":
		g := d.grant(a.ID)
		if g == nil {
			return "", reject(404, "unknown delivery grant")
		}
		i := d.identity(g.Identity)
		if i == nil {
			return "", reject(404, "unknown communication identity")
		}
		g.Revoked = true
		id = g.ID
		event = d.note(Message{Room: i.Room, Actor: g.Actor, Channel: i.Channel}, "revoke", "The owner revoked a delivery grant.")
	case "draft":
		i, g, err := s.route(ctx, &d, a.Grant)
		if err != nil {
			return "", err
		}
		if i.Channel == "email" && !g.Sandbox && strings.TrimSpace(a.Subject) == "" {
			return "", reject(400, "a live email requires a subject")
		}
		if err := verifyText(i.Channel, a.Subject, a.Text); err != nil {
			return "", err
		}
		if a.ReplyTo != "" {
			incoming := d.message(a.ReplyTo)
			if incoming == nil || incoming.Direction != "inbound" || incoming.Identity != i.ID || incoming.From != g.Recipient || incoming.Sandbox != g.Sandbox {
				return "", reject(403, "reply recipient or delivery mode does not match the received message")
			}
		}
		m := Message{ID: uuid.NewString(), Grant: g.ID, Identity: i.ID, Room: i.Room, Actor: g.Actor, Channel: i.Channel, Direction: "outbound", From: i.Address, To: g.Recipient, Subject: a.Subject, Text: a.Text, ReplyTo: a.ReplyTo, Status: "pending", Created: now(), Sandbox: g.Sandbox}
		d.Messages = append(d.Messages, m)
		id = m.ID
		event = d.note(m, "draft", "A private communication draft needs owner review.")
	case "decide":
		m := d.message(a.ID)
		if m == nil || m.Direction != "outbound" || m.Status != "pending" || a.Approve == nil {
			return "", reject(409, "choose a pending message and explicit decision")
		}
		if *a.Approve {
			if _, _, err := s.route(ctx, &d, m.Grant); err != nil {
				return "", err
			}
			m.Status = "approved"
		} else {
			m.Status = "denied"
		}
		id = m.ID
		event = d.note(*m, m.Status, "The owner recorded a decision on a communication draft.")
	case "resolve":
		m := d.message(a.ID)
		if m == nil || m.Status != "uncertain" || a.Approve == nil || !a.Confirm {
			return "", reject(409, "confirm an uncertain provider result first")
		}
		if *a.Approve {
			if !requestID.MatchString(a.Text) {
				return "", reject(400, "supply a provider receipt ID")
			}
			m.Status = "accepted"
			m.ProviderID = a.Text
		} else {
			m.Status = "failed"
		}
		id = m.ID
		event = d.note(*m, "resolved", "The owner checked an uncertain provider receipt. No further delivery was attempted.")
	case "send":
		return s.deliver(ctx, &d, a, key, fingerprint)
	case "simulate":
		if d.Live {
			return "", reject(403, "simulated intake requires sandbox mode")
		}
		i := d.identity(a.Identity)
		if i == nil {
			return "", reject(404, "unknown communication identity")
		}
		var err error
		id, event, err = s.accept(ctx, &d, arrival{Channel: i.Channel, From: a.From, To: i.Address, Subject: a.Subject, Text: a.Text, ID: "fixture-" + uuid.NewString()}, true)
		if err != nil {
			return "", err
		}
	default:
		return "", reject(400, "unknown contact action")
	}
	if key != "" && a.Action != "key" {
		d.Receipts[key] = receipt{fingerprint, id}
	}
	if err := s.save(d); err != nil {
		return "", err
	}
	if err := s.record(ctx, event); err != nil {
		return "", reject(503, "contact saved privately but the room alert could not be recorded")
	}
	return id, nil
}

func (s *Service) route(ctx context.Context, d *disk, grantID string) (*Identity, *Grant, error) {
	g := d.grant(grantID)
	if g == nil || g.Revoked || g.Remaining == 0 {
		return nil, nil, reject(403, "delivery grant missing, spent or revoked")
	}
	i := d.identity(g.Identity)
	if i == nil || (!i.Shared && g.Actor != i.Actor) || !s.allowed(ctx, i.Room, g.Actor) || d.Blocked[i.ID+"|"+g.Recipient] {
		return nil, nil, reject(403, "this identity cannot deliver to the selected recipient")
	}
	if g.Sandbox == d.Live {
		return nil, nil, reject(403, "create a grant in the current delivery mode")
	}
	if !g.Sandbox && s.local() {
		return nil, nil, reject(403, "live communication disabled")
	}
	return i, g, nil
}
