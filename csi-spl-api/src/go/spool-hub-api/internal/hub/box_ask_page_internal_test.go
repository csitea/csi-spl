package hub

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9765: the frames of one streamed list hold every row once, in order,
// none over askPageBytes unless it is one row, and only the last has no next.
func TestAskFollowChainsEveryRowOnce(t *testing.T) {
	small, half, big := 100, askPageBytes/2, askPageBytes+1
	for name, c := range map[string]struct {
		sizes []int
		pages int
	}{
		"no asks":                {nil, 1},
		"exactly one page":       {[]int{small, small}, 1},
		"a row larger than one":  {[]int{small, big, small}, 3},
		"the larger row is last": {[]int{small, big}, 2},
		"more than three pages":  {[]int{half, half, half, half, half}, 5},
	} {
		t.Run(name, func(t *testing.T) {
			as := []store.FleetAsk{}
			for i, n := range c.sizes {
				as = append(as, store.FleetAsk{AskID: fmt.Sprintf("%08x-0000-4000-8000-000000000000", i), State: "open",
					CreatedAt: time.Unix(int64(i), 0), Summary: strings.Repeat("x", n)})
			}
			out := askAnswer{Fleet: "main"}
			var ae *issueErr
			if out.Asks, out.Next, ae = askPage(as, ""); ae != nil {
				t.Fatal(ae)
			}
			if ae = askFollow(&out, as); ae != nil {
				t.Fatal(ae)
			}
			at, pages := 0, 0
			for p := &out; p != nil; p = p.follow {
				pages++
				raw, _ := json.Marshal(p)
				if len(raw) > askPageBytes+1024 && len(p.Asks) != 1 {
					t.Errorf("page %d: %d bytes in %d rows", pages, len(raw), len(p.Asks))
				}
				if last := p.follow == nil; p.More == last || (p.Next == "") != last || p.Fleet != "main" {
					t.Errorf("page %d: more %v next %q fleet %q, last %v", pages, p.More, p.Next, p.Fleet, last)
				}
				for _, r := range p.Asks {
					if at >= len(as) || r.AskID != as[at].AskID {
						t.Fatalf("row %d is %s", at, r.AskID)
					}
					at++
				}
			}
			if at != len(as) || pages != c.pages {
				t.Errorf("%d rows in %d pages, want %d in %d", at, pages, len(as), c.pages)
			}
		})
	}
}
