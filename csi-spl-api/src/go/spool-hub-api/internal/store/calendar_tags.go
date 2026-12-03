package store

import (
	"context"
	"errors"
	"fmt"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

// Event tags with colours (specs/097 section 11, SPL-5883, build row T2; rdb
// 0296 calendar_tags and calendar_events.tag_ids). A workspace keeps its own
// catalogue: each tag has a name (unique ignoring case), one of the 11
// calendar palette colours and a position. An event carries an ordered list
// of tag ids (CalendarEvent.TagIDs): the first one colours the event's edge band.
// An array has no foreign key, so a tag delete strips the id from every
// event of the workspace, trashed and exception rows included, in the same
// transaction. Who may write (11.5) and the unknown_tag check of an event's
// ids are the hub's; the store checks the rdb 0296 shapes and the limits.
// The hub may roll before 0296 reaches its database: the catalogue then
// reads empty and writes ErrCalendarUnavailable, and an event's tags read [].

// CalendarTag is one calendar_tags row. Events is how many live events carry
// it (single events and series rows, not exception rows), filled by
// ListCalendarTags only.
type CalendarTag struct {
	ID        string // 8 hex, minted by the store
	Name      string
	Color     string // one of calendarTagColors
	Position  int    // order in the catalogue
	CreatedBy string
	CreatedAt time.Time
	UpdatedAt time.Time
	Events    int
}

// CalendarTagPatch is a rename, recolour or move: a nil field is left as it
// is. A Position past the end puts the tag last; a move renumbers every tag
// 0..n-1 in the new order.
type CalendarTagPatch struct {
	Name     *string
	Color    *string
	Position *int
}

// CalendarTags is the tag catalogue (spec 11.4.1).
type CalendarTags interface {
	// ListCalendarTags answers the catalogue in position, then name order.
	ListCalendarTags(ctx context.Context, tenant string) ([]CalendarTag, error)
	// CreateCalendarTag stores t.Name, t.Color and t.CreatedBy as a new tag,
	// last in the catalogue.
	CreateCalendarTag(ctx context.Context, tenant string, t CalendarTag, now time.Time) (CalendarTag, error)
	// UpdateCalendarTag applies p: a rename, recolour or move.
	UpdateCalendarTag(ctx context.Context, tenant, id string, p CalendarTagPatch, now time.Time) (CalendarTag, error)
	// DeleteCalendarTag removes the tag and strips its id from every event
	// row of the workspace (trashed and exception rows too), answering how
	// many rows it stripped. A stripped row keeps its updated_at.
	DeleteCalendarTag(ctx context.Context, tenant, id string) (CalendarTag, int, error)
}

var (
	_ CalendarTags = (*Memory)(nil)
	_ CalendarTags = (*Postgres)(nil)
)

// ErrInvalidCalendarTag refuses a name or colour rdb 0296 would refuse (HTTP
// 400 bad_tag).
var ErrInvalidCalendarTag = errors.New("invalid calendar tag")

// ErrCalendarTagExists: another tag of the workspace has the name, case
// ignored (HTTP 409 tag_exists).
var ErrCalendarTagExists = errors.New("store: a calendar tag with that name exists")

// ErrTooManyCalendarTags: the workspace holds calendarTagsMax tags (HTTP 400
// too_many_tags). The store checks it under the create's lock, so two
// concurrent creates cannot pass it together.
var ErrTooManyCalendarTags = errors.New("store: too many calendar tags")

const (
	calendarTagsMax      = 100 // tags per workspace (spec 11.3)
	calendarEventTagsMax = 10  // tags per event (rdb 0296 check)
)

// calendarTagColors is rdb 0296's colour check: the 11 calendar palette names.
var calendarTagColors = []string{"tomato", "flamingo", "tangerine", "banana", "sage",
	"basil", "peacock", "blueberry", "lavender", "grape", "graphite"}

// calendarTagIDRe is rdb 0296's tag_id check.
var calendarTagIDRe = regexp.MustCompile(`^[0-9a-f]{8}$`)

// validateCalendarTag trims the name and checks it, the colour and the
// creator.
func validateCalendarTag(t *CalendarTag) error {
	bad := func(what string) error { return fmt.Errorf("%w: %s", ErrInvalidCalendarTag, what) }
	t.Name = strings.TrimSpace(t.Name)
	switch n := utf8.RuneCountInString(t.Name); {
	case n < 1 || n > 40:
		return bad("name must be 1..40 characters")
	case !slices.Contains(calendarTagColors, t.Color):
		return bad("unknown colour")
	case t.CreatedBy == "" || utf8.RuneCountInString(t.CreatedBy) > 64:
		return bad("created_by must be 1..64 characters")
	}
	return nil
}

// normalizeCalendarTagIDs keeps the order sent and drops a repeated id (the
// first one stays); nil is []. Each id must have rdb 0296's shape and the
// list at most calendarEventTagsMax ids.
func normalizeCalendarTagIDs(ids []string) ([]string, error) {
	out := make([]string, 0, len(ids))
	for _, id := range ids {
		if !calendarTagIDRe.MatchString(id) {
			return nil, fmt.Errorf("%w: a tag id must be 8 hex characters", ErrInvalidCalendarEvent)
		}
		if !slices.Contains(out, id) {
			out = append(out, id)
		}
	}
	if len(out) > calendarEventTagsMax {
		return nil, fmt.Errorf("%w: at most %d tags", ErrInvalidCalendarEvent, calendarEventTagsMax)
	}
	return out, nil
}

// sortCalendarTags is the catalogue order: position, then name ignoring
// case, then id (Postgres orders the same: calendarTagsOrderSQL).
func sortCalendarTags(tags []CalendarTag) {
	slices.SortFunc(tags, func(a, b CalendarTag) int {
		if a.Position != b.Position {
			return a.Position - b.Position
		}
		if c := strings.Compare(strings.ToLower(a.Name), strings.ToLower(b.Name)); c != 0 {
			return c
		}
		return strings.Compare(a.ID, b.ID)
	})
}

// planCalendarTagPatch applies p to tag id of tags (in catalogue order) and
// answers the new list, renumbered when p moves it; ErrNotFound when id is
// not there, ErrCalendarTagExists when the new name is another tag's.
func planCalendarTagPatch(tags []CalendarTag, id string, p CalendarTagPatch, now time.Time) ([]CalendarTag, error) {
	i := slices.IndexFunc(tags, func(t CalendarTag) bool { return t.ID == id })
	if i < 0 {
		return nil, ErrNotFound
	}
	t := tags[i]
	if p.Name != nil {
		t.Name = *p.Name
	}
	if p.Color != nil {
		t.Color = *p.Color
	}
	if err := validateCalendarTag(&t); err != nil {
		return nil, err
	}
	for _, o := range tags {
		if o.ID != id && strings.EqualFold(o.Name, t.Name) {
			return nil, ErrCalendarTagExists
		}
	}
	t.UpdatedAt = calendarNow(now)
	out := slices.Clone(tags)
	out[i] = t
	if p.Position == nil {
		return out, nil
	}
	if *p.Position < 0 {
		return nil, fmt.Errorf("%w: position must be 0 or more", ErrInvalidCalendarTag)
	}
	out = slices.Delete(out, i, i+1)
	out = slices.Insert(out, min(*p.Position, len(out)), t)
	for k := range out {
		out[k].Position = k
	}
	return out, nil
}

// calendarTagsNextPosition is a new tag's position: after the last one.
func calendarTagsNextPosition(tags []CalendarTag) int {
	next := 0
	for _, t := range tags {
		next = max(next, t.Position+1)
	}
	return next
}
