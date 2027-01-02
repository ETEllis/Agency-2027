package studio

import (
	"bytes"
	"context"
	_ "embed"
	"errors"
	"fmt"
	"go/format"
	"strings"

	draft "github.com/ETEllis/teamcode/internal/studio/rehearsal/draft"
	firstOffer "github.com/ETEllis/teamcode/internal/studio/rehearsal/first"
	fixed "github.com/ETEllis/teamcode/internal/studio/rehearsal/fixed"
)

// Devices without a Go toolchain execute the bundled, precompiled variants
// of this one exercise. Verify the source matches before dispatch. Never
// accept a program, filename or assertion supplied by a user or model.
//
//go:embed rehearsal/draft/buy.go
var initialSource []byte

//go:embed rehearsal/fixed/buy.go
var fixedSource []byte

//go:embed rehearsal/first/buy.go
var firstSource []byte

func evaluateCheckout(ctx context.Context, source, checks string) (string, error) {
	if err := ctx.Err(); err != nil {
		return "", err
	}
	if checks != checkoutTest && checks != checkoutTest+regression {
		return "", errors.New("unrecognized rehearsal checks")
	}
	var buy func(int, []int, bool) draft.Order
	normalized, err := format.Source([]byte(strings.Replace(source, "Apply the largest eligible discount once.", "The draft left stacking undefined.", 1)))
	if err != nil {
		return "", err
	}
	switch {
	case bytes.Equal(normalized, initialSource):
		buy = draft.Buy
	case bytes.Equal(normalized, fixedSource):
		buy = func(p int, d []int, allow bool) draft.Order { return draft.Order(fixed.Buy(p, d, allow)) }
	case bytes.Equal(normalized, firstSource):
		buy = func(p int, d []int, allow bool) draft.Order { return draft.Order(firstOffer.Buy(p, d, allow)) }
	default:
		return "", errors.New("The source does not match an on-device checkout variant.")
	}
	var report strings.Builder
	report.WriteString("On-device checkout · precompiled Go checks\n")
	for i := 0; i < 15; i++ {
		if v := buy(1000+i, []int{i}, true); v.Cents != 1000 || v.Taps != 1 || !v.Committed {
			return "", errors.New("one-tap test failed")
		}
	}
	report.WriteString("--- PASS: TestOneTap\n")
	if v := buy(1000, nil, false); v.Committed || v.Taps != 0 {
		return "", errors.New("consent test failed")
	}
	report.WriteString("--- PASS: TestConsent\n")
	if checks != checkoutTest {
		for _, tc := range []struct {
			offers []int
			want   int
		}{{[]int{100, 200}, 800}, {[]int{200, 100}, 800}, {[]int{100, 100}, 900}, {[]int{-2, 0}, 1000}, {[]int{1300}, 0}, {nil, 1000}} {
			got := buy(1000, tc.offers, true)
			if got.Cents != tc.want || got.Taps != 1 || !got.Committed {
				err := fmt.Errorf("offers %v: paid %d, want %d, taps %d", tc.offers, got.Cents, tc.want, got.Taps)
				return report.String() + "--- FAIL: TestBestSingleDiscount\n" + err.Error() + "\n", err
			}
		}
		report.WriteString("--- PASS: TestBestSingleDiscount\n")
	}
	return report.String() + "PASS\n", nil
}
