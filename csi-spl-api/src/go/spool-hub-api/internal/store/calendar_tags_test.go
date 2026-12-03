package store

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strings"
	"testing"
	"time"
)

// specs/097 section 11, build row T2 (SPL-5883): the tag catalogue, an
// event's ordered tag_ids, and a tag delete that strips the id from every
// event of the workspace, trashed and exception rows too, on Memory and
// Postgres (rdb 0296).

func calTag(name, color string) CalendarTag {
	return CalendarTag{Name: name, Color: color, CreatedBy: calOwner}
}

// calTagNames is the catalogue as "name:color@position" in its order.
func calTagNames(t *testing.T, ct CalendarTags, tid string) string {
	t.Helper()
	tags, err := ct.ListCalendarTags(context.Background(), tid)
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, g := range tags {
		out = append(out, fmt.Sprintf("%s:%s@%d", g.Name, g.Color, g.Position))
	}
	return strings.Join(out, " ")
}

func mustCalTag(t *testing.T, ct CalendarTags, tid, name, color string) CalendarTag {
	t.Helper()
	g, err := ct.CreateCalendarTag(context.Background(), tid, calTag(name, color), calT0)
	if err != nil || !calendarTagIDRe.MatchString(g.ID) {
		t.Fatalf("create tag %s: %+v %v", name, g, err)
	}
	return g
}

func TestCalendarTagsCatalogue(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ct := st.(CalendarTags)
			a, b := newTenant(t, st), newTenant(t, st)
			if tags, err := ct.ListCalendarTags(ctx, a); err != nil || tags == nil || len(tags) != 0 {
				t.Fatalf("empty catalogue: %#v %v", tags, err)
			}
			travel := mustCalTag(t, ct, a, " Travel ", "peacock")
			standup := mustCalTag(t, ct, a, "standup", "sage")
			mustCalTag(t, ct, a, "focus", "grape")
			if got := calTagNames(t, ct, a); got != "Travel:peacock@0 standup:sage@1 focus:grape@2" {
				t.Fatalf("new tags go last, name trimmed: %s", got)
			}
			for what, in := range map[string]CalendarTag{
				"empty name": calTag("  ", "sage"), "long name": calTag(strings.Repeat("x", 41), "sage"),
				"colour": calTag("hex", "#ff0000"), "creator": {Name: "x", Color: "sage"},
			} {
				if _, err := ct.CreateCalendarTag(ctx, a, in, calT0); !errors.Is(err, ErrInvalidCalendarTag) {
					t.Fatalf("%s: %v", what, err)
				}
			}
			if _, err := ct.CreateCalendarTag(ctx, a, calTag("TRAVEL", "tomato"), calT0); !errors.Is(err, ErrCalendarTagExists) {
				t.Fatalf("same name, other case: %v", err)
			}
			if _, err := ct.UpdateCalendarTag(ctx, a, standup.ID, CalendarTagPatch{Name: calPtr("travel")}, calT0); !errors.Is(err, ErrCalendarTagExists) {
				t.Fatalf("rename onto another tag: %v", err)
			}
			// another workspace may use the name; it never sees A's tags
			mustCalTag(t, ct, b, "travel", "banana")
			if got := calTagNames(t, ct, b); got != "travel:banana@0" {
				t.Fatalf("B's catalogue: %s", got)
			}
			if _, err := ct.UpdateCalendarTag(ctx, b, travel.ID, CalendarTagPatch{Name: calPtr("B")}, calT0); !errors.Is(err, ErrNotFound) {
				t.Fatalf("B renames A's tag: %v", err)
			}
			if _, _, err := ct.DeleteCalendarTag(ctx, b, travel.ID); !errors.Is(err, ErrNotFound) {
				t.Fatalf("B deletes A's tag: %v", err)
			}
			later := calT0.Add(time.Hour)
			got, err := ct.UpdateCalendarTag(ctx, a, travel.ID, CalendarTagPatch{Name: calPtr("Trips"), Color: calPtr("tomato")}, later)
			if err != nil || got.Name != "Trips" || got.Color != "tomato" || !got.UpdatedAt.Equal(later) || !got.CreatedAt.Equal(calT0) {
				t.Fatalf("rename and recolour: %+v %v", got, err)
			}
			last := 99
			if _, err := ct.UpdateCalendarTag(ctx, a, travel.ID, CalendarTagPatch{Position: &last}, calT0); err != nil {
				t.Fatal(err)
			}
			if got := calTagNames(t, ct, a); got != "standup:sage@0 focus:grape@1 Trips:tomato@2" {
				t.Fatalf("move past the end goes last, renumbered: %s", got)
			}
			first := 0
			if _, err := ct.UpdateCalendarTag(ctx, a, travel.ID, CalendarTagPatch{Position: &first}, calT0); err != nil {
				t.Fatal(err)
			}
			if got := calTagNames(t, ct, a); got != "Trips:tomato@0 standup:sage@1 focus:grape@2" {
				t.Fatalf("move to first: %s", got)
			}
			if _, err := ct.UpdateCalendarTag(ctx, a, "0badc0de", CalendarTagPatch{Name: calPtr("x")}, calT0); !errors.Is(err, ErrNotFound) {
				t.Fatalf("unknown id: %v", err)
			}
		})
	}
}

// At most calendarTagsMax tags per workspace (spec 11.3, too_many_tags).
func TestCalendarTagsLimit(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ct := st.(CalendarTags)
			tid := newTenant(t, st)
			for i := range calendarTagsMax {
				mustCalTag(t, ct, tid, fmt.Sprintf("t%03d", i), "sage")
			}
			if _, err := ct.CreateCalendarTag(ctx, tid, calTag("one more", "sage"), calT0); !errors.Is(err, ErrTooManyCalendarTags) {
				t.Fatalf("tag %d: %v", calendarTagsMax+1, err)
			}
		})
	}
}

// An event's tag_ids: the order sent is the order kept, a repeated id is
// dropped (the first one stays), nil on a patch keeps the list, [] clears it.
func TestCalendarEventTagIDs(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			cal := st.(Calendar)
			tid := newTenant(t, st)
			x, y, z := "0000000a", "0000000b", "0000000c"
			in := calEvent("tagged")
			in.TagIDs = []string{y, x, y, z, x}
			e, err := cal.CreateCalendarEvent(ctx, tid, in, calT0)
			if err != nil || !slices.Equal(e.TagIDs, []string{y, x, z}) {
				t.Fatalf("order kept, duplicate dropped: %v %v", e.TagIDs, err)
			}
			if got, err := cal.GetCalendarEvent(ctx, tid, calOwner, e.ID); err != nil || !slices.Equal(got.TagIDs, []string{y, x, z}) {
				t.Fatalf("read back: %v %v", got.TagIDs, err)
			}
			if plain, err := cal.CreateCalendarEvent(ctx, tid, calEvent("plain"), calT0); err != nil || plain.TagIDs == nil || len(plain.TagIDs) != 0 {
				t.Fatalf("untagged event reads []: %#v %v", plain.TagIDs, err)
			}
			got, err := cal.UpdateCalendarEvent(ctx, tid, calOwner, e.ID, CalendarPatch{TagIDs: &[]string{z, y, z}}, calT0)
			if err != nil || !slices.Equal(got.TagIDs, []string{z, y}) {
				t.Fatalf("patch reorders: %v %v", got.TagIDs, err)
			}
			if got, err = cal.UpdateCalendarEvent(ctx, tid, calOwner, e.ID, CalendarPatch{Title: calPtr("t")}, calT0); err != nil || !slices.Equal(got.TagIDs, []string{z, y}) {
				t.Fatalf("nil keeps the list: %v %v", got.TagIDs, err)
			}
			if got, err = cal.UpdateCalendarEvent(ctx, tid, calOwner, e.ID, CalendarPatch{TagIDs: &[]string{}}, calT0); err != nil || len(got.TagIDs) != 0 {
				t.Fatalf("[] clears: %v %v", got.TagIDs, err)
			}
			eleven := make([]string, 0, 11)
			for i := range 11 {
				eleven = append(eleven, fmt.Sprintf("%08x", i))
			}
			for what, ids := range map[string][]string{"11 tags": eleven, "shape": {"Not-Hex!"}} {
				bad := calEvent("bad")
				bad.TagIDs = ids
				if _, err := cal.CreateCalendarEvent(ctx, tid, bad, calT0); !errors.Is(err, ErrInvalidCalendarEvent) {
					t.Fatalf("%s: %v", what, err)
				}
			}
		})
	}
}

// A series' tags reach its occurrences, and scope=all moves an exception that
// kept the series' tags (spec 11.3 Recurrence, the 4.4 rule).
func TestCalendarSeriesTagIDs(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			cal := st.(Calendar)
			tid := newTenant(t, st)
			in := calAC04()
			in.TagIDs = []string{"0000000a"}
			s, err := cal.CreateCalendarEvent(ctx, tid, in, calT0)
			if err != nil {
				t.Fatal(err)
			}
			occ := s.ID + "_20261021T060000Z"
			if _, err := cal.UpdateCalendarEvent(ctx, tid, calOwner, occ, CalendarPatch{Title: calPtr("moved"), Scope: CalendarScopeThis}, calT0); err != nil {
				t.Fatal(err)
			}
			both := []string{"0000000b", "0000000a"}
			if _, err := cal.UpdateCalendarEvent(ctx, tid, calOwner, s.ID, CalendarPatch{TagIDs: &both, Scope: CalendarScopeAll}, calT0); err != nil {
				t.Fatal(err)
			}
			for _, e := range calList(t, cal, tid) {
				if !slices.Equal(e.TagIDs, both) {
					t.Fatalf("%s %s: %v", e.Title, e.StartsAt, e.TagIDs)
				}
			}
		})
	}
}

// A tag delete strips the id from every event row of its workspace: a live
// event, a trashed one, a series and its exception row; the other tags keep
// their order; another workspace's rows are not touched. The answer counts
// the stripped rows.
func TestCalendarTagDeleteStrips(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			cal, ct := st.(Calendar), st.(CalendarTags)
			a, b := newTenant(t, st), newTenant(t, st)
			x, y := mustCalTag(t, ct, a, "x", "sage").ID, mustCalTag(t, ct, a, "y", "grape").ID
			mk := func(tid string, e CalendarEvent, ids ...string) CalendarEvent {
				e.TagIDs = ids
				out, err := cal.CreateCalendarEvent(ctx, tid, e, calT0)
				if err != nil {
					t.Fatal(err)
				}
				return out
			}
			live := mk(a, calEvent("live"), y, x)
			trashed := mk(a, calEvent("trashed"), x, y)
			if _, err := cal.TrashCalendarEvent(ctx, a, calOwner, trashed.ID, time.Time{}, calT0); err != nil {
				t.Fatal(err)
			}
			other := mk(a, calEvent("other"), y)
			series := mk(a, calAC04(), x)
			occ := series.ID + "_20261021T060000Z"
			if _, err := cal.UpdateCalendarEvent(ctx, a, calOwner, occ, CalendarPatch{Title: calPtr("moved"), Scope: CalendarScopeThis}, calT0); err != nil {
				t.Fatal(err)
			}
			elsewhere := mk(b, calEvent("B"), x)
			tags, err := ct.ListCalendarTags(ctx, a)
			if err != nil || len(tags) != 2 || tags[0].Events != 2 || tags[1].Events != 2 {
				t.Fatalf("live events per tag (x: live + series; y: live + other): %+v %v", tags, err)
			}
			gone, n, err := ct.DeleteCalendarTag(ctx, a, x)
			if err != nil || gone.ID != x || gone.Name != "x" {
				t.Fatalf("delete: %+v %v", gone, err)
			}
			if n != 4 {
				t.Fatalf("stripped %d rows, want 4 (live, trashed, series, exception)", n)
			}
			for _, e := range calList(t, cal, a) {
				want := []string{y}
				if e.RecurringEventID != "" || e.RRule != "" {
					want = []string{}
				}
				if !slices.Equal(e.TagIDs, want) {
					t.Fatalf("%s %s: %v, want %v", e.Title, e.StartsAt, e.TagIDs, want)
				}
			}
			if got, _ := cal.GetCalendarEvent(ctx, a, calOwner, other.ID); !slices.Equal(got.TagIDs, []string{y}) {
				t.Fatalf("other: %v", got.TagIDs)
			}
			back, err := cal.RestoreCalendarEvent(ctx, a, calOwner, trashed.ID)
			if err != nil || !slices.Equal(back.TagIDs, []string{y}) {
				t.Fatalf("the trashed row, restored: %v %v", back.TagIDs, err)
			}
			if got, _ := cal.GetCalendarEvent(ctx, a, calOwner, live.ID); !slices.Equal(got.TagIDs, []string{y}) {
				t.Fatalf("live: %v", got.TagIDs)
			}
			if got, _ := cal.GetCalendarEvent(ctx, b, calOwner, elsewhere.ID); !slices.Equal(got.TagIDs, []string{x}) {
				t.Fatalf("B's event lost the id: %v", got.TagIDs)
			}
			if _, _, err := ct.DeleteCalendarTag(ctx, a, x); !errors.Is(err, ErrNotFound) {
				t.Fatalf("second delete: %v", err)
			}
			if got := calTagNames(t, ct, a); got != "y:grape@1" {
				t.Fatalf("catalogue after delete: %s", got)
			}
		})
	}
}

// Until rdb 0296 reaches a database the catalogue reads empty, its writes
// are ErrCalendarUnavailable, and events read and write without tag_ids.
func TestCalendarTagsProbeMissing(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	t.Cleanup(func() { pg.calTags = seatsProbe{} })
	pg.calTags = seatsProbe{check: func(context.Context) (bool, error) { return false, nil }}
	if tags, err := pg.ListCalendarTags(ctx, tid); err != nil || len(tags) != 0 {
		t.Fatalf("list without 0296: %v %v", tags, err)
	}
	if _, err := pg.CreateCalendarTag(ctx, tid, calTag("x", "sage"), calT0); !errors.Is(err, ErrCalendarUnavailable) {
		t.Fatalf("create without 0296: %v", err)
	}
	in := calEvent("hub first")
	in.TagIDs = []string{"0000000a"}
	e, err := pg.CreateCalendarEvent(ctx, tid, in, calT0)
	if err != nil || len(e.TagIDs) != 0 {
		t.Fatalf("event without 0296: %v %v", e.TagIDs, err)
	}
	pg.calTags = seatsProbe{}
	if got, err := pg.GetCalendarEvent(ctx, tid, calOwner, e.ID); err != nil || len(got.TagIDs) != 0 {
		t.Fatalf("CONTROL read with 0296: %v %v", got.TagIDs, err)
	}
}
