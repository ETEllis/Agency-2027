package officeai

import (
	"context"
	"strings"
)

type outputRule struct{}

// Constrain an explicitly counted short draft while it is generated. Never
// cut a finished sentence or silently pad a model's answer after generation.
func ExactWords(ctx context.Context, words int) context.Context {
	if words < 1 || words > 250 {
		return ctx
	}
	var grammar strings.Builder
	grammar.WriteString("root ::= ")
	grammar.WriteString(strings.Repeat("word \" \" ", words-1))
	grammar.WriteString("last\n")
	if words <= 16 {
		grammar.WriteString("word ::= [^ \\t\\n\\r.!?<>]+\n")
	} else {
		grammar.WriteString("word ::= [^ \\t\\n\\r<>]+\n")
	}
	grammar.WriteString("last ::= [^ \\t\\n\\r<>.!?,:;]+ [.!?]?\n")
	return context.WithValue(ctx, outputRule{}, grammar.String())
}
func outputGrammar(ctx context.Context) string { g, _ := ctx.Value(outputRule{}).(string); return g }
