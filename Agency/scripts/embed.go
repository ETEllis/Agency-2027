// Package scripts bundles the release's GIST interpreter for local execution.
package scripts

import _ "embed"

//go:embed gist_subprocess.py
var GIST []byte
