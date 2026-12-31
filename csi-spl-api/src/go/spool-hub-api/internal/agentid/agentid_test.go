package agentid

import (
	"errors"
	"slices"
	"testing"
	"time"
)

// pin sets Now to t for one test.
func pin(t *testing.T, at time.Time) {
	t.Helper()
	old := Now
	Now = func() time.Time { return at }
	t.Cleanup(func() { Now = old })
}

func TestLegacyUntilTextMatchesInstant(t *testing.T) {
	got, err := time.Parse(time.RFC3339, LegacyUntilText)
	if err != nil || !got.Equal(LegacyUntil) {
		t.Fatalf("LegacyUntilText %q parses to %v (%v), want %v", LegacyUntilText, got, err, LegacyUntil)
	}
}

func TestDefaultClockUnderTestIsBeforeDeadline(t *testing.T) {
	if Expired() {
		t.Fatalf("under go test the default clock must stand before %s (FR-004)", LegacyUntilText)
	}
}

func TestGrammar(t *testing.T) {
	cases := []struct {
		id                         string
		isNew, legacy, agent, part bool
		kind                       string
	}{
		{"c-004", true, false, true, true, "claude"},
		{"a-999", true, false, true, true, "agy"},
		{"g-001", true, false, true, true, "grok"},
		{"q-010", true, false, true, true, "qwen"},
		{"m-004", true, false, true, true, "mistral"},
		{"m-000", false, false, false, false, ""},
		{"u-004", true, false, true, true, "cursor"}, // spec 161 section 3.1
		{"o-004", true, false, true, true, "codex"},  // owner msg 4ae81b56: o, not d
		{"u-000", false, false, false, false, ""},
		{"d-004", false, false, false, false, ""}, // spec 161 v1.0's letter, never joined
		{"M-04", false, false, false, false, ""},
		{"MST-1", false, false, false, true, ""},
		{"c-000", false, false, false, false, ""},
		{"c-4", false, false, false, false, ""},
		{"c-0004", false, false, false, false, ""},
		{"x-004", false, false, false, false, ""},
		{"C-004", false, false, false, false, ""},
		{"CLE-77952", false, true, true, true, "claude"},
		{"AGY-02", false, true, true, true, "agy"},
		{"GRK-3", false, true, true, true, "grok"},
		{"QWN-100000", false, true, true, true, "qwen"},
		{"HUM-17", false, false, false, true, ""},
		{"LGC-0", false, false, false, true, ""},
		{"cle-1", false, false, false, false, ""},
		{"", false, false, false, false, ""},
	}
	for _, c := range cases {
		if IsNew(c.id) != c.isNew || IsLegacy(c.id) != c.legacy || IsAgent(c.id) != c.agent ||
			IsParticipant(c.id) != c.part || Kind(c.id) != c.kind {
			t.Errorf("%q: new=%v legacy=%v agent=%v participant=%v kind=%q; want %v %v %v %v %q", c.id,
				IsNew(c.id), IsLegacy(c.id), IsAgent(c.id), IsParticipant(c.id), Kind(c.id),
				c.isNew, c.legacy, c.agent, c.part, c.kind)
		}
	}
}

func TestAtBox(t *testing.T) {
	for s, want := range map[string]bool{
		"c-004@box-desk": true, "CLE-001@sat": true, "c-004": false,
		"c-004@Box": false, "c-004@": false, "@box": false,
	} {
		if IsAtBox(s) != want {
			t.Errorf("IsAtBox(%q) = %v, want %v", s, !want, want)
		}
	}
	if Kind("a-004@box-desk") != "agy" || Kind("m-004@box-desk") != "mistral" || !IsAtBox("m-004@box-desk") {
		t.Errorf("Kind of an @box id")
	}
}

func TestNormalize(t *testing.T) {
	for in, want := range map[string]string{
		"C-004": "c-004", " c-004 ": "c-004", "Q-123@box-a": "q-123@box-a",
		"CLE-7": "CLE-7", "HUM-17": "HUM-17",
		"U-004": "u-004", "O-004@sat": "o-004@sat", "D-004": "D-004", "X-004": "X-004",
	} {
		if got := Normalize(in); got != want {
			t.Errorf("Normalize(%q) = %q, want %q", in, got, want)
		}
	}
}

func table(m map[string]string) Lookup {
	t := Table{}
	for k, v := range m {
		id, box := SplitAtBox(k)
		t[[2]string{id, box}] = v
	}
	return t.Lookup
}

func TestTableKeyedOnBox(t *testing.T) {
	tb := Table{{"CLE-7", "box-a"}: "c-004", {"CLE-7", "box-b"}: "c-009", {"CLE-8", "box-a"}: "c-005"}
	if n, ok := tb.Lookup("CLE-7", "box-b"); !ok || n != "c-009" {
		t.Errorf("exact box: %q %v", n, ok)
	}
	if _, ok := tb.Lookup("CLE-7", ""); ok {
		t.Error("a bare id with two rows must not pick one")
	}
	if n, ok := tb.Lookup("CLE-8", ""); !ok || n != "c-005" {
		t.Errorf("a bare id with one row: %q %v", n, ok)
	}
	if _, ok := tb.Lookup("CLE-8", "box-b"); ok {
		t.Error("another box's row answered")
	}
	got, err := ResolveOn("CLE-7", "box-b", tb.Lookup)
	if err != nil || got != "c-009" {
		t.Errorf("ResolveOn: %q %v", got, err)
	}
}

func TestResolveBeforeDeadline(t *testing.T) {
	pin(t, LegacyUntil)
	lk := table(map[string]string{"CLE-77952@box-sat": "c-004"})
	for in, want := range map[string]string{
		"CLE-77952":         "c-004",
		"CLE-77952@box-sat": "c-004@box-sat",
		"CLE-1":             "CLE-1", // no alias row: accepted as itself (FR-002)
		"C-005":             "c-005",
		"HUM-17":            "HUM-17",
	} {
		got, err := Resolve(in, lk)
		if err != nil || got != want {
			t.Errorf("Resolve(%q) = %q, %v; want %q", in, got, err, want)
		}
	}
	if got, err := Resolve("CLE-77952", nil); err != nil || got != "CLE-77952" {
		t.Errorf("nil lookup: %q, %v", got, err)
	}
}

func TestResolveAfterDeadlineRefuses(t *testing.T) {
	pin(t, LegacyUntil.Add(time.Second))
	lk := table(map[string]string{"CLE-77952@box-sat": "c-004"})
	_, err := Resolve("CLE-77952", lk)
	var re *RetiredError
	if !errors.As(err, &re) || err.Error() != "CLE-77952 is retired as an id; use c-004" {
		t.Fatalf("after the deadline: %v", err)
	}
	if err := Check("GRK-9@box-a", lk); err == nil || err.Error() != "GRK-9 is retired as an id; use g-NNN" {
		t.Fatalf("no alias: %v", err)
	}
	for _, ok := range []string{"c-004", "HUM-17", "c-004@box-a", "LGC-0"} {
		if err := Check(ok, lk); err != nil {
			t.Errorf("%q refused after the deadline: %v", ok, err)
		}
	}
}

func TestNumberAndLetter(t *testing.T) {
	if Number("CLE-123") != "123" || Number("nodash") != "" {
		t.Error("Number")
	}
	if Letter("AGY-1") != 'a' || Letter("QWN-1") != 'q' || Letter("GRK-1") != 'g' || Letter("CLE-1") != 'c' {
		t.Error("Letter")
	}
}

func TestSplitAtBox(t *testing.T) {
	for in, want := range map[string][2]string{
		"c-004@box-a": {"c-004", "box-a"}, "c-004": {"c-004", ""}, "": {"", ""},
		"c-004@": {"c-004", ""}, "@box-a": {"", "box-a"}, "c-004@box-a@x": {"c-004", "box-a@x"},
	} {
		if id, box := SplitAtBox(in); id != want[0] || box != want[1] {
			t.Errorf("SplitAtBox(%q) = %q, %q, want %q, %q", in, id, box, want[0], want[1])
		}
	}
}

// The responder replaced RSP-01 at the cutoff: Responder is a new-grammar id,
// and both it and the stored RSP-* form count as the responder. CONTROL: any
// other agent, and a participant with another prefix, does not.
func TestIsResponder(t *testing.T) {
	if !IsNew(Responder) {
		t.Fatalf("Responder %q is not a new-grammar agent id", Responder)
	}
	for _, id := range []string{Responder, "RSP-01", "RSP-7"} {
		if !IsResponder(id) {
			t.Errorf("IsResponder(%q) = false", id)
		}
	}
	for _, id := range []string{"c-004", "c-685", "OPS-01", "HUM-10", ""} {
		if IsResponder(id) {
			t.Errorf("IsResponder(%q) = true", id)
		}
	}
}

// SPL-1685: a role seat is 001-003 in every vendor letter, with or without a
// box, and its legacy form; the id a vendor runs a seat as round-trips Kind.
// TestRoleSeatIDs: the list is exactly what IsRoleSeat names, over every vendor
// letter and every three-letter legacy code.
func TestRoleSeatIDs(t *testing.T) {
	var want []string
	add := func(prefix string) {
		for _, n := range []string{"000", "001", "002", "003", "004", "1", "0001"} {
			if id := prefix + "-" + n; IsRoleSeat(id) {
				want = append(want, id)
			}
		}
	}
	for a := 'A'; a <= 'Z'; a++ {
		add(string(a))
		add(string(a + 'a' - 'A'))
		for b := 'A'; b <= 'Z'; b++ {
			for c := 'A'; c <= 'Z'; c++ {
				add(string([]rune{a, b, c}))
			}
		}
	}
	slices.Sort(want)
	if got := RoleSeatIDs(); len(got) == 0 || !slices.Equal(got, want) {
		t.Errorf("RoleSeatIDs() = %v, IsRoleSeat names %v", got, want)
	}
}

func TestRoleSeat(t *testing.T) {
	for _, l := range []string{"a", "c", "g", "m", "q"} {
		for _, n := range []string{"001", "002", "003"} {
			for _, id := range []string{l + "-" + n, l + "-" + n + "@box-a"} {
				if !IsRoleSeat(id) {
					t.Errorf("IsRoleSeat(%q) = false, want true", id)
				}
			}
		}
	}
	for _, id := range []string{"CLE-001", "GRK-002@box-a"} {
		if !IsRoleSeat(id) {
			t.Errorf("IsRoleSeat(%q) (legacy) = false, want true", id)
		}
	}
	for _, id := range []string{"c-000", "c-004", "g-422", "x-001", "HUM-001", "CLE-0011", "", "c-01"} {
		if IsRoleSeat(id) {
			t.Errorf("IsRoleSeat(%q) = true, want false", id)
		}
	}
	for kind, want := range map[string]string{"claude": "c-001", "grok": "g-001", "agy": "a-001", "mistral": "m-001", "qwen": "q-001"} {
		got := RoleSeatID(kind, 1)
		if got != want || Kind(got) != kind {
			t.Errorf("RoleSeatID(%q, 1) = %q (kind %q), want %q", kind, got, Kind(got), want)
		}
	}
	if got := RoleSeatID("grok", 3); got != "g-003" {
		t.Errorf("RoleSeatID(grok, 3) = %q, want g-003", got)
	}
	for _, c := range []struct {
		kind string
		n    int
	}{{"grok", 0}, {"grok", 4}, {"x", 1}} {
		if got := RoleSeatID(c.kind, c.n); got != "" {
			t.Errorf("RoleSeatID(%q, %d) = %q, want empty", c.kind, c.n, got)
		}
	}
}

// TestCursorCodexSeats: u- and o- (spec 161) carry role seats like every
// vendor letter (section 3.1), and RoleSeatID names them.
func TestCursorCodexSeats(t *testing.T) {
	for kind, want := range map[string]string{"cursor": "u-001", "codex": "o-003"} {
		n := 1
		if kind == "codex" {
			n = 3
		}
		if got := RoleSeatID(kind, n); got != want || !IsRoleSeat(want+"@sat") {
			t.Errorf("RoleSeatID(%q, %d) = %q, IsRoleSeat(%q) = %v; want %q, true", kind, n, got, want, IsRoleSeat(want), want)
		}
	}
	if IsRoleSeat("x-001") || IsRoleSeat("d-002") {
		t.Errorf("x-001 / d-002 are no role seats: no such letter")
	}
}

// TestRetired: a legacy agent id past the deadline, and nothing else.
func TestRetired(t *testing.T) {
	pin(t, LegacyUntil.Add(time.Second))
	for _, c := range []struct {
		id   string
		want bool
	}{
		{"CLE-100006", true}, {"AGY-4444", true}, {"GRK-1", true}, {"QWN-04", true},
		{"c-004", false}, {"HUM-10", false}, {"BOX-0", false}, {"ORC-1", false}, {"CLE-1@box-b", false}, {"", false},
	} {
		if got := Retired(c.id); got != c.want {
			t.Errorf("Retired(%q) = %v past the deadline, want %v", c.id, got, c.want)
		}
	}
	pin(t, LegacyUntil) // CONTROL: the same id is not retired yet
	if Retired("CLE-100006") {
		t.Error("Retired(CLE-100006) = true at the deadline, want false")
	}
}
