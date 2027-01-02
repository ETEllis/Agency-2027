package checkout

type Order struct {
	Cents, Taps int
	Committed   bool
}

// The draft left stacking undefined.
func Buy(price int, discounts []int, consent bool) Order {
	if !consent || price < 0 {
		return Order{}
	}
	saving := 0
	for _, d := range discounts {
		if d > 0 {
			saving = max(saving, d)
		}
	}
	return Order{max(0, price-saving), 1, true}
}
