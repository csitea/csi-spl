package store

import (
	"context"
	"testing"
	"time"
)

// SPL-7077 on memory and Postgres (when SPOOL_TEST_PG_DSN is set):
// ListIssuesWithArchived / ListIssueSheetWithArchived include archived rows
// (with ArchivedAt stamped) and exclude deleted rows, while ListIssues /
// ListIssueSheet keep returning live rows only.
func TestListIssuesWithArchived(t *testing.T) {
	type archivedLister interface {
		ListIssuesWithArchived(ctx context.Context, tenant string) ([]Issue, error)
		ListIssueSheetWithArchived(ctx context.Context, tenant string) ([]Issue, error)
	}
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Second)
			is := s.(Issues)
			al, ok := s.(archivedLister)
			if !ok {
				t.Fatalf("%s does not implement ListIssuesWithArchived / ListIssueSheetWithArchived", name)
			}
			tn := uid("arch-")
			if err := s.CreateTenant(ctx, Tenant{ID: tn, RootPubKey: pubkey()}); err != nil {
				t.Fatal(err)
			}
			mk := func(title, kind string, parent int) Issue {
				t.Helper()
				i, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tn, Title: title,
					Description: "desc " + title, Kind: kind, Parent: parent, Status: IssueTodo, TaskID: uuid4(), CreatedBy: "HUM-1"}, now)
				if err != nil {
					t.Fatalf("create %s: %v", title, err)
				}
				return i
			}
			epic := mk("Epic", IssueKindEpic, 0)
			live := mk("Live", "", epic.Number)
			arch := mk("Arch", "", epic.Number)
			gone := mk("Gone", "", epic.Number)

			archTime := now.Add(time.Minute)
			if _, _, err := is.ArchiveIssue(ctx, tn, arch.Number, "HUM-1", archTime, false); err != nil {
				t.Fatal(err)
			}
			if _, err := is.DeleteIssue(ctx, tn, gone.Number, "HUM-1", now.Add(2*time.Minute)); err != nil {
				t.Fatal(err)
			}

			def, err := is.ListIssues(ctx, tn)
			if err != nil || len(def) != 2 {
				t.Fatalf("ListIssues: %d %v", len(def), err)
			}

			all, err := al.ListIssuesWithArchived(ctx, tn)
			if err != nil || len(all) != 3 {
				t.Fatalf("ListIssuesWithArchived: got %d want 3 err=%v", len(all), err)
			}
			byNum := map[int]Issue{}
			for _, i := range all {
				byNum[i.Number] = i
			}
			if _, ok := byNum[gone.Number]; ok {
				t.Fatalf("deleted issue %d returned by ListIssuesWithArchived", gone.Number)
			}
			if byNum[live.Number].ArchivedAt != nil {
				t.Fatalf("live issue has ArchivedAt=%v", byNum[live.Number].ArchivedAt)
			}
			if byNum[arch.Number].ArchivedAt == nil || !byNum[arch.Number].ArchivedAt.Equal(archTime) {
				t.Fatalf("archived issue ArchivedAt=%v want %v", byNum[arch.Number].ArchivedAt, archTime)
			}

			sheet, err := al.ListIssueSheetWithArchived(ctx, tn)
			if err != nil || len(sheet) != 3 {
				t.Fatalf("ListIssueSheetWithArchived: got %d want 3 err=%v", len(sheet), err)
			}
			var foundArch bool
			for _, i := range sheet {
				if i.Number == arch.Number {
					foundArch = i.ArchivedAt != nil
				}
			}
			if !foundArch {
				t.Fatalf("ListIssueSheetWithArchived missing ArchivedAt on %d", arch.Number)
			}

			if _, _, err := is.UnarchiveIssue(ctx, tn, arch.Number, "HUM-1", now.Add(3*time.Minute), false); err != nil {
				t.Fatal(err)
			}
			after, err := al.ListIssuesWithArchived(ctx, tn)
			if err != nil || len(after) != 3 {
				t.Fatalf("after unarchive: %d %v", len(after), err)
			}
			for _, i := range after {
				if i.Number == arch.Number && i.ArchivedAt != nil {
					t.Fatalf("unarchived issue still has ArchivedAt=%v", i.ArchivedAt)
				}
			}
		})
	}
}
