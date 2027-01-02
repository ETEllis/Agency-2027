package studio

import (
	"context"
	"strings"
	"testing"
)

func TestBundledCheckoutFromSource(t *testing.T) {
	initial, err := evaluateCheckout(context.Background(), checkoutDraft, checkoutTest)
	if err != nil || !strings.Contains(initial, "TestConsent") {
		t.Fatal(initial, err)
	}
	broken, err := evaluateCheckout(context.Background(), checkoutDraft, checkoutTest+regression)
	if err == nil || !strings.Contains(broken, "paid 700, want 800") {
		t.Fatal(broken, err)
	}
	good := strings.Replace(checkoutDraft, "saving += d", "saving = max(saving, d)", 1)
	valid, err := evaluateCheckout(context.Background(), good, checkoutTest+regression)
	if err != nil || !strings.Contains(valid, "--- PASS: TestBestSingleDiscount") {
		t.Fatal(valid, err)
	}
	if _, e := evaluateCheckout(context.Background(), strings.Replace(good, "true", "false", 1), checkoutTest); e == nil {
		t.Fatal("executed unknown source")
	}
}
