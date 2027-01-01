package cmd

import (
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"
)

// A private release preview is opt-in and deliberately loopback-only.
// A whitelist keeps adjacent playbooks, host settings and recordings private.
func previewSite(site string, host string, app http.Handler) (http.Handler, error) {
	if site == "" {
		return app, nil
	}
	if !isLoopback(host) {
		return nil, errors.New("the local launch preview requires a loopback listener")
	}
	root, err := filepath.Abs(site)
	if err != nil {
		return nil, err
	}
	if _, err = os.Stat(filepath.Join(root, "index.html")); err != nil {
		return nil, err
	}
	files := map[string]bool{}
	for _, name := range []string{
		"index.html", "site.css", "site.js", "receipt.js", "replay.json", "copy.md", "launch-team.json",
		"assets/office-light.jpg", "assets/office-dark.jpg", "assets/checkout-light.png", "assets/checkout-dark.png", "assets/share.jpg",
		"assets/Anafi.jpg", "assets/Seoul.jpg",
		"demo/demo.css", "demo/demo.js", "demo/locations.mp4", "demo/locations.vtt",
		"demo/index.html", "demo/Agency-Desk.mp4", "demo/Agency-Desk.vtt",
		"assets/mark.svg", "assets/agency-signature.woff2", "assets/instrument-sans-latin-wght-normal.woff2",
		"assets/agency-signature-OFL.txt", "assets/instrument-sans-OFL.txt", "assets/magicui-LICENSE.txt",
		"assets/poster.jpg", "assets/Agency-hero-wide.mp4", "assets/Agency-hero-wide.vtt",
		"assets/Agency-hero-vertical.mp4", "assets/Agency-hero-vertical.vtt", "assets/poster-vertical.jpg",
		"assets/appearance.js", "assets/observatory.js", "assets/Orbit.webp", "assets/Reach.webp", "assets/Veil.webp", "assets/satin.svg", "assets/porcelain.svg",
		"assets/crew-1.svg", "assets/crew-2.svg", "assets/crew-3.svg", "assets/crew-4.svg",
		"assets/crew-5.svg", "assets/crew-6.svg", "downloads/Agency-Mac.zip", "downloads/SHA256SUMS",
	} {
		files[name] = true
	}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/launch" {
			http.Redirect(w, r, "/launch/", http.StatusTemporaryRedirect)
			return
		}
		if !strings.HasPrefix(r.URL.Path, "/launch/") {
			app.ServeHTTP(w, r)
			return
		}
		rel := strings.TrimPrefix(r.URL.Path, "/launch/")
		if rel == "" {
			rel = "index.html"
		}
		if rel == "demo/" {
			rel = "demo/index.html"
		}
		if !files[rel] || (r.Method != "GET" && r.Method != "HEAD") {
			http.NotFound(w, r)
			return
		}
		dir, err := os.OpenRoot(root)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer dir.Close()
		// Never follow an alias to an unlisted playbook, recording or token.
		// All listed assets are either in the root or a single subdirectory.
		if sub, _, nested := strings.Cut(rel, "/"); nested {
			info, err := dir.Lstat(sub)
			if err != nil || !info.IsDir() {
				http.NotFound(w, r)
				return
			}
		}
		if info, err := dir.Lstat(rel); err != nil || !info.Mode().IsRegular() {
			http.NotFound(w, r)
			return
		}
		f, err := dir.Open(rel)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer f.Close()
		stat, err := f.Stat()
		if err != nil || !stat.Mode().IsRegular() {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Content-Security-Policy", "default-src 'self'; base-uri 'none'; object-src 'none'; frame-ancestors 'none'")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		if strings.HasSuffix(rel, ".vtt") {
			w.Header().Set("Content-Type", "text/vtt; charset=utf-8")
		}
		http.ServeContent(w, r, rel, stat.ModTime(), f)
	}), nil
}
