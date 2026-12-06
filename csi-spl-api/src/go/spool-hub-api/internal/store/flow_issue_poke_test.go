package store

import (
	"context"
	"fmt"
	"os/exec"
	"path/filepath"
	"testing"
	"time"
)

// SPL-7376 (spec 042 K1): the WUI pokes an agent mentioned in an issue
// comment with a link to the issue (`<origin>/issues?issue=<KEY>`), not to a
// topic. The hub folds that poke into the member's mention on the issue's
// discussion task, as it folds a topic-link poke into its topic's mention.
// Memory and, with SPOOL_TEST_PG_DSN, Postgres.
func TestFlowIssuePokeFolds(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			fe := s.(FlowEvents)
			is, ok := s.(Issues)
			if !ok {
				t.Skip("no issues")
			}
			ctx := context.Background()
			base := time.Now().UTC().Truncate(time.Microsecond)
			tid := newTenant(t, s)
			task := uuid4()
			iss, err := is.CreateIssue(ctx, Issue{Discussions: []string{uuid4()}, TenantID: tid, Title: "t", TaskID: task, CreatedBy: "HUM-9"}, base)
			if err != nil {
				t.Fatal(err)
			}
			n := 0
			post := func(from, to, channel, task, body string) Message {
				t.Helper()
				n++
				at := base.Add(time.Duration(n) * time.Second)
				m := msgFor(tid, task, "box-a", at, at, "env-"+uuid4())
				m.FromID, m.ToID, m.Channel, m.Body = from, to, channel, body
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				return m
			}
			poke := func(to, key string) Message {
				t.Helper()
				return post("HUM-2", to, "", uuid4(), "HUM-2 needs you in https://x/issues?issue="+key+`: "look"`)
			}
			key := IssueKey(IssuePrefixDefault, iss.Number)
			comment := post("HUM-2", "", ChannelIssues, task, "@HUM-1 look") // the issue comment: a mention for 1
			poke("HUM-1", key)                                               // folds into that mention
			unmentioned := poke("HUM-3", key)                                // no mention of 3: a poke
			stray := poke("HUM-1", IssueKey(IssuePrefixDefault, iss.Number+1000))
			other := poke("HUM-1", IssueKey("ABC", iss.Number))

			read := func(member string) string {
				t.Helper()
				p, err := fe.FlowRead(ctx, FlowQuery{Tenant: tid, Member: member, Limit: 30, Now: base.Add(time.Hour)})
				if err != nil {
					t.Fatal(err)
				}
				out := ""
				for _, e := range p.Events {
					out += e.Kind + ":" + e.MsgID + "|"
				}
				return out
			}
			want1 := fmt.Sprintf("poke:%s|poke:%s|mention:%s|", other.MsgID, stray.MsgID, comment.MsgID)
			if got := read("HUM-1"); got != want1 {
				t.Fatalf("HUM-1 flow\n got %s\nwant %s (the issue poke folds; an unknown issue or another prefix does not)", got, want1)
			}
			if got, want := read("HUM-3"), "poke:"+unmentioned.MsgID+"|"; got != want {
				t.Fatalf("HUM-3 flow\n got %s\nwant %s", got, want)
			}
		})
	}
}

func TestPokeIssue(t *testing.T) {
	for body, want := range map[string]string{
		`HUM-10 needs you in https://<<run-time>>.csitea.net/issues?issue=SPL-7376: "look"`: "SPL-7376",
		`c-004 needs you in /issues?issue=AB1-2: ""`:                                        "AB1-2",
		`HUM-10 needs you in https://x/issues?issue=SPL-7 "look"`:                           "",
		`please: HUM-10 needs you in https://x/issues?issue=SPL-7: "x"`:                     "",
		`HUM-10 needs you in https://x/issues?issue=spl-7: "x"`:                             "",
		`HUM-10 needs you in https://x/issues?issue=SPL-: "x"`:                              "",
		`HUM-10 needs you in https://x/t/6b1f8f9e-2a59-4d0e-9a51-0b8c3f3a2d10: "x"`:         "",
	} {
		prefix, number := PokeIssue(body)
		got := ""
		if prefix != "" {
			got = IssueKey(prefix, number)
		}
		if got != want {
			t.Errorf("PokeIssue(%q) = %q, want %q", body, got, want)
		}
	}
}

// TestPokeIssueParityWithNode: the issue-link DM mention-poke.mjs writes is one
// PokeIssue reads its key back from (node on PATH).
func TestPokeIssueParityWithNode(t *testing.T) {
	node := parityNode(t, "Go PokeIssue against mention-poke.mjs pokeBody")
	abs, err := filepath.Abs(filepath.Join(wuiUtils, "mention-poke.mjs"))
	if err != nil {
		t.Fatal(err)
	}
	script := `import(process.argv[1]).then((m) => process.stdout.write(m.pokeBody({
		author: 'HUM-10@box-a', link: m.issueLink('https://example.com//', 'SPL-7376'), text: 'look',
	})))`
	out, err := exec.Command(node, "-e", script, "file://"+abs).Output()
	if err != nil {
		t.Skipf("node could not load mention-poke.mjs: %v", err)
	}
	if prefix, number := PokeIssue(string(out)); prefix != "SPL" || number != 7376 {
		t.Errorf("PokeIssue(%q) = %q %d, want SPL 7376", out, prefix, number)
	}
}
