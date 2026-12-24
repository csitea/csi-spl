// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"

	"golang.org/x/text/unicode/norm"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Tags on channel topics (spec 196 v0.3 sections 2.1-2.3, row T1, rdb 0328,
// SPL-6562). A workspace has one tag list (form dece6b4a #2A); a tag is its
// canonical slug only, always lower case (form 115fd5b2 #2A), made the first
// time someone types it on a topic (dece6b4a #3A) and pruned when no topic
// uses it any more. Who may tag a topic, and that it is a channel topic, is
// the hub's (row T3).

// Topic tag bounds (spec 196 2.3, rdb 0328's CHECK).
const (
	TopicTagMaxRunes = 40
	TopicTagMaxBytes = 128
	TopicTagsMax     = 10 // per topic, as calendar tags (rdb 0296)
)

// ErrBadTopicTag refuses a tag that does not normalise to a slug (the hub
// answers 400 bad_tag).
var ErrBadTopicTag = errors.New("store: bad topic tag")

// ErrTooManyTopicTags refuses an 11th tag on a topic (400 too_many_tags).
var ErrTooManyTopicTags = errors.New("store: a topic has at most 10 tags")

// NormalizeTopicTag is the one slug rule of every tag write and query: NFC,
// trimmed, leading '#' stripped, lower case (NFC again, so a decomposed e +
// U+0301 equals é), whitespace runs one '-', '-' runs one '-', no '-' at
// either end. What is left is letters, digits, '-', '_', '.' and the
// combining marks that follow a letter (Turkish i + U+0307 from 'İ'), with
// at least one letter or digit, 1..40 runes and 128 bytes. A ',' is refused:
// it separates the tags of a multi-tag URL (spec 196 D3, D8).
func NormalizeTopicTag(raw string) (string, error) {
	s := strings.TrimSpace(norm.NFC.String(raw))
	s = strings.TrimSpace(strings.TrimLeft(s, "#"))
	s = norm.NFC.String(strings.ToLower(s))
	s = strings.Trim(dashRuns(s), "-")
	if !topicTagRunes(s) {
		return "", ErrBadTopicTag
	}
	if n := utf8.RuneCountInString(s); n < 1 || n > TopicTagMaxRunes || len(s) > TopicTagMaxBytes {
		return "", ErrBadTopicTag
	}
	return s, nil
}

// dashRuns makes each run of whitespace and '-' one '-'.
func dashRuns(s string) string {
	var b strings.Builder
	dash := false
	for _, r := range s {
		if unicode.IsSpace(r) || r == '-' {
			dash = true
			continue
		}
		if dash {
			b.WriteByte('-')
			dash = false
		}
		b.WriteRune(r)
	}
	if dash {
		b.WriteByte('-')
	}
	return b.String()
}

// topicTagRunes: only the allowed runes, a mark only after a letter or a
// mark, and at least one letter or digit.
func topicTagRunes(s string) bool {
	word, prevLetter := false, false
	for _, r := range s {
		switch {
		case unicode.IsLetter(r) || unicode.IsNumber(r):
			word, prevLetter = true, unicode.IsLetter(r)
		case unicode.Is(unicode.Mn, r) && prevLetter:
		case r == '-' || r == '_' || r == '.':
			prevLetter = false
		default:
			return false
		}
	}
	return word
}

// TopicTagLink is one tag of a topic: its slug, who added it and when.
type TopicTagLink struct {
	Slug    string
	AddedBy string
	AddedAt time.Time
}

// TopicTagChange is what an add or a remove did: the slug it normalised to,
// whether it changed the topic (false: already there, or not there), and
// the topic's slugs after it, sorted.
type TopicTagChange struct {
	TaskID  string
	Slug    string
	Changed bool
	Tags    []string
}

// TopicTagStore is implemented by Memory and Postgres, in the workspace's
// own scope. Every write first takes the topic's topic_tag_stamps row (the
// per-topic lock, spec 196 2.3 rule 1), so two writes on one topic run one
// after the other and the cap of 10 holds.
type TopicTagStore interface {
	// AddTopicTag links raw's slug to the topic, creating the workspace tag
	// on first use. ErrBadTopicTask / ErrBadTopicTag before any write;
	// ErrTooManyTopicTags: the topic has 10; ErrNotFound: no such workspace.
	AddTopicTag(ctx context.Context, tenant, taskID, raw, by string, at time.Time) (TopicTagChange, error)
	// RemoveTopicTag unlinks raw's slug from the topic and prunes the
	// workspace tag when no topic uses it any more (spec 196 2.2).
	RemoveTopicTag(ctx context.Context, tenant, taskID, raw, by string, at time.Time) (TopicTagChange, error)
	// TopicTagLinks answers the asked topics' tags, keyed by the stored
	// (lower case) task id, each sorted by slug; an untagged topic is absent.
	TopicTagLinks(ctx context.Context, tenant string, taskIDs []string) (map[string][]TopicTagLink, error)
}

var (
	_ TopicTagStore = (*Memory)(nil)
	_ TopicTagStore = (*Postgres)(nil)
)

// ObjectTagCountQuery asks for the workspace's tags on the kinds past
// channel topics (spec 209 row A3, GET /v1/view/topic-tags?kinds=all):
// Issues counts each live, unarchived issue's links (on its discussion's
// task_id, rdb 0371), Docs each Qto document's (kind doc, rdb 0383). Who may
// read which kind is the hub's: it sets Docs only for a docs.read reader
// and puts the reader's human on ctx (WithHuman), so a document locked to
// another person reads as no row (rdb 0256).
type ObjectTagCountQuery struct {
	Issues bool
	Docs   bool
}

// ObjectTagCounter counts those tags: each object once per tag, most used
// first, then by slug.
type ObjectTagCounter interface {
	ViewObjectTagCounts(ctx context.Context, tenant string, q ObjectTagCountQuery) ([]TopicTagCount, error)
}

var (
	_ ObjectTagCounter = (*Memory)(nil)
	_ ObjectTagCounter = (*Postgres)(nil)
)

// MergeTopicTagCounts is a and b summed per slug, in the listing's order
// (most used first, then by slug).
func MergeTopicTagCounts(a, b []TopicTagCount) []TopicTagCount {
	sum := map[string]int{}
	for _, c := range append(append([]TopicTagCount{}, a...), b...) {
		sum[c.Slug] += c.Count
	}
	out := make([]TopicTagCount, 0, len(sum))
	for slug, n := range sum {
		out = append(out, TopicTagCount{Slug: slug, Count: n})
	}
	sortTopicTagCounts(out)
	return out
}

// checkTopicTag validates a write before it reaches a store: the stored
// task id and the slug.
func checkTopicTag(tenant, taskID, raw string) (string, string, error) {
	if err := checkTenant(tenant); err != nil {
		return "", "", err
	}
	if !isUUID(taskID) {
		return "", "", ErrBadTopicTask
	}
	slug, err := NormalizeTopicTag(raw)
	if err != nil {
		return "", "", err
	}
	return strings.ToLower(taskID), slug, nil
}

// topicTagKeys are the distinct stored forms of the uuid ids.
func topicTagKeys(taskIDs []string) []string {
	_, keys := defaultTopicPriorities(taskIDs)
	return keys
}

// ---- Memory driver -----------------------------------------------------------

// memTopicTags is one Memory store's three tables, under s.mu.
type memTopicTags struct {
	tags   map[[2]string]string                  // (tenant, slug) -> tag_id
	links  map[[2]string]map[string]TopicTagLink // (tenant, task) -> slug -> link
	stamps map[[2]string]time.Time               // (tenant, task) -> updated_at
	msg    memMsgTags                            // the messages' links (message_tags.go)
}

var memTopicTagRows sync.Map // *Memory -> *memTopicTags

// topicTagsLocked is s's rows, made on first use. The caller holds s.mu.
func (s *Memory) topicTagsLocked() *memTopicTags {
	v, _ := memTopicTagRows.LoadOrStore(s, &memTopicTags{tags: map[[2]string]string{},
		links: map[[2]string]map[string]TopicTagLink{}, stamps: map[[2]string]time.Time{},
		msg: memMsgTags{links: map[[2]string]map[string]MessageTag{}, stamps: map[[2]string]time.Time{}}})
	return v.(*memTopicTags)
}

// slugs is the topic's sorted slugs.
func (tt *memTopicTags) slugs(tenant, task string) []string {
	out := []string{}
	for slug := range tt.links[[2]string{tenant, task}] {
		out = append(out, slug)
	}
	sort.Strings(out)
	return out
}

// prune drops each slug's workspace tag that no object links any more (a
// message's links included, rdb 0423).
func (tt *memTopicTags) prune(tenant string, slugs []string) {
	for _, slug := range slugs {
		if !tt.linked(tenant, slug) {
			delete(tt.tags, [2]string{tenant, slug})
		}
	}
}

// linked: some topic, doc or message of tenant links slug.
func (tt *memTopicTags) linked(tenant, slug string) bool {
	for k, l := range tt.links {
		if _, ok := l[slug]; ok && k[0] == tenant {
			return true
		}
	}
	for k, l := range tt.msg.links {
		if _, ok := l[slug]; ok && k[0] == tenant {
			return true
		}
	}
	return false
}

// syncIssueTagsLocked is the memory twin of rdb 0371's issue_tags_sync
// (spec 196 section 8): an issue's labels are links on its task_id in the
// one tag table. The slugs was had and now has not are unlinked (the tag
// pruned when nothing links it), now's are linked; no cap (an issue holds up
// to IssueLabelsMax). The caller holds s.mu.
func (s *Memory) syncIssueTagsLocked(tenant, task string, was, now []string, by string, at time.Time) {
	tt, k := s.topicTagsLocked(), [2]string{tenant, task}
	keep := map[string]bool{}
	for _, slug := range issueLabelSlugs(now) {
		keep[slug] = true
		if _, ok := tt.tags[[2]string{tenant, slug}]; !ok {
			tt.tags[[2]string{tenant, slug}] = uuid.New()
		}
		if tt.links[k] == nil {
			tt.links[k] = map[string]TopicTagLink{}
		}
		if _, ok := tt.links[k][slug]; !ok {
			tt.links[k][slug] = TopicTagLink{Slug: slug, AddedBy: by, AddedAt: at.UTC()}
		}
	}
	var gone []string
	for _, slug := range issueLabelSlugs(was) {
		if _, ok := tt.links[k][slug]; ok && !keep[slug] {
			delete(tt.links[k], slug)
			gone = append(gone, slug)
		}
	}
	tt.prune(tenant, gone)
}

// issueLabelSlugs is rdb 0371's issue_label_tag_slug over labels: a label id
// is already a lower-case slug, which the tag rule may still fold (a run of
// '-'); one that does not normalise is no tag.
func issueLabelSlugs(labels []string) []string {
	out := make([]string, 0, len(labels))
	for _, l := range labels {
		if slug, err := NormalizeTopicTag(l); err == nil {
			out = append(out, slug)
		}
	}
	return out
}

// AddTopicTag implements TopicTagStore.
func (s *Memory) AddTopicTag(_ context.Context, tenant, taskID, raw, by string, at time.Time) (TopicTagChange, error) {
	task, slug, err := checkTopicTag(tenant, taskID, raw)
	if err != nil {
		return TopicTagChange{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return TopicTagChange{}, ErrNotFound
	}
	tt, k := s.topicTagsLocked(), [2]string{tenant, task}
	ch := TopicTagChange{TaskID: task, Slug: slug}
	if _, ok := tt.links[k][slug]; !ok {
		if len(tt.links[k]) >= TopicTagsMax {
			return TopicTagChange{}, ErrTooManyTopicTags
		}
		if _, ok := tt.tags[[2]string{tenant, slug}]; !ok {
			tt.tags[[2]string{tenant, slug}] = uuid.New()
		}
		if tt.links[k] == nil {
			tt.links[k] = map[string]TopicTagLink{}
		}
		tt.links[k][slug] = TopicTagLink{Slug: slug, AddedBy: by, AddedAt: at.UTC()}
		tt.stamps[k], ch.Changed = at.UTC(), true
	}
	ch.Tags = tt.slugs(tenant, task)
	return ch, nil
}

// RemoveTopicTag implements TopicTagStore.
func (s *Memory) RemoveTopicTag(_ context.Context, tenant, taskID, raw, _ string, at time.Time) (TopicTagChange, error) {
	task, slug, err := checkTopicTag(tenant, taskID, raw)
	if err != nil {
		return TopicTagChange{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.tenants[tenant]; !ok {
		return TopicTagChange{}, ErrNotFound
	}
	tt, k := s.topicTagsLocked(), [2]string{tenant, task}
	ch := TopicTagChange{TaskID: task, Slug: slug}
	if _, ok := tt.links[k][slug]; ok {
		delete(tt.links[k], slug)
		tt.prune(tenant, []string{slug})
		tt.stamps[k], ch.Changed = at.UTC(), true
	}
	ch.Tags = tt.slugs(tenant, task)
	return ch, nil
}

// TopicTagLinks implements TopicTagStore.
func (s *Memory) TopicTagLinks(_ context.Context, tenant string, taskIDs []string) (map[string][]TopicTagLink, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	tt, out := s.topicTagsLocked(), map[string][]TopicTagLink{}
	for _, task := range topicTagKeys(taskIDs) {
		for _, slug := range tt.slugs(tenant, task) {
			out[task] = append(out[task], tt.links[[2]string{tenant, task}][slug])
		}
	}
	return out, nil
}

// ViewObjectTagCounts implements ObjectTagCounter. Memory keeps no Qto
// documents (DocSearcher is Postgres only), so only the issues count: the
// links on a live issue's task_id.
func (s *Memory) ViewObjectTagCounts(_ context.Context, tenant string, q ObjectTagCountQuery) ([]TopicTagCount, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	if !q.Issues {
		return []TopicTagCount{}, nil
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	live := map[string]bool{} // ListIssues' rows: not isTask, which also holds the archived and deleted
	for _, r := range s.iss.rows[tenant] {
		live[r.TaskID] = true
	}
	counts := map[string]int{}
	for k, links := range s.topicTagsLocked().links {
		if k[0] != tenant || !live[k[1]] {
			continue
		}
		for slug := range links {
			counts[slug]++
		}
	}
	out := make([]TopicTagCount, 0, len(counts))
	for slug, n := range counts {
		out = append(out, TopicTagCount{Slug: slug, Count: n})
	}
	sortTopicTagCounts(out)
	return out, nil
}

// dropTopicTagsLocked is DeleteTopic's part (spec 196 2.2): the topics'
// links and stamps go, then the tags no topic uses. The caller holds s.mu.
func (s *Memory) dropTopicTagsLocked(tenant string, tasks []string) {
	tt := s.topicTagsLocked()
	var slugs []string
	for _, task := range tasks {
		k := [2]string{tenant, strings.ToLower(task)}
		for slug := range tt.links[k] {
			slugs = append(slugs, slug)
		}
		delete(tt.links, k)
		delete(tt.stamps, k)
	}
	tt.prune(tenant, slugs)
}

// mergeTopicTagsLocked is MergeTopic's part (spec 196 2.2): the target
// keeps all its tags and takes the source's others, earliest added first
// (slug breaks a tie), while it has fewer than 10; the source's go. The
// caller holds s.mu.
func (s *Memory) mergeTopicTagsLocked(tenant, src, target string, at time.Time) {
	tt := s.topicTagsLocked()
	sk, tk := [2]string{tenant, strings.ToLower(src)}, [2]string{tenant, strings.ToLower(target)}
	if len(tt.links[sk]) == 0 {
		delete(tt.stamps, sk)
		return
	}
	var from []TopicTagLink
	for _, l := range tt.links[sk] {
		from = append(from, l)
	}
	sortTopicTagLinks(from)
	if tt.links[tk] == nil {
		tt.links[tk] = map[string]TopicTagLink{}
	}
	var slugs []string
	for _, l := range from {
		slugs = append(slugs, l.Slug)
		if _, ok := tt.links[tk][l.Slug]; !ok && len(tt.links[tk]) < TopicTagsMax {
			tt.links[tk][l.Slug] = l
		}
	}
	delete(tt.links, sk)
	delete(tt.stamps, sk)
	tt.stamps[tk] = at.UTC()
	tt.prune(tenant, slugs)
}

// sortTopicTagLinks orders links by added_at, then slug: the merge's fill
// order (spec 196 2.2).
func sortTopicTagLinks(ls []TopicTagLink) {
	sort.Slice(ls, func(i, j int) bool {
		if !ls[i].AddedAt.Equal(ls[j].AddedAt) {
			return ls[i].AddedAt.Before(ls[j].AddedAt)
		}
		return ls[i].Slug < ls[j].Slug
	})
}
