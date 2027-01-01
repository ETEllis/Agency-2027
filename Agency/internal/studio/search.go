package studio

import (
	"cmp"
	"fmt"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"
)

// The caller selects permitted files and messages first. This helper cannot
// open a path, query the network or expand identity or room access.
type sourceMatch struct {
	cause, artifact, selection string
}

func searchTerms(text string) map[string]bool {
	terms := make(map[string]bool)
	for _, word := range strings.FieldsFunc(strings.ToLower(text), func(c rune) bool {
		return !unicode.IsLetter(c) && !unicode.IsDigit(c)
	}) {
		if utf8.RuneCountInString(word) < 3 && !strings.ContainsAny(word, "0123456789") {
			continue
		}
		switch word {
		case "the", "that", "with", "are", "and", "for", "how", "who", "when", "what", "from", "which", "why", "about", "this", "give", "find", "please":
			continue
		}
		terms[word] = true
		if len(terms) >= 48 {
			break
		}
	}
	return terms
}

// Retain the old input ceiling. When a source is longer, choose passages
// by distinct matched terms, then return them in the source's original order.
func excerpt(allowed bool, text string, query map[string]bool, limit int) (string, string) {
	if !allowed || len(query) == 0 || limit < 96 || utf8.RuneCountInString(text) <= limit {
		return short(text, limit), ""
	}
	type hit struct {
		line, offset, score int
		body                string
	}
	var hits []hit
	width := min(360, limit-30)
	for line, row := range strings.Split(text, "\n") {
		letters := []rune(strings.TrimSpace(row))
		var best hit
		for pos := 0; pos < len(letters); pos += width - 30 {
			body := string(letters[pos:min(len(letters), pos+width)])
			score := 0
			for term := range searchTerms(body) {
				if query[term] {
					score++
				}
			}
			if score > best.score {
				best = hit{line + 1, pos, score, body}
			}
			if pos+width >= len(letters) {
				break
			}
		}
		if best.score > 0 {
			hits = append(hits, best)
		}
	}
	if len(hits) == 0 {
		return short(text, limit), ""
	}
	slices.SortStableFunc(hits, func(a, b hit) int { return cmp.Compare(b.score, a.score) })
	var used []hit
	remaining := limit
	for _, h := range hits {
		row := fmt.Sprintf("[line %d] %s", h.line, h.body)
		if h.offset > 0 {
			row = fmt.Sprintf("[line %d] …%s", h.line, h.body)
		}
		n := utf8.RuneCountInString(row) + 1
		if n > remaining {
			continue
		}
		remaining -= n
		h.body = row
		used = append(used, h)
		if len(used) >= 5 {
			break
		}
	}
	if len(used) == 0 {
		return short(text, limit), ""
	}
	slices.SortFunc(used, func(a, b hit) int { return cmp.Compare(a.line, b.line) })
	rows, ids := []string{}, []string{}
	for _, h := range used {
		rows = append(rows, h.body)
		ids = append(ids, fmt.Sprint(h.line))
	}
	return strings.Join(rows, "\n"), strings.Join(ids, ", ")
}
