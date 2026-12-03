package store

import (
	"context"
	"slices"
	"strings"
	"time"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Memory's calendar_tags (rdb 0296, calendar_tags.go): memCalendar.tags,
// tenant -> tag id -> row, guarded by Memory.mu.

// calendarTagsLocked is the tenant's catalogue in catalogue order.
func (s *Memory) calendarTagsLocked(tenant string) []CalendarTag {
	out := make([]CalendarTag, 0, len(s.cal.tags[tenant]))
	for _, t := range s.cal.tags[tenant] {
		out = append(out, *t)
	}
	sortCalendarTags(out)
	return out
}

// ListCalendarTags answers the catalogue in position, then name order, with
// each tag's live event count.
func (s *Memory) ListCalendarTags(_ context.Context, tenant string) ([]CalendarTag, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	out := s.calendarTagsLocked(tenant)
	for _, e := range s.cal.events[tenant] {
		if !e.DeletedAt.IsZero() || e.RecurringEventID != "" {
			continue
		}
		for i := range out {
			if slices.Contains(e.TagIDs, out[i].ID) {
				out[i].Events++
			}
		}
	}
	return out, nil
}

// CreateCalendarTag stores t as a new tag, last in the catalogue.
func (s *Memory) CreateCalendarTag(_ context.Context, tenant string, t CalendarTag, now time.Time) (CalendarTag, error) {
	if err := checkTenant(tenant); err != nil {
		return CalendarTag{}, err
	}
	if err := validateCalendarTag(&t); err != nil {
		return CalendarTag{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return CalendarTag{}, ErrNotFound
	}
	tags := s.calendarTagsLocked(tenant)
	if len(tags) >= calendarTagsMax {
		return CalendarTag{}, ErrTooManyCalendarTags
	}
	if slices.ContainsFunc(tags, func(o CalendarTag) bool { return strings.EqualFold(o.Name, t.Name) }) {
		return CalendarTag{}, ErrCalendarTagExists
	}
	t.ID = uuid.Hex(4)
	for s.cal.tags[tenant][t.ID] != nil {
		t.ID = uuid.Hex(4)
	}
	t.Position, t.Events = calendarTagsNextPosition(tags), 0
	t.CreatedAt, t.UpdatedAt = calendarNow(now), calendarNow(now)
	if s.cal.tags == nil {
		s.cal.tags = map[string]map[string]*CalendarTag{}
	}
	if s.cal.tags[tenant] == nil {
		s.cal.tags[tenant] = map[string]*CalendarTag{}
	}
	s.cal.tags[tenant][t.ID] = &t
	return t, nil
}

// UpdateCalendarTag applies p: a rename, recolour or move.
func (s *Memory) UpdateCalendarTag(_ context.Context, tenant, id string, p CalendarTagPatch, now time.Time) (CalendarTag, error) {
	if err := checkTenant(tenant); err != nil {
		return CalendarTag{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	tags, err := planCalendarTagPatch(s.calendarTagsLocked(tenant), id, p, now)
	if err != nil {
		return CalendarTag{}, err
	}
	var out CalendarTag
	for _, t := range tags {
		*s.cal.tags[tenant][t.ID] = t
		if t.ID == id {
			out = t
		}
	}
	return out, nil
}

// DeleteCalendarTag strips the id from every row of the workspace: live,
// trashed and exception rows alike.
func (s *Memory) DeleteCalendarTag(_ context.Context, tenant, id string) (CalendarTag, int, error) {
	if err := checkTenant(tenant); err != nil {
		return CalendarTag{}, 0, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	t, ok := s.cal.tags[tenant][id]
	if !ok {
		return CalendarTag{}, 0, ErrNotFound
	}
	delete(s.cal.tags[tenant], id)
	n := 0
	for _, e := range s.cal.events[tenant] {
		if i := slices.Index(e.TagIDs, id); i >= 0 {
			e.TagIDs = slices.Delete(slices.Clone(e.TagIDs), i, i+1)
			n++
		}
	}
	return *t, n, nil
}
