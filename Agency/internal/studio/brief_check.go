package studio

import (
	"fmt"
	"regexp"
	"strconv"
	"strings"
)

// Only treat an explicit whole-output length as a requirement. Ranges,
// examples, source lengths and maximums have different meanings.
var lengthNumber = `(?:[1-9][0-9]{0,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)`
var exactWords = regexp.MustCompile(`(?i)\b(?:(?:exactly|in)\s+(` + lengthNumber + `)\s+words?\b|(` + lengthNumber + `)[- ‑]word\s+(?:invitation|reply|blurb|story|line|opening|slogan|subject|email|note|title|sentence|tagline|summary|description|intro|caption|answer|draft|pitch|headline|poem|message)\b)`)
var flexibleWords = regexp.MustCompile(`(?i)\b(?:about|around|at least|at most|roughly|up to|fewer than|less than|no more than|under|approximately|maximum|minimum|between|each|per|or less|or fewer|instead of)\b|[0-9]\s*[-–]\s*[0-9]`)

func requestedWords(brief string) int {
	if flexibleWords.MatchString(brief) {
		return 0
	}
	matches := exactWords.FindAllStringSubmatch(brief, 2)
	if len(matches) != 1 {
		return 0
	}
	number := strings.ToLower(first(matches[0][1], matches[0][2]))
	if n, e := strconv.Atoi(number); e == nil && n <= 250 {
		return n
	}
	names := strings.Fields("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty")
	for n, name := range names {
		if number == name {
			return n
		}
	}
	return map[string]int{"thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90}[number]
}

// A simple request gets a check on the actual answer. Local revisions are
// metered and recorded like other work. Never replay a hosted generation.
func (r run) checkDraft(a Agent, input, brief string, answer completion, p Profile) (completion, error) {
	n := requestedWords(brief)
	if n == 0 || !p.Local || !(p.Provider == "starter" || p.Provider == "apple") {
		return answer, nil
	}
	for attempt := 1; attempt <= 3; attempt++ {
		got := len(strings.Fields(answer.Text))
		if got == n {
			return answer, nil
		}
		if err := r.edit(func(t *txn, j *Job) error {
			file := t.file(j, fmt.Sprintf("draft-%d.md", attempt), "text/markdown", []byte(answer.Text))
			t.emit(Event{Job: j.ID, Kind: "evidence", Actor: a.ID, Model: p.ID, Artifact: file.ID, Tokens: answer.Tokens, Text: fmt.Sprintf("Counted %d words. The brief asks for %d.", got, n)})
			return nil
		}); err != nil {
			return answer, err
		}
		if attempt == 3 {
			break
		}
		change := fmt.Sprintf("Add %d meaningful words", n-got)
		if got > n {
			change = fmt.Sprintf("Remove %d words", got-n)
		}
		correction := fmt.Sprintf("%s\n\nRevise the previous draft below. It has %d words. %s for exactly %d words total. Keep the meaning and tone. Return only the final wording, with no commentary or word count.\n\n%s", input, got, change, n, answer.Text)
		var err error
		answer, _, err = r.ask(a, correction, 768)
		if err != nil {
			return answer, err
		}
	}
	return answer, fmt.Errorf("The local draft still has %d words instead of %d. It is saved for review. Try a different model or revise the brief.", len(strings.Fields(answer.Text)), n)
}
