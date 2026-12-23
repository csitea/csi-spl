// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"reflect"
	"testing"
	"time"
)

// Spec 212 row M2 (SPL-8921): a message that names an issue id gets that id
// as a tag. Memory always; Postgres with a DSN (PRE_PUSH_TIER=full).
//
//	go test ./internal/store -run 'IssueKeysIn|MessageIssueTag' -v

// TestIssueKeysInBoundaryTable is spec 212 4.2's table, plus the case of the
// prefix and a foreign prefix.
// RED CONTROL: drop issueKeyBounded's right-hand check and "SPL-12a" and
// "SPL-12.js" read 12; drop the fence range and the fenced key reads 12.
func TestIssueKeysInBoundaryTable(t *testing.T) {
	cases := []struct {
		name, body string
		want       []int
	}{
		{"exact", "See SPL-12 for details", []int{12}},
		{"12 vs 123", "SPL-123 and SPL-12", []int{123, 12}},
		{"prefix neighbours", "XSPL-12 1SPL-12 foo/SPL-12 @SPL-12 #SPL-12 a.SPL-12", nil},
		{"suffix neighbours", "SPL-12a SPL-12_bar SPL-12.js SPL-12-foo SPL-12/x SPL-12@x", nil},
		{"trailing punctuation", "Done (SPL-12). Also SPL-12, SPL-12:", []int{12}},
		{"leading zero", "SPL-012 SPL-12abc SPL-0", nil},
		{"empty", "", nil},
		{"quotes", `"see \"SPL-12\"" and 'SPL-123'`, []int{12, 123}},
		{"newline", "SPL-12\n", []int{12}},
		{"crlf", "SPL-12\r\n", []int{12}},
		{"fence and url", "```\nSPL-12\n``` https://x/SPL-12 www.x.io/SPL-12", nil},
		{"unclosed fence", "ok\n```\nSPL-12", nil},
		{"markdown link", "[SPL-12](/issues?issue=SPL-12)", nil},
		{"inline key alone", "`SPL-12`", []int{12}},
		{"inline code", "`fix SPL-12 now` and `git commit -m \"SPL-13\"`", nil},
		{"any case", "spl-7 and Spl-8", []int{7, 8}},
		{"foreign prefix", "CSI-35 and SPLX-3", nil},
		{"ten digits", "SPL-1234567890", nil},
	}
	for _, c := range cases {
		if got := issueKeysIn(c.body, "SPL"); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: issueKeysIn(%q) = %v, want %v", c.name, c.body, got, c.want)
		}
	}
	if got := issueKeysIn("SPL-12", "not a prefix"); got != nil {
		t.Errorf("a bad prefix reads %v", got)
	}
}

// issueTagFixture is a workspace with issues 1..3, another workspace with
// issue 1, and a message in the first.
type issueTagFixture struct {
	s    Store
	a, b string
	at   time.Time
}

func newIssueTagFixture(t *testing.T, s Store) issueTagFixture {
	t.Helper()
	f := issueTagFixture{s: s, a: newTenant(t, s), b: newTenant(t, s), at: time.Now().UTC().Truncate(time.Microsecond)}
	for _, tid := range []string{f.a, f.a, f.a, f.b} {
		task := uuid4()
		if _, err := s.(Issues).CreateIssue(context.Background(), Issue{TenantID: tid, Title: "i", TaskID: task, Discussions: []string{task}, CreatedBy: "HUM-1"}, f.at); err != nil {
			t.Fatal(err)
		}
	}
	return f
}

// post stores a card of a new topic in tid, sent by an agent, with body.
func (f issueTagFixture) post(t *testing.T, tid, body string) string {
	t.Helper()
	m := msgFor(tid, uuid4(), "box-b", f.at, f.at, `{"n":"`+uuid4()+`"}`)
	m.Channel, m.Body = "devel", body
	if _, err := f.s.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return m.MsgID
}

func (f issueTagFixture) edit(t *testing.T, tid, msgID, body string) {
	t.Helper()
	e := Edit{Body: body, Msg: []byte(`{"v":1}`), Env: []byte(`{"e":"` + uuid4() + `"}`), EditedBy: "CLE-07", EditedAt: f.at.Add(time.Second)}
	if _, err := f.s.ApplyEdit(context.Background(), tid, msgID, e); err != nil {
		t.Fatal(err)
	}
}

func (f issueTagFixture) manual(t *testing.T, tid, msgID, raw, source string) {
	t.Helper()
	w := MessageTagWrite{Tenant: tid, MsgID: msgID, Raw: raw, Source: source, By: "HUM-1", At: f.at}
	if _, err := f.s.(MessageTagStore).AddMessageTag(context.Background(), w); err != nil {
		t.Fatal(err)
	}
}

func tagsAre(t *testing.T, what string, got []MessageTag, want ...MessageTag) {
	t.Helper()
	if want == nil {
		want = []MessageTag{}
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("%s: tags %v, want %v", what, got, want)
	}
}

func auto(slug string) MessageTag   { return MessageTag{Slug: slug, Source: TagSourceAutoIssue} }
func manual(slug string) MessageTag { return MessageTag{Slug: slug, Source: TagSourceManual} }

// TestMessageIssueTagWriteEdit: an agent's message is tagged with its live
// workspace keys only (no unknown number, no foreign prefix, none in another
// workspace that lacks the issue); an edit adds the new key, drops the one
// that left and keeps the manual tags, a manual tag of a key included.
// RED CONTROL: drop syncIssueTagsTx from applyEditTx and spl-1 stays after
// the edit; drop the issue check (liveIssueNumbersSQL) and spl-99 is tagged.
func TestMessageIssueTagWriteEdit(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			msg := f.post(t, f.a, "SPL-1 and SPL-2, not SPL-99 nor CSI-1 nor `x SPL-3`")
			tagsAre(t, "write", msgTagsOf(t, s, f.a, msg), auto("spl-1"), auto("spl-2"))
			other := f.post(t, f.b, "SPL-2 is not an issue here")
			tagsAre(t, "other workspace", msgTagsOf(t, s, f.b, other))
			f.manual(t, f.a, msg, "keep-me", "")
			f.manual(t, f.a, msg, "SPL-3", "")
			f.edit(t, f.a, msg, "now SPL-2 and SPL-3 only")
			tagsAre(t, "edit", msgTagsOf(t, s, f.a, msg), manual("keep-me"), auto("spl-2"), manual("spl-3"))
			if topicTagExists(t, s, f.a, "spl-1") {
				t.Error("spl-1 is linked by nothing and must be pruned")
			}
			f.edit(t, f.a, msg, "no keys")
			tagsAre(t, "edit to none", msgTagsOf(t, s, f.a, msg), manual("keep-me"), manual("spl-3"))
		})
	}
}

// TestMessageIssueTagBackfillGoesOnEdit (SPL-8921): a back-filled tag goes
// when the edit takes its key out of the body.
// RED CONTROL: planIssueTags dropping only auto_issue keeps spl-1 here.
func TestMessageIssueTagBackfillGoesOnEdit(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			msg := f.post(t, f.a, "an old message")
			f.manual(t, f.a, msg, "SPL-1", TagSourceAutoIssueBackfill)
			f.edit(t, f.a, msg, "SPL-1 still here")
			tagsAre(t, "key kept", msgTagsOf(t, s, f.a, msg), MessageTag{Slug: "spl-1", Source: TagSourceAutoIssueBackfill})
			f.edit(t, f.a, msg, "the key is gone")
			tagsAre(t, "key gone", msgTagsOf(t, s, f.a, msg))
		})
	}
}

// TestMessageIssueTagGoesWithDeletedIssue (SPL-8921): a soft-deleted issue's
// automatic tags go, back-filled ones too, its manual ones stay; a message
// written after the delete is not tagged with it. The cascade delete takes
// its subtree's tags.
// RED CONTROL: drop dropIssueTagsTx from DeleteIssue and spl-1 stays on msg.
func TestMessageIssueTagGoesWithDeletedIssue(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			f := newIssueTagFixture(t, s)
			ctx := context.Background()
			msg := f.post(t, f.a, "SPL-1 and SPL-2")
			old := f.post(t, f.a, "old")
			f.manual(t, f.a, old, "SPL-1", TagSourceAutoIssueBackfill)
			hand := f.post(t, f.a, "by hand")
			f.manual(t, f.a, hand, "SPL-1", "")
			if _, err := s.(Issues).DeleteIssue(ctx, f.a, 1, "HUM-1", f.at); err != nil {
				t.Fatal(err)
			}
			tagsAre(t, "auto", msgTagsOf(t, s, f.a, msg), auto("spl-2"))
			tagsAre(t, "backfill", msgTagsOf(t, s, f.a, old))
			tagsAre(t, "manual", msgTagsOf(t, s, f.a, hand), manual("spl-1"))
			after := f.post(t, f.a, "SPL-1 again")
			tagsAre(t, "after the delete", msgTagsOf(t, s, f.a, after))
			if _, _, err := s.(Issues).DeleteIssueCascade(ctx, f.a, 2, "HUM-1", f.at); err != nil {
				t.Fatal(err)
			}
			tagsAre(t, "cascade", msgTagsOf(t, s, f.a, msg))
		})
	}
}
