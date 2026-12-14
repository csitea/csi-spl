// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"strings"
	"time"
	"unicode"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Qto documents and calendar entries in the one tag table (spec 196 section
// 9, rdb 0381, SPL-7830). topic_tag_links is the workspace's (object, tag)
// table; its kind says what the object is. A topic, a discussion and an
// issue are kind topic (topic_tags.go, rdb 0371); a Qto document is kind doc,
// tagged here; a calendar entry is kind event, and its tags are its calendar
// tags (rdb 0296, the calendar's own editor and colours), linked by rdb
// 0381's calendar_event_tags_sync. Who may read or tag the object is the
// hub's (the doc routes' grant, the calendar's audience); the store keeps
// every read and write in the workspace's own scope.

// The kinds of topic_tag_links.kind (rdb 0381's CHECK).
const (
	TagKindTopic = "topic"
	TagKindDoc   = "doc"
	TagKindEvent = "event"
)

// ErrBadTagKind refuses a kind the call does not take: AddObjectTag and
// RemoveObjectTag write docs only (a topic has its own routes, an entry's
// tags are its calendar tags); ObjectTagLinks reads doc and event.
var ErrBadTagKind = errors.New("store: bad tag object kind")

// ObjectTagWrite is one add or remove of a tag on an object.
type ObjectTagWrite struct {
	Tenant string
	Kind   string // TagKindDoc
	ID     string // the object's uuid
	Raw    string // the tag as typed
	By     string
	At     time.Time
}

// ObjectTagStore is implemented by Memory and Postgres, in the workspace's
// own scope, with the topic writes' lock order (spec 196 2.3): the object's
// topic_tag_stamps row first, then the tag row.
type ObjectTagStore interface {
	// AddObjectTag links w.Raw's slug to the document, making the workspace
	// tag on first use. ErrBadTagKind / ErrBadTopicTask / ErrBadTopicTag
	// before any write; ErrTooManyTopicTags: it has 10; ErrNotFound: no such
	// workspace, or (Postgres) no document the caller may read.
	AddObjectTag(ctx context.Context, w ObjectTagWrite) (TopicTagChange, error)
	// RemoveObjectTag unlinks it and prunes the workspace tag nothing links.
	RemoveObjectTag(ctx context.Context, w ObjectTagWrite) (TopicTagChange, error)
	// ObjectTagLinks answers the asked objects' tags of kind (doc or event),
	// keyed by the stored (lower case) id, each sorted by slug; an untagged
	// object is absent.
	ObjectTagLinks(ctx context.Context, tenant, kind string, ids []string) (map[string][]TopicTagLink, error)
}

var (
	_ ObjectTagStore = (*Memory)(nil)
	_ ObjectTagStore = (*Postgres)(nil)
)

// checkObjectTag validates a write: a doc, a uuid id and the slug.
func checkObjectTag(w ObjectTagWrite) (ObjectTagWrite, string, error) {
	if w.Kind != TagKindDoc {
		return w, "", ErrBadTagKind
	}
	id, slug, err := checkTopicTag(w.Tenant, w.ID, w.Raw)
	w.ID = id
	return w, slug, err
}

// checkObjectTagRead validates a read's kind.
func checkObjectTagRead(tenant, kind string) error {
	if kind != TagKindDoc && kind != TagKindEvent {
		return ErrBadTagKind
	}
	return checkTenant(tenant)
}

// CalendarTagSlug is rdb 0381's calendar_tag_slug: the tag slug a calendar
// tag's name stands for, or "" when the name is no tag. NormalizeTopicTag's
// rule, except that a combining mark is refused (the SQL twin's
// [[:alnum:]] has none).
func CalendarTagSlug(name string) string {
	slug, err := NormalizeTopicTag(name)
	if err != nil || strings.IndexFunc(slug, func(r rune) bool { return unicode.Is(unicode.Mn, r) }) >= 0 {
		return ""
	}
	return slug
}

// ---- Memory driver -----------------------------------------------------------

// AddObjectTag implements ObjectTagStore. Memory keeps no Qto documents, so
// any uuid of the workspace takes a tag.
func (s *Memory) AddObjectTag(_ context.Context, w ObjectTagWrite) (TopicTagChange, error) {
	w, slug, err := checkObjectTag(w)
	if err != nil {
		return TopicTagChange{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[w.Tenant]; !ok {
		return TopicTagChange{}, ErrNotFound
	}
	tt, k := s.topicTagsLocked(), [2]string{w.Tenant, w.ID}
	ch := TopicTagChange{TaskID: w.ID, Slug: slug}
	if _, ok := tt.links[k][slug]; !ok {
		if len(tt.links[k]) >= TopicTagsMax {
			return TopicTagChange{}, ErrTooManyTopicTags
		}
		if _, ok := tt.tags[[2]string{w.Tenant, slug}]; !ok {
			tt.tags[[2]string{w.Tenant, slug}] = uuid.New()
		}
		if tt.links[k] == nil {
			tt.links[k] = map[string]TopicTagLink{}
		}
		tt.links[k][slug] = TopicTagLink{Slug: slug, AddedBy: w.By, AddedAt: w.At.UTC()}
		tt.stamps[k], ch.Changed = w.At.UTC(), true
	}
	ch.Tags = tt.slugs(w.Tenant, w.ID)
	return ch, nil
}

// RemoveObjectTag implements ObjectTagStore.
func (s *Memory) RemoveObjectTag(_ context.Context, w ObjectTagWrite) (TopicTagChange, error) {
	w, slug, err := checkObjectTag(w)
	if err != nil {
		return TopicTagChange{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[w.Tenant]; !ok {
		return TopicTagChange{}, ErrNotFound
	}
	tt, k := s.topicTagsLocked(), [2]string{w.Tenant, w.ID}
	ch := TopicTagChange{TaskID: w.ID, Slug: slug}
	if _, ok := tt.links[k][slug]; ok {
		delete(tt.links[k], slug)
		tt.prune(w.Tenant, []string{slug})
		tt.stamps[k], ch.Changed = w.At.UTC(), true
	}
	ch.Tags = tt.slugs(w.Tenant, w.ID)
	return ch, nil
}

// ObjectTagLinks implements ObjectTagStore. A doc's links are the table's; an
// entry's are read from its calendar tags at the read (the memory twin of
// calendar_event_tags_sync: the same slugs, with the entry's creator and
// last edit as who and when).
func (s *Memory) ObjectTagLinks(ctx context.Context, tenant, kind string, ids []string) (map[string][]TopicTagLink, error) {
	if err := checkObjectTagRead(tenant, kind); err != nil {
		return nil, err
	}
	if kind == TagKindDoc {
		return s.TopicTagLinks(ctx, tenant, ids)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	out := map[string][]TopicTagLink{}
	for _, id := range topicTagKeys(ids) {
		e, ok := s.cal.events[tenant][id]
		if !ok {
			continue
		}
		if ls := s.calendarEventLinksLocked(tenant, e); len(ls) > 0 {
			out[id] = ls
		}
	}
	return out, nil
}

// calendarEventLinksLocked is the entry's links, sorted by slug, one per
// slug. The caller holds s.mu.
func (s *Memory) calendarEventLinksLocked(tenant string, e *CalendarEvent) []TopicTagLink {
	seen := map[string]bool{}
	var out []TopicTagLink
	for _, id := range e.TagIDs {
		t, ok := s.cal.tags[tenant][id]
		if !ok {
			continue
		}
		if slug := CalendarTagSlug(t.Name); slug != "" && !seen[slug] {
			seen[slug] = true
			out = append(out, TopicTagLink{Slug: slug, AddedBy: e.CreatorID, AddedAt: e.UpdatedAt.UTC()})
		}
	}
	sortLinksBySlug(out)
	return out
}

// sortLinksBySlug orders links by slug (insertion sort: at most 10).
func sortLinksBySlug(ls []TopicTagLink) {
	for i := 1; i < len(ls); i++ {
		for j := i; j > 0 && ls[j].Slug < ls[j-1].Slug; j-- {
			ls[j], ls[j-1] = ls[j-1], ls[j]
		}
	}
}
