package store

import (
	"context"
	"slices"
	"testing"
	"time"
)

// SPL-7917 (owner msg f9449d18, option B): under WithTailChannel a box reads
// every non-private row of the task in that channel, not only what it sent,
// was sent or was delivered (CLE-34986). Non-private: the row's channel is
// the named one (a DM - channel NULL - and a row of another channel stay
// out) and it is outside a private scope. CONTROLS: without the ctx the box
// reads only its own rows; another tenant's row of the same task id never
// shows; a private-scope channel reads nothing beyond the box's own.
// Memory and Postgres must agree; with SPOOL_TEST_PG_DSN this runs on both.
func TestBoxTailReadsItsChannelRows(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			tid, other, task := newTenant(t, s), newTenant(t, s), uuid4()
			for _, tn := range []string{tid, other} {
				for _, ch := range []string{"ops", "side"} {
					if err := s.CreateChannel(ctx, Channel{TenantID: tn, ChannelID: ch, Name: ch, CreatedBy: "wui", CreatedAt: now}); err != nil {
						t.Fatal(err)
					}
				}
			}
			row := func(tenant, channel, fromBox, toBox, from, to, body string, at int) string {
				t.Helper()
				m := msgFor(tenant, task, toBox, now.Add(time.Duration(at)*time.Second), now, "env-"+body)
				m.Channel, m.FromBox, m.FromID, m.ToID, m.Body = channel, fromBox, from, to, body
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				return "env-" + body
			}
			owner := row(tid, "ops", "box-wui", "box-wui", "HUM-10", "ALL-0", "owner", -9)
			reply := row(tid, "ops", "box-a", "box-wui", "c-002", "HUM-10", "reply", -8)
			mine := row(tid, "ops", "box-x", "box-wui", "c-001", "HUM-10", "mine", -7)
			row(tid, "", "box-a", "box-b", "c-002", "c-005", "dm", -6)
			row(tid, "side", "box-a", "box-wui", "c-002", "HUM-10", "side", -5)
			row(other, "ops", "box-a", "box-wui", "c-002", "HUM-10", "other-tenant", -4)

			read := func(c context.Context, tenant string) []string {
				t.Helper()
				envs, err := s.BoxTaskEnvelopes(c, tenant, task, "box-x", now)
				if err != nil {
					t.Fatal(err)
				}
				out := make([]string, len(envs))
				for i, e := range envs {
					out[i] = string(e)
				}
				return out
			}
			if got := read(ctx, tid); !slices.Equal(got, []string{mine}) {
				t.Fatalf("CONTROL (CLE-34986): no channel ctx reads %v, want only the box's own row", got)
			}
			wide := WithTailChannel(ctx, "ops")
			if got, want := read(wide, tid), []string{owner, reply, mine}; !slices.Equal(got, want) {
				t.Fatalf("a seated member's box reads %v, want %v (no DM, no #side row)", got, want)
			}
			if got := read(wide, other); len(got) != 1 || got[0] != "env-other-tenant" {
				t.Fatalf("CONTROL: the other tenant reads %v, want only its own row", got)
			}
			if err := s.(DedicatedStore).SetPrivateScope(ctx, tid, ScopeChannel, "ops", true, now); err != nil {
				t.Fatal(err)
			}
			if got := read(wide, tid); len(got) != 0 {
				t.Fatalf("CONTROL: a private-scope channel reads %v, want none", got)
			}
		})
	}
}
