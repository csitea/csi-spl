package hubclient

import (
	"errors"
	"strings"
	"testing"
	"time"
)

// No lookup is ever answered: the caller's time ends the dial, the error stays
// ErrUnreachable and names the step.
func TestDialNamesTheStalledStep(t *testing.T) {
	lossyDNS(t, 1<<30)
	err := dialNamed(t, 200*time.Millisecond)
	if !errors.Is(err, ErrUnreachable) || !strings.Contains(err.Error(), "no answer in the name lookup") {
		t.Fatalf("got %v, want ErrUnreachable that names the name lookup", err)
	}
}
