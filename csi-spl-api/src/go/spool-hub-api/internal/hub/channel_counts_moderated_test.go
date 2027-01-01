package hub_test

import (
	"context"
	"encoding/base64"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// In the demo workspace a channel's count, unread, posters and last line are
// those of its topic list (the lobby's: of its page) for the same reader, a
// moderator's too, with no lock, another's and the reader's own.
// RED CONTROLS: mod left out of viewChannelStats; "lr.mod = mod" taken out;
// Topics or Msgs out of LineSkip.skips (Memory) or LineSkip.sql (Postgres).
func TestChannelCountsFollowModeratedList(t *testing.T) {
	for _, lock := range []string{"none", "another's", "the member's"} {
		t.Run(lock, func(t *testing.T) { moderatedCounts(t, lock) })
	}
}

func moderatedCounts(t *testing.T, lock string) {
	e, demo := demoEnv(t)
	ctx, now := context.Background(), time.Now()
	r := &viewRig{e: e, tid: demo, own: e.box(demo, "box-own", "CLE-01"), owner: seat(t, e, demo, rbac.Developer), admin: seat(t, e, demo, rbac.Admin)}
	e.pin(demo, r.own)
	for _, ch := range []string{"side", "east", "far"} {
		r.channel(t, ch)
	}
	const sh, own, all = "CLE-02@box-sh", "CLE-01@box-own", "ALL-0@box-wui"
	a, b, c, d := uuidV4(), uuidV4(), uuidV4(), uuidV4()
	a1 := r.line(t, a, "side", sh, all, "numbat opens", 1)
	r.line(t, a, "side", "CLE-03@box-sh", all, "numbat again", 2)
	a3 := r.line(t, a, "east", sh, all, "numbat east", 3)
	b1 := r.line(t, b, "side", sh, all, "bilby opens", 4)
	b2 := r.line(t, b, "side", sh, all, "bilby again", 5)
	c1 := r.line(t, c, "side", own, all, "quoll opens", 6)
	l1 := r.line(t, lobby, store.ChannelLobby, sh, all, "lobby one", 7)
	l2 := r.line(t, lobby, store.ChannelLobby, own, all, "lobby two", 8)
	l3 := r.line(t, lobby, store.ChannelLobby, sh, all, "lobby three", 9)
	d1 := r.line(t, d, "side", sh, all, "dunnart opens", 10)
	f1 := r.line(t, uuidV4(), "far", sh, all, "kowari opens", 11)
	for _, id := range []string{a1, b2, l3, d1, f1} {
		if err := e.st.(store.MessageModeration).SetHidden(ctx, demo, id, true, r.admin, now); err != nil {
			t.Fatal(err)
		}
	}
	if lock != "none" {
		lockTo(t, e, demo, r.own, map[string]string{"another's": seat(t, e, demo, rbac.Developer), "the member's": r.owner}[lock])
	}
	type row struct {
		n, posters int
		last       string
	}
	member := map[string]row{"side": {3, 2, c1}, "east": {1, 1, a3}, "far": {}, "lobby": {2, 2, l2}}
	if lock == "another's" {
		member["side"], member["lobby"] = row{2, 1, b2}, row{1, 1, l1}
	}
	moderator := map[string]row{"side": {6, 3, d1}, "east": {1, 1, a3}, "far": {1, 1, f1}, "lobby": {3, 2, l3}}
	if lock != "none" {
		moderator["side"], moderator["lobby"] = row{5, 2, d1}, row{2, 1, l3}
	}
	old := base64.RawURLEncoding.EncodeToString([]byte(now.Add(-time.Hour).UTC().Format(time.RFC3339Nano) + "|x"))
	for hum, chans := range map[string]map[string]row{r.owner: member, r.admin: moderator} {
		for ch, w := range chans {
			if _, sum := r.topics(t, "channel="+ch, hum); sum != w.n {
				t.Errorf("%s moderator %v: the list has %d lines, want %d", ch, hum == r.admin, sum, w.n)
			}
			for _, q := range []string{"", "read=" + ch + "~" + old} {
				s := r.stat(t, ch, q, hum)
				cur, _ := base64.RawURLEncoding.DecodeString(s.Cursor)
				if _, id, _ := strings.Cut(string(cur), "|"); s.Count != w.n || s.Unread != w.n || s.Members.Posters != w.posters || id != w.last {
					t.Errorf("%s?%s moderator %v: count %d unread %d posters %d last %s, want %+v as the list", ch, q, hum == r.admin, s.Count, s.Unread, s.Members.Posters, id, w)
				}
			}
		}
	}
	// two archived topics, one of them not in the member's list, come off once
	for _, id := range []string{a1, b1} {
		if _, err := e.st.(store.TopicArchive).SetArchived(ctx, demo, id, r.owner, time.Now(), true); err != nil {
			t.Fatal(err)
		}
	}
	if m, o := r.stat(t, "side", "", r.owner).Unread, r.stat(t, "side", "", r.admin).Unread; m != member["side"].n-2 || o != moderator["side"].n-4 {
		t.Errorf("with two topics archived: unread %d and %d, want %d and %d", m, o, member["side"].n-2, moderator["side"].n-4)
	}
}
