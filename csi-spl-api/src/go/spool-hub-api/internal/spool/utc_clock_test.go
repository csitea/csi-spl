package spool

import (
	"testing"
	"time"
)

// Spec 207 T06 (SPL-7983): the store's default clock is UTC. The zone is
// compared by pointer: time.Local is not time.UTC even under TZ=UTC, so a
// local clock is red on every box.
func TestDefaultClockIsUTC(t *testing.T) {
	if at := New(newCfg(t)).now(); at.Location() != time.UTC {
		t.Fatalf("the clock returned %s in %v, want UTC", at.Format(time.RFC3339), at.Location())
	}
}
