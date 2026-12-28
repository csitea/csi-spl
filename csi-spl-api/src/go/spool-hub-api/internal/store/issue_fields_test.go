package store

import (
	"context"
	"testing"
	"time"
)

// SPL-9355, spec 135 section 14, row P2-02: the store reads and writes the 11
// issue fields (rdb 0434), on both drivers. A create that gives none of them
// reads IssueFieldUnset 11 times; a blank one is stored as IssueFieldUnset; a
// patch writes only the fields it names, and every read carries them.
//
// Red control: without fillIssueFields in checkIssue a create on Memory reads
// "" 11 times, and a blank patch value is stored "" on both drivers.

func issueFieldValues(i Issue) map[string]string {
	out := map[string]string{}
	for n, p := range i.IssueFields.ptrs() {
		out[IssueFieldNames[n]] = *p
	}
	return out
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
			created, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: a, Title: "none", TaskID: uuid4(), CreatedBy: "HUM-1"}, now)
			if err != nil {
				t.Fatal(err)
			}
			got, err := is.GetIssue(ctx, a, created.Number)
			if err != nil {
				t.Fatal(err)
			}
			for _, i := range []Issue{created, got} {
				for f, v := range issueFieldValues(i) {
					if v != IssueFieldUnset {
						t.Errorf("create without fields: %s = %q, want %q", f, v, IssueFieldUnset)
					}
				}
			}
			why, blank := "why: it matters", "  "
			p := IssuePatch{Fields: IssueFieldsPatch{AttrContext: &why, DodReview: &blank}}
			if p.Empty() {
				t.Fatal("a patch of fields only reads Empty")
			}
			if _, err := is.UpdateIssue(ctx, a, created.Number, IssuePatch{Fields: IssueFieldsPatch{DodReview: &why}}, "HUM-1", now); err != nil {
				t.Fatal(err)
			}
			if _, err := is.UpdateIssue(ctx, a, created.Number, p, "HUM-1", now.Add(time.Minute)); err != nil {
				t.Fatal(err)
			}
			got, err = is.GetIssue(ctx, a, created.Number)
			if err != nil {
				t.Fatal(err)
			}
			want := map[string]string{}
			for _, f := range IssueFieldNames {
				want[f] = IssueFieldUnset
			}
			want["attr_context"] = why // dod_review: set, then blanked back to unset
			for f, v := range issueFieldValues(got) {
				if v != want[f] {
					t.Errorf("after patch: %s = %q, want %q", f, v, want[f])
				}
			}
			list, err := is.ListIssues(ctx, a)
			if err != nil || len(list) != 1 || list[0].AttrContext != why {
				t.Fatalf("list: %+v %v", list, err)
			}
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
