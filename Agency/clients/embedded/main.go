//go:build ios || android || agencyembedded

// Package main exports the existing Studio office to native devices. The
// endpoint is private to the app, ephemeral, authenticated and loopback-only.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"github.com/ETEllis/teamcode/internal/studio"
	sqlite3 "github.com/ncruces/go-sqlite3"
	"github.com/tetratelabs/wazero"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"runtime/debug"
	"strings"
	"sync"
	"time"
	"unsafe"
)

var once sync.Once
var connection string

//export AgencyStart
func AgencyStart(folder, master *C.char) *C.char {
	if folder == nil || master == nil {
		return nil
	}
	once.Do(func() { connection = serve(C.GoString(folder), C.GoString(master)) })
	if connection == "" {
		return nil
	}
	return C.CString(connection)
}

//export AgencyRelease
func AgencyRelease(s *C.char) {
	if s != nil {
		C.free(unsafe.Pointer(s))
	}
}

func serve(dir, key string) string {
	if !filepath.IsAbs(dir) {
		return ""
	}
	debug.SetMemoryLimit(128 << 20)
	// The mobile build cannot depend on executable memory or a JIT entitlement.
	sqlite3.RuntimeConfig = wazero.NewRuntimeConfigInterpreter().WithMemoryLimitPages(2048)
	o, err := studio.OpenDevice(dir, key)
	if err != nil {
		return ""
	}
	live := false
	defer func() {
		if !live {
			_ = o.Close()
		}
	}()
	voice, err := o.Voice()
	if err != nil {
		return ""
	}
	contact, err := o.Contact()
	if err != nil {
		return ""
	}
	secret, err := os.ReadFile(filepath.Join(dir, "owner.token"))
	if err != nil {
		return ""
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return ""
	}
	if err = o.Start(); err != nil {
		l.Close()
		return ""
	}
	srv := &http.Server{Handler: o.Handler(voice, contact), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 90 * time.Second, MaxHeaderBytes: 16 << 10}
	live = true
	go func() { _ = srv.Serve(l); _ = o.Close() }()
	data, _ := json.Marshal(map[string]string{"origin": "http://" + l.Addr().String(), "token": strings.TrimSpace(string(secret))})
	return string(data)
}
func main() {}
