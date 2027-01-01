package studiocomms

import (
	"bytes"
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// deliver runs with s.mu held. Persist the grant consumption and the unique
// message reservation before issuing any network request. There is no automatic
// re-send path for a lost response.
func (s *Service) deliver(ctx context.Context, d *disk, a command, key, fp string) (string, error) {
	m := d.message(a.ID)
	if m == nil || m.Direction != "outbound" {
		return "", reject(404, "unknown outbound message")
	}
	if !a.Confirm || m.Status != "approved" {
		return "", reject(409, "review and explicitly confirm one approved draft")
	}
	i, g, err := s.route(ctx, d, m.Grant)
	if err != nil {
		return "", err
	}
	if m.Identity != i.ID || m.From != i.Address || m.To != g.Recipient || m.Room != i.Room || m.Actor != g.Actor || m.Sandbox != g.Sandbox || m.Channel != i.Channel {
		return "", reject(409, "the original authorization no longer matches this message")
	}
	if err := verifyText(m.Channel, m.Subject, m.Text); err != nil {
		return "", err
	}
	var req *http.Request
	if !m.Sandbox {
		if s.cb.CanSend == nil || !s.cb.CanSend(ctx, m.Room) {
			return "", reject(409, "delivery remains queued until this host has confirmed ownership")
		}
		req, err = s.deliveryRequest(ctx, *m)
		if err != nil {
			return "", err
		}
	}
	if !permit(&d.Attempts, d.Rate) {
		return "", reject(429, "outbound rate reached. The draft remains approved")
	}
	if g.Remaining > 0 {
		g.Remaining--
	}
	if key != "" {
		d.Receipts[key] = receipt{fp, m.ID}
	}
	if m.Sandbox {
		m.Status = "sandbox"
		e := d.note(*m, "sandbox", "Completed a local sandbox delivery. No external transmission.")
		if err := s.save(*d); err != nil {
			return "", err
		}
		if err := s.record(ctx, e); err != nil {
			return "", reject(503, "sandbox delivery saved, room alert failed")
		}
		return m.ID, nil
	}
	m.Status = "sending"
	d.note(*m, "reserved", "The host reserved one approved communication for delivery.")
	if err := s.save(*d); err != nil {
		return "", err
	}
	original := *m
	// Other work can proceed during the request. Existing reservations and spent
	// grants remain visible to concurrent requests, including provider callbacks.
	result := func() delivery {
		s.mu.Unlock()
		defer s.mu.Lock()
		return s.perform(req, original)
	}()
	next := s.store.clone()
	m = next.message(original.ID)
	if m == nil || m.Status != "sending" {
		return "", reject(409, "unexpected delivery state. Check the provider record")
	}
	m.Status = result.status
	m.ProviderID = result.id
	e := next.note(*m, result.status, result.note)
	if err := s.save(next); err != nil {
		return "", reject(503, "provider receipt could not be saved. Do not retry")
	}
	if err := s.record(ctx, e); err != nil {
		return "", reject(503, "delivery status saved, room alert failed. Do not resend")
	}
	if result.status != "accepted" {
		return "", reject(502, result.note)
	}
	return m.ID, nil
}

func (s *Service) deliveryRequest(ctx context.Context, m Message) (*http.Request, error) {
	if m.Channel == "email" {
		k := s.key("resend")
		if k == "" {
			return nil, reject(409, "configure Resend before delivering email")
		}
		b, err := json.Marshal(map[string]any{"from": m.From, "to": []string{m.To}, "subject": m.Subject, "text": m.Text})
		if err != nil {
			return nil, err
		}
		req, err := http.NewRequestWithContext(ctx, "POST", "https://api.resend.com/emails", bytes.NewReader(b))
		if err != nil {
			return nil, err
		}
		req.Header.Set("Authorization", "Bearer "+k)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Idempotency-Key", "agency/"+m.ID)
		req.GetBody = nil
		return req, nil
	}
	account := s.key("twilioSid")
	key := s.key("twilio")
	if !sid.MatchString(account) || key == "" {
		return nil, reject(409, "configure a Twilio account SID and authentication token")
	}
	form := url.Values{"From": {m.From}, "To": {m.To}}
	target := "Messages"
	switch m.Channel {
	case "sms":
		form.Set("Body", m.Text)
	case "call":
		target = "Calls"
		var b bytes.Buffer
		b.WriteString("<Response><Say>This is a synthetic voice message. ")
		if err := xml.EscapeText(&b, []byte(m.Text)); err != nil {
			return nil, err
		}
		b.WriteString("</Say><Hangup/></Response>")
		form.Set("Twiml", b.String())
		form.Set("Timeout", "20")
	default:
		return nil, errors.New("unsupported delivery channel")
	}
	req, err := http.NewRequestWithContext(ctx, "POST", "https://api.twilio.com/2010-04-01/Accounts/"+account+"/"+target+".json", strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	req.SetBasicAuth(account, key)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.GetBody = nil
	return req, nil
}

type delivery struct{ status, id, note string }

func (s *Service) perform(req *http.Request, m Message) delivery {
	unknown := delivery{"uncertain", "", "The provider receipt is uncertain. Reconcile it with the provider before drafting again."}
	ctx, cancel := context.WithTimeout(req.Context(), 15*time.Second)
	defer cancel()
	valid := func() bool {
		s.mu.Lock()
		g := s.store.grant(m.Grant)
		enabled := s.store.Live && g != nil && !g.Revoked && !s.store.Blocked[m.Identity+"|"+m.To]
		s.mu.Unlock()
		return enabled && !s.local() && s.allowed(ctx, m.Room, m.Actor) && s.cb.CanSend != nil && s.cb.CanSend(ctx, m.Room)
	}
	if !valid() || ctx.Err() != nil {
		return delivery{"failed", "", "Ownership or policy changed before dispatch. No provider request was started."}
	}
	go func() {
		ticker := time.NewTicker(250 * time.Millisecond)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				if !valid() {
					cancel()
					return
				}
			}
		}
	}()
	resp, err := s.client.Do(req.WithContext(ctx))
	if err != nil {
		return unknown
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 && resp.StatusCode < 500 && resp.StatusCode != 408 {
		return delivery{"failed", "", "The provider rejected the request. Review the account and sender before creating a new draft."}
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return unknown
	}
	var receipt struct{ ID, SID string }
	if err := json.NewDecoder(io.LimitReader(resp.Body, 64<<10)).Decode(&receipt); err != nil {
		return unknown
	}
	id := receipt.SID
	if m.Channel == "email" {
		id = receipt.ID
	}
	if !requestID.MatchString(id) {
		return unknown
	}
	return delivery{"accepted", id, "The provider accepted the request. Delivery or pickup is still unverified."}
}
