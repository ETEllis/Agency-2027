package studio

import (
	"embed"
	"strings"
)

//go:embed skills/*.md
var skills embed.FS

func skillText(a Agent) string {
	var out []string
	for _, id := range a.Skills {
		if validID.MatchString(id) {
			if b, err := skills.ReadFile("skills/" + id + ".md"); err == nil {
				out = append(out, string(b))
			}
		}
	}
	return strings.Join(out, "\n")
}
