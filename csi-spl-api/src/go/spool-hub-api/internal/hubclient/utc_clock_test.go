package hubclient

import (
	"testing"
	"time"
)

// Spec 207 T06 (SPL-7983): both default clocks are UTC. The zone is compared
// by pointer: time.Local is not time.UTC even under TZ=UTC, so a local clock
// is red on every box.
func TestDefaultClocksAreUTC(t *testing.T) {
	for name, now := range map[string]func() time.Time{"New": New(nil).Now, "no Now set": (&Client{}).now} {
		if at := now(); at.Location() != time.UTC {
			t.Errorf("%s: the clock returned %s in %v, want UTC", name, at.Format(time.RFC3339), at.Location())
		}
	}
}
