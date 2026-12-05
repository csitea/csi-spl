package hub_test

import (
	"context"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-7280: GET /v1/view/search with in:archive answers ONLY the archived
// topic's rows, each marked "archived": true, in the message, topic and file
// sections; without it the archived word finds nothing and no row carries the
// mark. CONTROL: in:archive inside OR and negated are 400 bad_query.
func TestSearchInArchiveAPI(t *testing.T) {
	e := newEnv(t, func(o *hub.Options) {
		o.ViewDoor = hub.ViewDoorOff
		o.SearchRatePerMin = 1000
		o.Authorizer = rbac.Fixed(rbac.Developer)
	})
	ctx := context.Background()
	ta, _ := e.tenant()
	now := time.Now().UTC().Truncate(time.Microsecond)
	pdf := `[{"mode":"blob","kind":"file","file_id":"` + strings.Repeat("cd", 32) + `","name":"quokkaword.pdf","bytes":10}]`
	card := putMsg(t, e.st, ta, uuidV4(), "tasks", "CLE-07", "box-a", "GRK-03", "quokkaword plan", now.Add(-3*time.Minute), pdf)
	putMsg(t, e.st, ta, card.TaskID, "tasks", "GRK-03", "box-a", "CLE-07", "quokkaword reply", now.Add(-2*time.Minute), "")
	putMsg(t, e.st, ta, uuidV4(), "tasks", "CLE-07", "box-a", "GRK-03", "zebrafish live", now.Add(-time.Minute), "")
	if _, err := e.st.SetArchived(ctx, ta, card.MsgID, "HUM-1", now.Add(-30*time.Second), true); err != nil {
		t.Fatal(err)
	}
	count := func(r searchResp) (n, marked int) {
		for _, g := range []string{"messages", "topics", "files"} {
			for _, row := range r.Groups[g].Results {
				n++
				if row["archived"] == true {
					marked++
				}
			}
		}
		return n, marked
	}
	if code, _, r, _ := searchGet(t, e, ta, "quokkaword", ""); code != http.StatusOK {
		t.Fatalf("quokkaword: %d", code)
	} else if n, _ := count(r); n != 0 {
		t.Fatalf("quokkaword without in:archive: %d rows, want 0 (specs/041 FR-TA-003): %+v", n, r.Groups)
	}
	code, _, r, _ := searchGet(t, e, ta, "in:archive quokkaword", "")
	if code != http.StatusOK || strings.Join(r.Types, ",") != "message,topic,file" {
		t.Fatalf("in:archive quokkaword: %d types %v", code, r.Types)
	}
	if len(r.Groups["messages"].Results) != 2 || len(r.Groups["topics"].Results) != 1 || len(r.Groups["files"].Results) != 1 {
		t.Fatalf("in:archive quokkaword: %+v, want 2 messages, 1 topic, 1 file", r.Groups)
	}
	if n, marked := count(r); marked != n {
		t.Fatalf("in:archive: %d of %d rows marked archived", marked, n)
	}
	if r.Groups["topics"].Results[0]["task_id"] != card.TaskID {
		t.Fatalf("topic row: %+v, want task %s", r.Groups["topics"].Results[0], card.TaskID)
	}
	if code, _, r, _ := searchGet(t, e, ta, "zebrafish", ""); code != http.StatusOK {
		t.Fatalf("zebrafish: %d", code)
	} else if n, marked := count(r); n == 0 || marked != 0 {
		t.Fatalf("zebrafish (live): %d rows, %d marked; want rows, none marked", n, marked)
	}
	if _, _, r, _ := searchGet(t, e, ta, "in:archive zebrafish", ""); func() bool { n, _ := count(r); return n != 0 }() {
		t.Fatalf("in:archive zebrafish: %+v, want nothing (a live topic)", r.Groups)
	}
	for _, q := range []string{"zebrafish OR in:archive", "-in:archive quokkaword"} {
		if code, _, _, _ := searchGet(t, e, ta, q, ""); code != http.StatusBadRequest {
			t.Fatalf("CONTROL %q: %d, want 400 bad_query", q, code)
		}
	}
}
