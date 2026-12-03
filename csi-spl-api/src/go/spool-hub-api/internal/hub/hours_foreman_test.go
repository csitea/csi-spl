package hub_test

import (
	"context"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 107 T035a (FR-23, the office cut): PUT /v1/hours/crew-entries, a
// workspace-wide hours.approve holder enters a member's days; rows land
// proposed with entered_by. The clock and weeks are hours_me_test.go's.
// Memory, and Postgres under SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).

func crewEntries(t *testing.T, e *env, tid, as, member string, rows ...map[string]any) (int, map[string]any) {
	t.Helper()
	return call(t, e, tid, http.MethodPut, "/v1/hours/crew-entries", as,
		map[string]any{"member": member, "entries": rows})
}

func crewRow(day, target string, minutes int) map[string]any {
	return map[string]any{"day": day, "target": target, "minutes": minutes}
}

// storedEntry is the member's work entry of (day, target), failing when none.
func storedEntry(t *testing.T, e *env, tid, member, day, target string) store.HoursEntry {
	t.Helper()
	es, err := hoursStore(e).HoursEntries(context.Background(), tid, member, day, day)
	if err != nil {
		t.Fatal(err)
	}
	for _, x := range es {
		if x.Target == target && x.Kind == store.HoursKindWork {
			return x
		}
	}
	t.Fatalf("no entry %s %s of %s: %v", day, target, member, es)
	return store.HoursEntry{}
}

func TestHoursCrewEntriesOfficeWrites(t *testing.T) {
	e, tid := hoursEnv(t)
	owner := seat(t, e, tid, rbac.BizOwner)
	dev := seat(t, e, tid, rbac.Developer)
	code, out := crewEntries(t, e, tid, owner, dev, crewRow("2026-10-05", "ws", 480), crewRow("2026-10-06", "t:task-a", 240))
	if code != http.StatusOK || out["member_id"] != dev {
		t.Fatalf("office entry: %d %v", code, out)
	}
	if rows, _ := out["entries"].([]any); len(rows) != 2 {
		t.Fatalf("answer rows: %v", out)
	}
	for _, k := range [][2]string{{"2026-10-05", "ws"}, {"2026-10-06", "t:task-a"}} {
		got := storedEntry(t, e, tid, dev, k[0], k[1])
		if got.State != store.HoursProposed || got.EnteredBy != owner || got.UpdatedBy != owner {
			t.Errorf("%v: state %q entered_by %q updated_by %q", k, got.State, got.EnteredBy, got.UpdatedBy)
		}
	}
	// The member's week shows the row as proposed (FR-17 step 2).
	row := hoursRow(t, myHours(t, e, tid, dev, "2026-10-05"), "2026-10-05", "ws")
	if row == nil || row["state"] != store.HoursProposed || row["minutes"] != float64(480) {
		t.Fatalf("member's week row: %v", row)
	}
	// CONTROL: nothing is written to the caller's own week.
	if es, _ := hoursStore(e).HoursEntries(context.Background(), tid, owner, hoursThisWeek, "2026-10-11"); len(es) != 0 {
		t.Fatalf("caller's own rows: %v", es)
	}
}

func TestHoursCrewEntriesRefusals(t *testing.T) {
	e, tid := hoursEnv(t)
	owner := seat(t, e, tid, rbac.BizOwner)
	dev := seat(t, e, tid, rbac.Developer)
	other := seat(t, e, tid, rbac.Developer)
	for _, role := range []string{rbac.Developer, rbac.Admin, rbac.ProductOwner} {
		hum := seat(t, e, tid, role)
		code, out := crewEntries(t, e, tid, hum, dev, crewRow("2026-10-05", "ws", 60))
		if code != http.StatusForbidden || out["permission"] != rbac.HoursApprove {
			t.Errorf("%s without hours.approve: %d %v", role, code, out)
		}
	}
	if code, out := crewEntries(t, e, tid, owner, owner, crewRow("2026-10-05", "ws", 60)); code != http.StatusForbidden || out["error"] != "self_entry" {
		t.Errorf("self entry: %d %v", code, out)
	}
	tid2, _ := e.tenant()
	stranger := seat(t, e, tid2, rbac.Developer)
	for _, m := range []string{stranger, "HUM-nobody-here", ""} {
		if code, out := crewEntries(t, e, tid, owner, m, crewRow("2026-10-05", "ws", 60)); code != http.StatusNotFound {
			t.Errorf("member %q: %d %v", m, code, out)
		}
	}
	if es, _ := hoursStore(e).HoursEntries(context.Background(), tid2, stranger, hoursPrevWeek, "2026-10-11"); len(es) != 0 {
		t.Fatalf("other workspace's member written: %v", es)
	}
	// The week of 09-28 is frozen by the clock: 409, nothing written.
	code, out := crewEntries(t, e, tid, owner, dev, crewRow("2026-10-05", "ws", 60), crewRow("2026-10-01", "ws", 60))
	if code != http.StatusConflict || out["error"] != "period_frozen" {
		t.Fatalf("frozen: %d %v", code, out)
	}
	if es, _ := hoursStore(e).HoursEntries(context.Background(), tid, dev, hoursPrevWeek, "2026-10-11"); len(es) != 0 {
		t.Fatalf("a refused batch wrote: %v", es)
	}
	if code, _ := crewEntries(t, e, tid, owner, other, crewRow("2026-10-09", "ws", 60)); code != http.StatusBadRequest {
		t.Errorf("a day after today: %d", code)
	}
	if code, _ := crewEntries(t, e, tid, owner, other); code != http.StatusBadRequest {
		t.Errorf("no entries: %d", code)
	}
}

func TestHoursCrewEntriesFixReturnsToProposed(t *testing.T) {
	e, tid := hoursEnv(t)
	owner := seat(t, e, tid, rbac.BizOwner)
	dev := seat(t, e, tid, rbac.Developer)
	if code, out := putEntries(t, e, tid, dev, map[string]any{"entries": []any{entry("2026-10-05", "ws", 300, "approved")}}); code != http.StatusOK {
		t.Fatalf("member approves: %d %v", code, out)
	}
	if got := storedEntry(t, e, tid, dev, "2026-10-05", "ws"); got.State != store.HoursApproved || got.EnteredBy != "" {
		t.Fatalf("CONTROL, the member's own row: %+v", got)
	}
	if code, out := crewEntries(t, e, tid, owner, dev, crewRow("2026-10-05", "ws", 450)); code != http.StatusOK {
		t.Fatalf("office fix: %d %v", code, out)
	}
	got := storedEntry(t, e, tid, dev, "2026-10-05", "ws")
	if got.State != store.HoursProposed || got.Minutes != 450 || got.EnteredBy != owner {
		t.Fatalf("fixed row: %+v", got)
	}
}

// A returned period opens again: the office may enter into it (Return is the
// way back after the freeze).
func TestHoursCrewEntriesReturnedPeriod(t *testing.T) {
	e, tid := hoursEnv(t)
	owner := seat(t, e, tid, rbac.BizOwner)
	dev := seat(t, e, tid, rbac.Developer)
	freezePrevWeek(t, e, tid, dev)
	if code, _ := crewEntries(t, e, tid, owner, dev, crewRow("2026-10-01", "ws", 60)); code != http.StatusConflict {
		t.Fatalf("CONTROL, frozen row: %d", code)
	}
	if code, out := decide(t, e, tid, owner, map[string]any{"period": hoursPrevWeek, "action": "return",
		"members": []string{dev}, "note": "add the 1st"}); code != http.StatusOK {
		t.Fatalf("return: %d %v", code, out)
	}
	if code, out := crewEntries(t, e, tid, owner, dev, crewRow("2026-10-01", "ws", 60)); code != http.StatusOK {
		t.Fatalf("returned period: %d %v", code, out)
	}
}
