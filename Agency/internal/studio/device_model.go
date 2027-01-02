package studio

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"strings"
	"time"

	"github.com/ETEllis/teamcode/internal/studiovoice"
)

// Only the installed native owner can register a local inference runtime.
// Its ephemeral secret and address are deliberately outside persisted profiles.
type deviceModel struct {
	port int
	key  []byte
}

func nativeOwner(o *Office, r *http.Request) bool {
	ip, _, err := net.SplitHostPort(r.RemoteAddr)
	return err == nil && localAddr(ip) && r.Header.Get("Origin") == "" && r.Header.Get("Authorization") != "" &&
		requestDevice(r.Context()).ID == "owner" && hmac.Equal([]byte(digest([]byte(bearer(r)))), []byte(o.owner))
}

func (o *Office) registerDeviceModel(voice http.Handler) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if !nativeOwner(o, r) {
			fail(w, 403, "Open Agency on this computer or device.")
			return
		}
		var in struct {
			Port    int
			Key     string
			Context int
		}
		if err := decodeBody(w, r, &in); err != nil {
			fail(w, 400, "Invalid model registration.")
			return
		}
		remove := in.Port == 0 && in.Key == "" && in.Context == 0
		key, err := base64.RawURLEncoding.DecodeString(in.Key)
		if !remove && (in.Port < 1024 || in.Port > 65535 || err != nil || len(key) != 32 || in.Context < 512 || in.Context > 4000000) {
			fail(w, 400, "Invalid on-device connection.")
			return
		}
		var model *deviceModel
		if !remove {
			model = &deviceModel{in.Port, key}
		}
		profile := Profile{ID: "apple", Provider: "apple", Name: "Apple Intelligence", Model: "apple-foundation", Context: in.Context, Concurrency: 1, Local: true, Ready: !remove, EffectiveEffort: "default"}
		o.mu.Lock()
		activate := false
		err = o.changeLocked(func(t *txn) error {
			old := t.profile("apple")
			if old != nil && old.Provider != "apple" {
				return errors.New("A custom profile already uses this name.")
			}
			if remove {
				if old != nil {
					old.Ready = false
				}
				if t.DefaultModel == "apple" {
					t.DefaultModel = t.bestLocal()
				}
				return nil
			}
			if old != nil {
				*old = profile
			} else {
				t.Profiles = append(t.Profiles, profile)
			}
			d := t.profile(t.DefaultModel)
			if d == nil || !d.Ready || d.ID == profile.ID {
				t.DefaultModel = profile.ID
				activate = true
			}
			return nil
		})
		if err == nil {
			o.apple = model
		}
		o.mu.Unlock()
		if err != nil {
			fail(w, 409, "Could not register the device model.")
			return
		}
		if svc, ok := voice.(*studiovoice.Service); ok {
			if activate {
				svc.ChooseLocalModel("apple", false)
			}
			if remove {
				svc.ReleaseLocalModel("apple")
			}
		}
		jsonOut(w, 200, payload{})
	}
}

func (t *txn) bestLocal() string {
	for _, p := range t.Profiles {
		if p.Ready && p.Local {
			return p.ID
		}
	}
	return ""
}

var nativeClient = &http.Client{Transport: &http.Transport{Proxy: nil, DisableKeepAlives: true}, Timeout: 2 * time.Minute, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

func (o *Office) appleReply(ctx context.Context, s *streamAdapter, system, text string) error {
	o.mu.RLock()
	m := o.apple
	o.mu.RUnlock()
	if m == nil || s.p.Model != "apple-foundation" {
		return errors.New("Open Agency on the Apple device or select another local model.")
	}
	_, data := s.body(system, text)
	raw, err := json.Marshal(data)
	if err != nil {
		return err
	}
	nonce := make([]byte, 16)
	if _, err = rand.Read(nonce); err != nil {
		return err
	}
	tag := base64.RawURLEncoding.EncodeToString(nonce)
	mac := hmac.New(sha256.New, m.key)
	mac.Write([]byte(tag + "\n"))
	mac.Write(raw)
	req, err := http.NewRequestWithContext(ctx, "POST", fmt.Sprintf("http://127.0.0.1:%d/chat/completions", m.port), bytes.NewReader(raw))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+tag+"."+base64.RawURLEncoding.EncodeToString(mac.Sum(nil)))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "text/event-stream")
	resp, err := nativeClient.Do(req)
	if err != nil {
		return errors.New("Apple Intelligence is unavailable. Reopen Agency or choose a downloaded model.")
	}
	defer resp.Body.Close()
	if resp.StatusCode != 200 || !strings.HasPrefix(resp.Header.Get("Content-Type"), "text/event-stream") {
		return errors.New("Apple Intelligence could not complete this request. Retry or choose a different model.")
	}
	return s.parse(resp.Body)
}
func builtinChoice(p Profile) scannedProvider {
	return scannedProvider{ID: p.ID, Provider: p.Provider, Name: p.Name, ProfileID: p.ID, Method: "local", Configured: true, Live: true, Models: []modelChoice{{ID: p.Model, Name: p.Name, Context: p.Context, Efforts: []string{}, Source: "model"}}, Detail: "Available on this device."}
}
