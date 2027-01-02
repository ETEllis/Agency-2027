//go:build js && wasm

// The browser runs the actual office in a worker. Nothing listens on a
// network port; authenticated API requests are dispatched within the worker.
package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"syscall/js"

	"github.com/ETEllis/teamcode/internal/studio"
	sqlite "github.com/ncruces/go-sqlite3"
	"github.com/tetratelabs/wazero"
)

func bytesFrom(a js.Value) []byte {
	if a.Type() != js.TypeObject {
		return nil
	}
	b := make([]byte, a.Length())
	js.CopyBytesToGo(b, a)
	return b
}
func send(data []byte) js.Value {
	out := js.Global().Get("Uint8Array").New(len(data))
	js.CopyBytesToJS(out, data)
	return out
}
func notify(name string, body map[string]any) {
	body["kind"] = name
	js.Global().Call("postMessage", body)
}
func main() {
	sqlite.RuntimeConfig = wazero.NewRuntimeConfigInterpreter().WithMemoryLimitPages(1024)
	if err := serve(); err != nil {
		notify("error", map[string]any{"message": err.Error()})
		return
	}
	select {}
}
func serve() error {
	g := js.Global()
	studio.RestoreBrowser(bytesFrom(g.Get("agencyData")))
	g.Set("agencyData", js.Undefined())
	key := bytesFrom(g.Get("agencyKey"))
	g.Set("agencyKey", js.Undefined())
	if len(key) != 32 {
		return errors.New("Browser storage key unavailable.")
	}
	o, err := studio.OpenDevice("/office", base64.StdEncoding.EncodeToString(key))
	clear(key)
	if err != nil {
		return err
	}
	voice, err := o.Voice()
	if err != nil {
		return err
	}
	contacts, err := o.Contact()
	if err != nil {
		return err
	}
	if err = o.Start(); err != nil {
		return err
	}
	token, err := os.ReadFile("/office/owner.token")
	if err != nil {
		return err
	}
	app := o.Handler(voice, contacts)
	var calls sync.Map
	var checkpoint sync.Mutex
	var saved int64 = -1
	// Serialize after events and explicit writes. The JS side persists it in
	// the tab's origin and never puts an owner token into the DOM or a URL.
	save := func(force bool) error {
		checkpoint.Lock()
		defer checkpoint.Unlock()
		value := o.Snapshot(studio.Device{ID: "owner", Owner: true})
		if !force && value.Rev == saved {
			return nil
		}
		data, e := o.BrowserSnapshot()
		if e != nil {
			return e
		}
		g.Call("agencyCheckpoint", send(data))
		saved = value.Rev
		return nil
	}
	g.Set("agencyLocal", js.FuncOf(func(_ js.Value, args []js.Value) any {
		m := args[0]
		id := m.Get("id").Int()
		if m.Get("kind").String() == "abort" {
			if cancel, ok := calls.Load(id); ok {
				cancel.(context.CancelFunc)()
			}
			return nil
		}
		method, url := m.Get("method").String(), m.Get("path").String()
		ctx, cancel := context.WithCancel(context.Background())
		calls.Store(id, cancel)
		go func() {
			defer calls.Delete(id)
			defer cancel()
			fail := func(msg string) { notify("reply", map[string]any{"id": id, "error": msg}) }
			if !strings.HasPrefix(url, "/api/") || strings.Contains(url, "..") || strings.ContainsAny(url, "\n\r ") || strings.HasPrefix(url, "/api/session") {
				fail("This action requires a linked office.")
				return
			}
			req, err := http.NewRequestWithContext(ctx, method, "http://browser.invalid"+url, bytes.NewReader(bytesFrom(m.Get("body"))))
			if err != nil {
				fail("Invalid request.")
				return
			}
			req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(string(token)))
			for _, key := range []string{"content-type", "if-none-match", "idempotency-key"} {
				v := m.Get("headers").Get(key)
				if v.Type() == js.TypeString {
					req.Header.Set(key, v.String())
				}
			}
			out := httptest.NewRecorder()
			app.ServeHTTP(out, req)
			rep := out.Result()
			defer rep.Body.Close()
			b, err := io.ReadAll(rep.Body)
			if err != nil {
				fail("Couldn’t load office response.")
				return
			}
			if method != "GET" || strings.HasPrefix(url, "/api/state") {
				if e := save(method != "GET"); e != nil {
					fail("Couldn’t save this office. Keep this tab open and export your work.")
					return
				}
			}
			notify("reply", map[string]any{"id": id, "status": rep.StatusCode, "type": rep.Header.Get("Content-Type"), "etag": rep.Header.Get("ETag"), "body": send(b)})
		}()
		return nil
	}))
	if err = save(true); err != nil {
		return err
	}
	notify("ready", map[string]any{})
	return nil
}
