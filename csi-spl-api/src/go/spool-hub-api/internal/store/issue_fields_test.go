package store

import (
	"context"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-9355, spec 135 section 14, row P2-02: the store reads and writes the 11
// issue fields (rdb 0434), on both drivers. A create that gives none of them
// reads IssueFieldUnset 11 times; a blank one is stored as IssueFieldUnset;
// a create and a patch that give all 11 distinct values read each back under
// its own name, from GetIssue, ListIssues and, on PostgreSQL, the column of
// that name.
//
// The expected values are written out per field name, and fieldsByName names
// each struct field by hand: nothing here shares the order of ptrs(),
// values(), IssueFieldNames, scanIssue, the INSERT or the UPDATE, so two
// swapped columns in any of them turn the test red.
//
// Red controls (one run each, SPOOL_TEST_PG_DSN set): AttrScope and
// AttrAcceptance swapped in scanIssue, in ptrs(), in the INSERT's or in the
// UPDATE's parameters; fillIssueFields taken out of checkIssue.

// fieldsByName is i's 11 fields under their column names, by hand.
func fieldsByName(i Issue) map[string]string {
	return map[string]string{
		"attr_context": i.AttrContext, "attr_scope": i.AttrScope, "attr_acceptance": i.AttrAcceptance,
		"attr_anchor": i.AttrAnchor, "attr_type": i.AttrType,
		"dod_ac": i.DodAC, "dod_review": i.DodReview, "dod_go": i.DodGo,
		"dod_checks": i.DodChecks, "dod_trace": i.DodTrace, "dod_deploy": i.DodDeploy,
	}
}

var createFields = map[string]string{
	"attr_context": "c-context", "attr_scope": "c-scope", "attr_acceptance": "c-acceptance",
	"attr_anchor": "c-anchor", "attr_type": "c-type",
	"dod_ac": "c-ac", "dod_review": "c-review", "dod_go": "c-go",
	"dod_checks": "c-checks", "dod_trace": "c-trace", "dod_deploy": "c-deploy",
}

var patchFields = map[string]string{
	"attr_context": "p-context", "attr_scope": "p-scope", "attr_acceptance": "p-acceptance",
	"attr_anchor": "p-anchor", "attr_type": "p-type",
	"dod_ac": "p-ac", "dod_review": "p-review", "dod_go": "p-go",
	"dod_checks": "p-checks", "dod_trace": "p-trace", "dod_deploy": "p-deploy",
}

func createIssueFields() IssueFields {
	return IssueFields{
		AttrContext: "c-context", AttrScope: "c-scope", AttrAcceptance: "c-acceptance",
		AttrAnchor: "c-anchor", AttrType: "c-type",
		DodAC: "c-ac", DodReview: "c-review", DodGo: "c-go",
		DodChecks: "c-checks", DodTrace: "c-trace", DodDeploy: "c-deploy",
	}
}

func patchIssueFields() IssueFieldsPatch {
	s := func(v string) *string { return &v }
	return IssueFieldsPatch{
		AttrContext: s("p-context"), AttrScope: s("p-scope"), AttrAcceptance: s("p-acceptance"),
		AttrAnchor: s("p-anchor"), AttrType: s("p-type"),
		DodAC: s("p-ac"), DodReview: s("p-review"), DodGo: s("p-go"),
		DodChecks: s("p-checks"), DodTrace: s("p-trace"), DodDeploy: s("p-deploy"),
	}
}

func unsetFields() map[string]string {
	out := map[string]string{}
	for f := range createFields {
		out[f] = IssueFieldUnset
	}
	return out
}

// assertFields compares got with want field by field, by name.
func assertFields(t *testing.T, step string, got, want map[string]string) {
	t.Helper()
	if len(got) != 11 || len(want) != 11 {
		t.Fatalf("%s: %d fields read, %d wanted", step, len(got), len(want))
	}
	for f, w := range want {
		if got[f] != w {
			t.Errorf("%s: %s = %q, want %q", step, f, got[f], w)
		}
	}
}

// pgFieldColumns reads the 11 columns of one issue by their names, so a swap
// that the write and the read make alike still shows on PostgreSQL.
func pgFieldColumns(t *testing.T, pg *Postgres, tenant string, number int) map[string]string {
	t.Helper()
	ctx := context.Background()
	cols := []string{"attr_context", "attr_scope", "attr_acceptance", "attr_anchor", "attr_type",
		"dod_ac", "dod_review", "dod_go", "dod_checks", "dod_trace", "dod_deploy"}
	vals := make([]string, len(cols))
	dst := make([]any, len(cols))
	for n := range vals {
		dst[n] = &vals[n]
	}
	if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT `+strings.Join(cols, ", ")+` FROM issues WHERE tenant_id = $1 AND number = $2`,
			tenant, number).Scan(dst...)
	}); err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for n, c := range cols {
		out[c] = vals[n]
	}
	return out
}

// assertIssueFields checks one issue's fields through every read the store has.
func assertIssueFields(t *testing.T, s Store, tenant string, number int, step string, want map[string]string) {
	t.Helper()
	ctx := context.Background()
	is := s.(Issues)
	got, err := is.GetIssue(ctx, tenant, number)
	if err != nil {
		t.Fatal(err)
	}
	assertFields(t, step+", GetIssue", fieldsByName(got), want)
	list, err := is.ListIssues(ctx, tenant)
	if err != nil {
		t.Fatal(err)
	}
	seen := false
	for _, i := range list {
		if i.Number == number {
			seen = true
			assertFields(t, step+", ListIssues", fieldsByName(i), want)
		}
	}
	if !seen {
		t.Fatalf("%s: ListIssues has no issue %d", step, number)
	}
	if pg, ok := s.(*Postgres); ok {
		assertFields(t, step+", columns", pgFieldColumns(t, pg, tenant, number), want)
	}
}

func TestIssueFieldsStore(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Second)
			is := s.(Issues)
			a := uid("ifs-")
			if err := s.CreateTenant(ctx, Tenant{ID: a, RootPubKey: pubkey()}); err != nil {
				t.Fatal(err)
			}
			// none given: 11 times "to be defined"
			none, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "none", TaskID: uuid4(), CreatedBy: "HUM-1"}, now)
			if err != nil {
				t.Fatal(err)
			}
			assertFields(t, "create without fields", fieldsByName(none), unsetFields())
			assertIssueFields(t, s, a, none.Number, "create without fields", unsetFields())

			// all 11 given, each its own value; then all 11 patched to others
			all, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "all", TaskID: uuid4(), CreatedBy: "HUM-1",
				IssueFields: createIssueFields()}, now)
			if err != nil {
				t.Fatal(err)
			}
			assertFields(t, "create", fieldsByName(all), createFields)
			assertIssueFields(t, s, a, all.Number, "create", createFields)
			p := IssuePatch{Fields: patchIssueFields()}
			if p.Empty() {
				t.Fatal("a patch of fields only reads Empty")
			}
			out, err := is.UpdateIssue(ctx, a, all.Number, p, "HUM-1", now.Add(time.Minute))
			if err != nil {
				t.Fatal(err)
			}
			assertFields(t, "patch", fieldsByName(out), patchFields)
			assertIssueFields(t, s, a, all.Number, "patch", patchFields)

			// a blank value is stored as "to be defined"; a nil one stays
			blank := "  "
			if _, err := is.UpdateIssue(ctx, a, all.Number, IssuePatch{Fields: IssueFieldsPatch{DodReview: &blank}}, "HUM-1", now.Add(2*time.Minute)); err != nil {
				t.Fatal(err)
			}
			want := map[string]string{}
			for f, v := range patchFields {
				want[f] = v
			}
			want["dod_review"] = IssueFieldUnset
			assertIssueFields(t, s, a, all.Number, "blank patch", want)
		})
	}
}

// TestIssueFieldsMemoryHistory: issueChanges names a changed field with no
// values, as it does description (the twin of the P2-01b trigger).
func TestIssueFieldsMemoryHistory(t *testing.T) {
	was := Issue{IssueFields: IssueFields{AttrScope: "a"}}
	now := was
	now.AttrScope = "b"
	evs := issueChanges(was, now)
	if len(evs) != 1 || evs[0].Field != "attr_scope" || evs[0].Old != nil || evs[0].New != nil {
		t.Fatalf("history: %+v", evs)
	}
}

// TestIssueFieldsHistoryAgree (spec 135 section 14.6, row P2-02): the same
// changes of the fields give the same history rows on PostgreSQL (the
// trigger of rdb 0438) and in Memory (issueChanges): one 'changed' row per
// changed field, in the trigger's order, after title, no values; a patch
// that changes nothing (the same values, or a blank on an unset field) adds
// no row.
func TestIssueFieldsHistoryAgree(t *testing.T) {
	want := []string{
		"0s HUM-1 created",
		"1m0s HUM-2 changed title first->second",
		"1m0s HUM-2 changed attr_context ->",
		"1m0s HUM-2 changed attr_scope ->",
		"1m0s HUM-2 changed attr_acceptance ->",
		"1m0s HUM-2 changed attr_anchor ->",
		"1m0s HUM-2 changed attr_type ->",
		"1m0s HUM-2 changed dod_ac ->",
		"1m0s HUM-2 changed dod_review ->",
		"1m0s HUM-2 changed dod_go ->",
		"1m0s HUM-2 changed dod_checks ->",
		"1m0s HUM-2 changed dod_trace ->",
		"1m0s HUM-2 changed dod_deploy ->",
		"3m0s HUM-4 changed dod_go ->",
	}
	byDriver := map[string][]string{}
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			t0 := time.Now().UTC().Truncate(time.Second).Add(-time.Hour)
			at := func(m int) time.Time { return t0.Add(time.Duration(m) * time.Minute) }
			is, hs := s.(Issues), s.(IssueHistories)
			a := uid("ifh-")
			if err := s.CreateTenant(ctx, Tenant{ID: a, RootPubKey: pubkey()}); err != nil {
				t.Fatal(err)
			}
			one, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "first", TaskID: uuid4(), CreatedBy: "HUM-1"}, at(0))
			if err != nil {
				t.Fatal(err)
			}
			title := "second"
			if _, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Title: &title, Fields: patchIssueFields()}, "HUM-2", at(1)); err != nil {
				t.Fatal(err)
			}
			// the same 11 values again: no row
			if _, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Fields: patchIssueFields()}, "HUM-3", at(2)); err != nil {
				t.Fatal(err)
			}
			goNow := "p-go-2"
			if _, err := is.UpdateIssue(ctx, a, one.Number, IssuePatch{Fields: IssueFieldsPatch{DodGo: &goNow}}, "HUM-4", at(3)); err != nil {
				t.Fatal(err)
			}
			// a blank on an unset field stays "to be defined": no row
			other, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "other", TaskID: uuid4(), CreatedBy: "HUM-1"}, at(0))
			if err != nil {
				t.Fatal(err)
			}
			blank := ""
			if _, err := is.UpdateIssue(ctx, a, other.Number, IssuePatch{Fields: IssueFieldsPatch{AttrType: &blank}}, "HUM-6", at(5)); err != nil {
				t.Fatal(err)
			}
			lines := historyLines(t, hs, a, one.Number, t0)
			if !reflect.DeepEqual(lines, want) {
				t.Errorf("history:\n got %q\nwant %q", lines, want)
			}
			if got := historyLines(t, hs, a, other.Number, t0); !reflect.DeepEqual(got, []string{"0s HUM-1 created"}) {
				t.Errorf("a blank on an unset field: history %q, want only the create", got)
			}
			byDriver[name] = lines
		})
	}
	if m, p := byDriver["memory"], byDriver["postgres"]; p != nil && !reflect.DeepEqual(m, p) {
		t.Errorf("the histories differ:\n memory   %q\n postgres %q", m, p)
	}
}

// historyLines renders an issue's history as "<offset> <actor> <event>
// [<field> <old>-><new>]" lines; a row of one of the 11 fields never
// carries a value.
func historyLines(t *testing.T, hs IssueHistories, tenant string, number int, t0 time.Time) []string {
	t.Helper()
	evs, err := hs.IssueHistory(context.Background(), tenant, number, IssueHistoryReader{})
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, e := range evs {
		l := e.At.Sub(t0).String() + " " + e.Actor + " " + e.Event
		if e.Field != "" {
			field := strings.HasPrefix(e.Field, "attr_") || strings.HasPrefix(e.Field, "dod_")
			if field && (e.Old != nil || e.New != nil) {
				t.Errorf("history row of %s carries a value: %q -> %q", e.Field, deref(e.Old), deref(e.New))
			}
			l += " " + e.Field + " " + deref(e.Old) + "->" + deref(e.New)
		}
		out = append(out, l)
	}
	return out
}
