// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"fmt"
	"slices"
	"strings"
	"testing"
	"time"
)

// Spec 212 5.1 (SPL-9441): tag: finds messages, issue:<KEY> the messages and
// topics tagged with the key of an issue of this workspace. Memory always;
// Postgres with a DSN (PRE_PUSH_TIER=full).
//
//	go test ./internal/store -run SearchMessageTag -v

// msgTagSearch is the messages q finds in tid as viewer, sorted.
func msgTagSearch(t *testing.T, s Store, tid, viewer, q string, mine ...string) []string {
	t.Helper()
	query := sq(t, q, time.Now().UTC())
	query.Viewer, query.ViewerChannels, query.Limit = viewer, mine, 50
	rows, err := s.(Searcher).SearchMessages(context.Background(), tid, query)
	if err != nil {
		t.Fatalf("%s: %v", q, err)
	}
	ids := msgIDs(rows)
	slices.Sort(ids)
	return ids
}

func wantMsgs(t *testing.T, what string, got []string, want ...string) {
	t.Helper()
	slices.Sort(want)
	if !slices.Equal(got, want) {
		t.Errorf("%s: %v, want %v", what, got, want)
	}
}

// TestSearchMessageTag: the automatic and the manual tag, combined with text,
// OR and -; a card's topic tag is no message tag and the other way round;
// another workspace's messages never.
// RED CONTROL: messageLeaf (MatchMsg) without its OpTag / OpIssue case finds
// nothing.
func TestSearchMessageTag(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			one := f.post(t, f.a, "deploy after SPL-1")
			both := f.post(t, f.a, "SPL-1 waits for SPL-2")
			plain := f.post(t, f.a, "lunch plans")
			f.post(t, f.b, "SPL-1 of another workspace")
			f.manual(t, f.a, plain, "#Billing", "")
			for q, want := range map[string][]string{
				"tag:spl-1":                {one, both},
				"tag:#SPL-1":               {one, both},
				"tag:billing":              {plain},
				"tag:billing OR tag:spl-2": {plain, both},
				"-tag:spl-1":               {plain},
				"tag:spl-1 tag:spl-2":      {both},
				"tag:spl-1 deploy":         {one},
				"tag:none":                 nil,
				"issue:SPL-1":              {one, both},
				"issue:spl-2":              {both},
				"issue:SPL-1 -issue:SPL-2": {one},
				"issue:SPL-3":              nil,
				"issue:SPL-10":             nil,
				"issue:SPL-1 OR lunch":     {one, both, plain},
			} {
				wantMsgs(t, q, msgTagSearch(t, s, f.a, "", q), want...)
			}
			f.edit(t, f.a, one, "deploy")
			wantMsgs(t, "after the key left the body", msgTagSearch(t, s, f.a, "", "issue:SPL-1"), both)
			checkTagKindsApart(t, f)
		})
	}
}

// checkTagKindsApart: the same slug on a topic and on a message is found in
// its own section only.
func checkTagKindsApart(t *testing.T, f issueTagFixture) {
	t.Helper()
	ctx, task := context.Background(), uuid4()
	card := f.insert(t, f.msgIn(task, "no key here"))
	if _, err := f.s.(TopicTagStore).AddTopicTag(ctx, f.a, task, "spl-3", "HUM-1", f.at); err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"tag:spl-3", "issue:SPL-3"} {
		if got := msgTagSearch(t, f.s, f.a, "", q); len(got) != 0 {
			t.Errorf("%s: a topic's tag finds its message %v (card %s)", q, got, card)
		}
		rows, err := f.s.(Searcher).SearchTopics(ctx, f.a, sq(t, q, time.Now().UTC()))
		if err != nil || len(rows) != 1 || rows[0].TaskID != task {
			t.Errorf("%s: topics %v %v, want %s", q, rows, err, task)
		}
	}
}

// TestSearchMessageTagDoor: a tagged message of a private channel, a DM and
// the agents' relay are found only by a reader who may read them.
// RED CONTROL: SearchMessages without the read door (priv, readable): HUM-2
// finds the private message and the DM.
func TestSearchMessageTagDoor(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			in := func(ch, from, to string) string {
				m := f.msgIn(uuid4(), "about SPL-1")
				m.Channel, m.FromID, m.ToID = ch, from, to
				return f.insert(t, m)
			}
			open, priv := in("lobby", "HUM-1", "ALL-0"), in("priv", "HUM-1", "ALL-0")
			dm := in("", "HUM-1", "CLE-07")
			for _, q := range []string{"tag:spl-1", "issue:SPL-1", "issue:SPL-1 OR tag:spl-1", "-tag:other", "-issue:SPL-2"} {
				wantMsgs(t, q+" as HUM-2", msgTagSearch(t, s, f.a, "HUM-2", q), open)
				wantMsgs(t, q+" as HUM-3, in priv", msgTagSearch(t, s, f.a, "HUM-3", q, "priv"), open, priv)
				wantMsgs(t, q+" as HUM-1", msgTagSearch(t, s, f.a, "HUM-1", q, "priv"), open, priv, dm)
				wantMsgs(t, q+" in the other workspace", msgTagSearch(t, s, f.b, "HUM-1", q, "priv"))
			}
		})
	}
}

// TestSearchIssueForeignPrefix: issue: takes the workspace's own prefix only.
// A hand-typed tag csi-1 on a message and a topic is a tag, never issue
// CSI-1; after the workspace's prefix is CSI it is, and SPL-1 is not.
// RED CONTROL: sqlc.tagged without its prefix check, or OwnIssueTags that
// keeps every tag: issue:CSI-1 finds the message and the topic.
func TestSearchIssueForeignPrefix(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx, f, task := context.Background(), newIssueTagFixture(t, s), uuid4()
			id := f.insert(t, f.msgIn(task, "about SPL-1"))
			f.manual(t, f.a, id, "csi-1", "")
			for _, slug := range []string{"csi-1", "spl-1"} {
				if _, err := s.(TopicTagStore).AddTopicTag(ctx, f.a, task, slug, "HUM-1", f.at); err != nil {
					t.Fatal(err)
				}
			}
			check := func(q string, want bool) {
				t.Helper()
				rows, err := s.(Searcher).SearchTopics(ctx, f.a, sq(t, q, time.Now().UTC()))
				if err != nil {
					t.Fatal(err)
				}
				if got := [2]bool{len(msgTagSearch(t, s, f.a, "", q)) == 1, len(rows) == 1}; got != [2]bool{want, want} {
					t.Errorf("%s: message, topic found = %v, want %v", q, got, want)
				}
			}
			check("tag:csi-1", true)
			check("issue:CSI-1", false)
			check("-issue:CSI-1", true)
			check("issue:SPL-1", true)
			if _, err := s.(Issues).SetIssuePrefix(ctx, f.a, "CSI"); err != nil {
				t.Fatal(err)
			}
			check("issue:CSI-1", true)
			check("issue:SPL-1", false)
		})
	}
}

// TestSearchMessageTagNarrows: a top-level tag: or issue: narrows the message
// statement to the ids that carry the tag, so the search reads those messages
// and not every live one; under an OR or a - it must not. No result shows
// this, so the built statement is checked.
// RED CONTROL: tagScope that answers "" for TagKindMessage.
func TestSearchMessageTagNarrows(t *testing.T) {
	const narrow = " AND m.msg_id = ANY(ARRAY(SELECT ttl.task_id FROM topic_tag_links ttl "
	for q, slugs := range map[string][]string{
		"tag:billing":             {"billing"},
		"issue:SPL-7":             {"spl-7"},
		"deploy tag:billing":      {"billing"},
		"tag:billing issue:SPL-7": {"billing", "spl-7"},
		"-tag:billing":            nil,
		"tag:billing OR deploy":   nil,
		"issue:SPL-7 OR deploy":   nil,
	} {
		sql, args := searchMessagesSQL("t1", sq(t, "type:message "+q, time.Now().UTC()), false, nil)
		parts := strings.Split(sql, narrow)[1:]
		if len(parts) != len(slugs) {
			t.Errorf("%s: %d narrowings, want %d: %s", q, len(parts), len(slugs), sql)
			continue
		}
		for i, p := range parts {
			var slug, kind int
			at := strings.Index(p, "tt.slug = ")
			if _, err := fmt.Sscanf(p[max(at, 0):], "tt.slug = $%d AND ttl.kind = $%d", &slug, &kind); err != nil {
				t.Fatalf("%s: %v in %s", q, err, p)
			}
			if args[slug-1] != slugs[i] || args[kind-1] != TagKindMessage {
				t.Errorf("%s: narrowed to the tag %v of kind %v, want %s of %s", q, args[slug-1], args[kind-1], slugs[i], TagKindMessage)
			}
		}
	}
}
