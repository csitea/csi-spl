// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"sort"
	"strings"
	"time"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Tags on a single message (spec 212 sections 3.1-3.3, row M1, rdb 0423,
// SPL-9334). A message's tags are links in the one tag table, kind message,
// the link's task_id holding the msg_id, so the same slug may sit on a card
// both as a topic tag and as a message tag (msg_id = task_id). Each link
// says who made it (source): manual (the API, the later M5 editor) or one
// of the automatic sources of rows M2 and M2b, which only their own
// reconciliation removes. Normalisation and the cap of 10 are a topic's
// (spec 196 2.3); the lock order too: the message's message_tag_stamps row
// first, then the tag row. Who may read or tag the message is the hub's
// (its topic's read door); the store keeps every read and write in the
// workspace's own scope.

// TagKindMessage is topic_tag_links.kind of a message's link (rdb 0423).
const TagKindMessage = "message"

// The sources of a message tag (topic_tag_links.source, rdb 0423).
const (
	TagSourceManual            = "manual"
	TagSourceAutoIssue         = "auto_issue"
	TagSourceAutoIssueBackfill = "auto_issue_backfill"
)

// ErrAutoMessageTag refuses a hand remove of an automatic tag: it goes when
// the issue key leaves the message's body (row M2), not by a DELETE.
var ErrAutoMessageTag = errors.New("store: an automatic message tag is removed by its source only")

// ErrBadTagSource refuses a source that is none of the three.
var ErrBadTagSource = errors.New("store: bad message tag source")

// MessageTag is one tag of a message.
type MessageTag struct {
	Slug   string `json:"slug"`
	Source string `json:"source"`
}

// MessageTagWrite is one add or remove of a tag on a message.
type MessageTagWrite struct {
	Tenant string
	MsgID  string
	Raw    string // the tag as typed
	Source string // the add's source; "" is manual
	By     string
	At     time.Time
}

// MessageTagChange is the outcome of one write: the normalised slug, whether
// a link was added or removed, and the message's tags after it, by slug.
type MessageTagChange struct {
	MsgID   string
	Slug    string
	Changed bool
	Tags    []MessageTag
}

// MessageTagStore is implemented by Memory and Postgres.
type MessageTagStore interface {
	// AddMessageTag links w.Raw's slug to the message with w.Source, making
	// the workspace tag on first use. ErrBadTopicTask / ErrBadTopicTag /
	// ErrBadTagSource before any write; ErrTooManyTopicTags: it has 10;
	// ErrNotFound: no such workspace or message. A slug the message carries
	// already changes nothing (its source stays).
	AddMessageTag(ctx context.Context, w MessageTagWrite) (MessageTagChange, error)
	// RemoveMessageTag unlinks a manual tag and prunes the workspace tag
	// nothing links; ErrAutoMessageTag for an automatic one.
	RemoveMessageTag(ctx context.Context, w MessageTagWrite) (MessageTagChange, error)
	// MessageTags answers the asked messages' tags, keyed by the stored
	// (lower case) msg_id, each sorted by slug; an untagged message is absent.
	MessageTags(ctx context.Context, tenant string, msgIDs []string) (map[string][]MessageTag, error)
}

// messageTagSlugs is the slugs of tags, in their order.
func messageTagSlugs(tags []MessageTag) []string {
	out := make([]string, 0, len(tags))
	for _, t := range tags {
		out = append(out, t.Slug)
	}
	return out
}

var (
	_ MessageTagStore = (*Memory)(nil)
	_ MessageTagStore = (*Postgres)(nil)
)

// checkMessageTag validates a write: the workspace, a uuid msg_id, the slug
// and the source ("" is manual).
func checkMessageTag(w MessageTagWrite) (MessageTagWrite, string, error) {
	id, slug, err := checkTopicTag(w.Tenant, w.MsgID, w.Raw)
	if err != nil {
		return w, "", err
	}
	w.MsgID = id
	switch w.Source {
	case "":
		w.Source = TagSourceManual
	case TagSourceManual, TagSourceAutoIssue, TagSourceAutoIssueBackfill:
	default:
		return w, "", ErrBadTagSource
	}
	return w, slug, nil
}

// ---- Memory driver -----------------------------------------------------------

// memMsgTags is one Memory store's message links and lock rows, under s.mu,
// beside its topic tags (memTopicTags shares the tag list and the prune).
type memMsgTags struct {
	links  map[[2]string]map[string]MessageTag // (tenant, msg) -> slug -> tag
	stamps map[[2]string]time.Time             // (tenant, msg) -> updated_at
}

// msgTags is the sorted tags of one message.
func (m memMsgTags) msgTags(k [2]string) []MessageTag {
	out := []MessageTag{}
	for _, t := range m.links[k] {
		out = append(out, t)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Slug < out[j].Slug })
	return out
}

// AddMessageTag implements MessageTagStore.
func (s *Memory) AddMessageTag(_ context.Context, w MessageTagWrite) (MessageTagChange, error) {
	w, slug, err := checkMessageTag(w)
	if err != nil {
		return MessageTagChange{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	k := [2]string{w.Tenant, w.MsgID}
	if _, ok := s.messages[k]; !ok {
		return MessageTagChange{}, ErrNotFound
	}
	tt := s.topicTagsLocked()
	ch := MessageTagChange{MsgID: w.MsgID, Slug: slug}
	if _, ok := tt.msg.links[k][slug]; !ok {
		if len(tt.msg.links[k]) >= TopicTagsMax {
			return MessageTagChange{}, ErrTooManyTopicTags
		}
		if _, ok := tt.tags[[2]string{w.Tenant, slug}]; !ok {
			tt.tags[[2]string{w.Tenant, slug}] = uuid.New()
		}
		if tt.msg.links[k] == nil {
			tt.msg.links[k] = map[string]MessageTag{}
		}
		tt.msg.links[k][slug] = MessageTag{Slug: slug, Source: w.Source}
		tt.msg.stamps[k], ch.Changed = w.At.UTC(), true
	}
	ch.Tags = tt.msg.msgTags(k)
	return ch, nil
}

// RemoveMessageTag implements MessageTagStore.
func (s *Memory) RemoveMessageTag(_ context.Context, w MessageTagWrite) (MessageTagChange, error) {
	w, slug, err := checkMessageTag(w)
	if err != nil {
		return MessageTagChange{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	k := [2]string{w.Tenant, w.MsgID}
	if _, ok := s.messages[k]; !ok {
		return MessageTagChange{}, ErrNotFound
	}
	tt := s.topicTagsLocked()
	ch := MessageTagChange{MsgID: w.MsgID, Slug: slug}
	if t, ok := tt.msg.links[k][slug]; ok {
		if t.Source != TagSourceManual {
			return MessageTagChange{}, ErrAutoMessageTag
		}
		delete(tt.msg.links[k], slug)
		tt.prune(w.Tenant, []string{slug})
		tt.msg.stamps[k], ch.Changed = w.At.UTC(), true
	}
	ch.Tags = tt.msg.msgTags(k)
	return ch, nil
}

// MessageTags implements MessageTagStore.
func (s *Memory) MessageTags(_ context.Context, tenant string, msgIDs []string) (map[string][]MessageTag, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	tt, out := s.topicTagsLocked(), map[string][]MessageTag{}
	for _, id := range topicTagKeys(msgIDs) {
		if tags := tt.msg.msgTags([2]string{tenant, id}); len(tags) > 0 {
			out[id] = tags
		}
	}
	return out, nil
}

// dropMessageTagsLocked is the memory twin of rdb 0423's message_tags_drop:
// the deleted messages' links and lock rows go, then the tags nothing links.
// The caller holds s.mu.
func (s *Memory) dropMessageTagsLocked(tenant string, msgIDs []string) {
	tt := s.topicTagsLocked()
	var slugs []string
	for _, id := range msgIDs {
		k := [2]string{tenant, strings.ToLower(id)}
		for slug := range tt.msg.links[k] {
			slugs = append(slugs, slug)
		}
		delete(tt.msg.links, k)
		delete(tt.msg.stamps, k)
	}
	tt.prune(tenant, slugs)
}
