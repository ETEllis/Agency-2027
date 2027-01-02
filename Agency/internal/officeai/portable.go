//go:build (!agencyllama || !cgo) && !js

package officeai

import "errors"

// Minimal builds still support all server connections. Distributed mobile
// clients and desktop packages compile the bundled inference library instead.
const Enabled = false

func open(Model) (Instance, error) {
	return nil, errors.New("This host needs the local model engine. Install the complete Agency build or connect a local service.")
}
