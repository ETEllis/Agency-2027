package studio

import "errors"

// Cue returns only the packaged short sounds available to the terminal.
func Cue(name string) ([]byte, error) {
	switch name {
	case "select", "switch", "send", "lift", "dock", "step", "review", "complete", "attention":
		return web.ReadFile("web/agency_" + name + ".wav")
	default:
		return nil, errors.New("unknown feedback cue")
	}
}
