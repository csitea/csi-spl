// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"reflect"
	"testing"
	"time"
)

// Spec 212 row M4 part (a) (SPL-9441), both drivers: the feed of issue 1.
//
//	go test ./internal/store -run IssueComments -v

// feedOf is the ids of issue 1's feed for reader, and the mirrored titles.
func (f issueTagFixture) feedOf(t *testing.T, reader string, mut func(*IssueCommentQuery)) (ids, titles []string) {
	t.Helper()
	q := IssueCommentQuery{Slug: "spl-1", TopicMsgQuery: TopicMsgQuery{TaskID: f.disc[0], Reader: reader, Limit: 50, Now: f.at.Add(time.Minute)}}
	if mut != nil {
		mut(&q)
	}
	rows, err := f.s.(IssueCommentReader).ViewIssueComments(context.Background(), f.a, q)
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range rows {
		ids = append(ids, r.MsgID)
		if r.SourceTask != f.disc[0] {
			titles = append(titles, r.TopicTitle)
		}
	}
	return ids, titles
}

// TestIssueCommentsFeed: a comment that names its own issue comes once, in
// time order with the mirrored ones; a private channel's message only for a
// reader in it; another workspace's message never; both cursors and Desc.
// RED CONTROL: UNION ALL in issueFeedSQL.page -> self comes twice on
// postgres; the door without its reader rule -> HUM-9 reads the private one.
func TestIssueCommentsFeed(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			put := func(task, ch, body string, sec int) string {
				m := f.msgIn(task, body)
				m.Channel, m.ReceivedAt = ch, f.at.Add(time.Duration(sec)*time.Second)
				m.Msg = []byte(`{"v":1,"body":"` + body + `"}`)
				return f.insert(t, m)
			}
			priv := put(uuid4(), "priv", "private SPL-1", 1)
			self := put(f.disc[0], ChannelIssues, "SPL-1 started", 2)
			cross := put(f.disc[1], ChannelIssues, "see SPL-1", 3)
			open := put(uuid4(), ChannelLobby, "open SPL-1", 4)
			f.post(t, f.b, "SPL-1 of another workspace")
			check := func(what string, got []string, want ...string) {
				t.Helper()
				if !reflect.DeepEqual(got, want) {
					t.Errorf("%s: %v, want %v", what, got, want)
				}
			}
			ids, titles := f.feedOf(t, "HUM-9", nil)
			check("an outsider", ids, self, cross, open)
			check("titles", titles, "SPL-2 i", "open SPL-1")
			ids, _ = f.feedOf(t, "HUM-9", func(q *IssueCommentQuery) { q.ReaderChannels = []string{"priv"} })
			check("a member of priv", ids, priv, self, cross, open)
			ids, _ = f.feedOf(t, "", func(q *IssueCommentQuery) { q.HideMsgs = []string{self} })
			check("no door, one message hidden", ids, priv, cross, open)
			ids, _ = f.feedOf(t, "", func(q *IssueCommentQuery) { q.AfterAt, q.AfterID, q.Limit = f.at.Add(time.Second), priv, 2 })
			check("after", ids, self, cross)
			ids, _ = f.feedOf(t, "", func(q *IssueCommentQuery) { q.Desc, q.BeforeAt, q.BeforeID = true, f.at.Add(4*time.Second), open })
			check("before, newest first", ids, cross, self, priv)
			ids, _ = f.feedOf(t, "", func(q *IssueCommentQuery) { q.HideBoxes = []string{"box-b"} })
			check("every topic touches a locked box", ids)
		})
	}
}
