package cmd

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestStudioPreviewOnlyServesDeclaredFiles(t *testing.T) {
	dir := t.TempDir()
	for _, filename := range []string{"index.html", "receipt.js", "private.md", "assets/Orbit.webp", "assets/appearance.js", "assets/Reach.webp", "assets/Veil.webp", "assets/Seoul.jpg", "assets/Anafi.jpg", "demo/index.html", "demo/demo.js", "demo/demo.css", "demo/locations.mp4", "demo/Agency-Desk.vtt", "demo/notes.txt"} {
		path := filepath.Join(dir, filename)
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(filename), 0600); err != nil {
			t.Fatal(err)
		}
	}
	base := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusNoContent) })
	if _, err := previewSite(dir, "0.0.0.0", base); err == nil {
		t.Fatal("preview accepted public bind")
	}
	h, err := previewSite(dir, "127.0.0.1", base)
	if err != nil {
		t.Fatal(err)
	}
	check := func(method, path string, want int) {
		t.Helper()
		res := httptest.NewRecorder()
		h.ServeHTTP(res, httptest.NewRequest(method, path, nil))
		if res.Code != want {
			t.Fatalf("%s %s = %d, want %d", method, path, res.Code, want)
		}
		if want == http.StatusOK && (res.Header().Get("Referrer-Policy") != "no-referrer" || res.Header().Get("Content-Security-Policy") == "") {
			t.Fatal("missing privacy headers")
		}
	}
	check("GET", "/api/state", 204)
	check("GET", "/launch", 307)
	check("GET", "/launch/", 200)
	for _, name := range []string{"Orbit.webp", "Reach.webp", "Veil.webp", "appearance.js"} {
		check("GET", "/launch/assets/"+name, 200)
	}
	check("HEAD", "/launch/receipt.js", 200)
	for _, item := range []string{"assets/Seoul.jpg", "assets/Anafi.jpg", "demo/", "demo/demo.js", "demo/demo.css", "demo/locations.mp4", "demo/Agency-Desk.vtt"} {
		check("GET", "/launch/"+item, 200)
	}
	check("GET", "/launch/demo/notes.txt", 404)
	check("GET", "/launch/private.md", 404)
	check("GET", "/launch/%2E%2E/private.md", 404)
	check("POST", "/launch/", 404)
	if err := os.Symlink("private.md", filepath.Join(dir, "copy.md")); err == nil {
		check("GET", "/launch/copy.md", 404)
	}
}
