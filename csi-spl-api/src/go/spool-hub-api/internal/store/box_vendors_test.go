package store

import (
	"strings"
	"testing"
	"time"
)

// SPL-9190: a snapshot's vendor logins are bounded like its other fields,
// and both drivers keep a UTC copy.
func TestCheckBoxVendors(t *testing.T) {
	pct := func(n int) *int { return &n }
	ok := []BoxVendor{{Kind: "claude", OSUser: "agent-a", WeeklyPct: pct(100)}, {Kind: "claude", OSUser: "agent-b"}, {Kind: "grok"}}
	if why := CheckBoxVendors(ok); why != "" {
		t.Fatalf("good rows refused: %s", why)
	}
	many := make([]BoxVendor, BoxVendorsMax+1)
	for i := range many {
		many[i] = BoxVendor{Kind: "claude", OSUser: "u" + strings.Repeat("x", i%30) + string(rune('a'+i%26))}
	}
	for name, bad := range map[string][]BoxVendor{
		"too many":   many,
		"bad kind":   {{Kind: "Claude"}},
		"bad user":   {{Kind: "claude", OSUser: "a b"}},
		"pct over":   {{Kind: "claude", WeeklyPct: pct(101)}},
		"pct under":  {{Kind: "claude", WeeklyPct: pct(-1)}},
		"same twice": {{Kind: "grok", OSUser: "x"}, {Kind: "grok", OSUser: "x"}},
		"empty kind": {{OSUser: "x"}},
	} {
		if CheckBoxVendors(bad) == "" {
			t.Errorf("CONTROL %s: accepted", name)
		}
	}
	at := time.Date(2026, 12, 23, 12, 0, 0, 0, time.FixedZone("x", 7200))
	in := []BoxVendor{{Kind: "claude", ExpiresAt: &at, WeeklyPct: pct(5)}}
	got := storedBoxVendors(in)
	*in[0].WeeklyPct = 50
	if got[0].ExpiresAt.Location() != time.UTC || !got[0].ExpiresAt.Equal(at) || *got[0].WeeklyPct != 5 {
		t.Errorf("stored %+v, want a UTC copy", got[0])
	}
	if storedBoxVendors(nil) != nil {
		t.Error("nil rows stored as non-nil")
	}
}
