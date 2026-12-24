package main

import (
	"strings"
	"testing"
)

// SPL-9439: message-tags-backfill refuses a missing --db, --tenant, --lobby
// or --undo, --undo with --after or --lobby, a bad cursor and a stray
// argument before it opens any DB. The DB path itself: store
// TestIssueTagBackfill* and csi-spl-orc spl-message-tags-backfill.tst.sh.
func TestMessageTagsBackfillRefusals(t *testing.T) {
	t.Setenv("SPOOL_HUB_DB_DSN", "")
	db := "postgres://u:p@127.0.0.1:1/none?sslmode=disable&connect_timeout=1"
	const id = "00000000-0000-4000-8000-000000000001"
	for _, c := range []struct {
		args string
		want string
	}{
		{"--tenant t --lobby none", "are required"},
		{"--db " + db + " --lobby none", "are required"},
		{"--db " + db + " --tenant t", "are required"},
		{"--db " + db + " --tenant t --lobby none --undo", "are required"},
		{"--db " + db + " --tenant t --undo --after 2026-12-01T00:00:00Z," + id, "are required"},
		{"--db " + db + " --tenant t --lobby none x", "are required"},
		{"--db " + db + " --tenant t --lobby none --after 2026-12-01T00:00:00Z", "is not <RFC3339 ts>,<msg_id>"},
		{"--db " + db + " --tenant t --lobby none --after 2026-12-01," + id, "is not <RFC3339 ts>,<msg_id>"},
		{"--db " + db + " --tenant t --lobby none --after 2026-12-01T00:00:00Z," + id + "0", "is not <RFC3339 ts>,<msg_id>"},
	} {
		if rc, _, errOut := runCap(t, "", append([]string{"message-tags-backfill"}, strings.Fields(c.args)...)...); rc != 1 || !strings.Contains(errOut, c.want) {
			t.Errorf("%s: rc %d %q, want 1 and %q", c.args, rc, errOut, c.want)
		}
	}
	// CONTROL: good arguments get past the checks to the DB (none listens).
	for _, args := range []string{"--lobby none --after 2026-12-01T00:00:00.123456Z," + id, "--undo"} {
		rc, _, errOut := runCap(t, "", append([]string{"message-tags-backfill", "--db", db, "--tenant", "t"}, strings.Fields(args)...)...)
		if rc != 1 || strings.Contains(errOut, "required") || strings.Contains(errOut, "is not") {
			t.Errorf("good arguments %s: rc %d %q, want a DB error", args, rc, errOut)
		}
	}
}
