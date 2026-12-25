package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"os"
	"slices"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 166 v0.3 row B5 (SPL-4323): GET /v1/operator/zombie-topics, the idle
// topic heads of the operator workspace (3.2 conditions 1, 2 and 6). Postgres
// under SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full); the memory store keeps no
// heads and answers 501. RED CONTROL (the tree before the row): the route
// does not exist, GET answers 404.

const zombiePath = "/v1/operator/zombie-topics"

// zombiePut stores one line of task at, the topic's card (msg_id = task id)
// when card is set: channel "" is a DM line between two agents. It answers
// the line's msg_id.
func zombiePut(t *testing.T, r *fleetTokensRig, task, channel string, card bool, at time.Time) string {
	t.Helper()
	return zombiePutExp(t, r, task, channel, card, at, at.Add(30*24*time.Hour))
}

// zombiePutExp is zombiePut with the line's expires_at (a line past
// retention, SPL-9117).
func zombiePutExp(t *testing.T, r *fleetTokensRig, task, channel string, card bool, at, expires time.Time) string {
	t.Helper()
	id := uuidV4()
	if card {
		id = task
	}
	from, to := "HUM-2", "ALL-0"
	if channel == "" {
		from, to = "CLE-07", "CLE-08"
	}
	inner := `{"v":1,"msg_id":"` + id + `","task_id":"` + task + `","from":"` + from + `","to":"` + to +
		`","kind":"note","body":"zombie","files":[]}`
	m := store.Message{TenantID: r.op, MsgID: id, TaskID: task, Channel: channel, TS: at,
		FromBox: "box-wui", FromID: from, ToBox: "box-wui", ToID: to, Kind: "note", Body: "zombie",
		Files: []byte("[]"), Msg: []byte(inner), Env: []byte(`{"msg":` + inner + `,"sig":""}`),
		ReceivedAt: at, ExpiresAt: expires}
	if _, err := r.e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return id
}

type zombieList struct {
	IdleDays   int    `json:"idle_days"`
	Limit      int    `json:"limit"`
	Order      string `json:"order"`
	Scope      string `json:"scope"`
	Expiring   *int   `json:"expiring"`
	IssueTopic *int   `json:"issue_topic"`
	Topics     []struct {
		TaskID    string `json:"task_id"`
		LastAt    string `json:"last_at"`
		LastMsgID string `json:"last_msg_id"`
	} `json:"topics"`
}

// getZombies is GET path as the operator admin, its status and its ids.
func getZombies(t *testing.T, r *fleetTokensRig, path string) (int, zombieList, []string) {
	t.Helper()
	code, body := call(t, r.e, r.op, http.MethodGet, path, r.admin, nil)
	raw, _ := json.Marshal(body)
	var v zombieList
	json.Unmarshal(raw, &v) //nolint:errcheck
	ids := []string{}
	for _, z := range v.Topics {
		ids = append(ids, z.TaskID)
	}
	return code, v, ids
}

// TestZombieTopicsMemoryUnsupported: the route exists on every hub (the red
// control's 404 is gone); the memory store answers 501, never an empty list.
func TestZombieTopicsMemoryUnsupported(t *testing.T) {
	if os.Getenv("SPOOL_TEST_PG_DSN") != "" {
		t.Skip("memory store only")
	}
	r := newFleetTokensRig(t)
	if code, _, _ := getZombies(t, r, zombiePath); code != http.StatusNotImplemented {
		t.Fatalf("GET %s on the memory store: %d, want 501 (404 = the route is missing)", zombiePath, code)
	}
}

// TestZombieTopicsListsIdleHeads: row B5's cases on Postgres.
func TestZombieTopicsListsIdleHeads(t *testing.T) {
	if os.Getenv("SPOOL_TEST_PG_DSN") == "" {
		t.Skip("topic heads need Postgres (SPOOL_TEST_PG_DSN)")
	}
	r := newFleetTokensRig(t)
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Microsecond)
	days := func(d int) time.Time { return now.Add(-time.Duration(d) * 24 * time.Hour) }
	idle, archived, dm, prio, young := uuidV4(), uuidV4(), uuidV4(), uuidV4(), uuidV4()
	zombiePut(t, r, idle, store.ChannelLobby, true, days(8))
	idleLast := zombiePut(t, r, idle, store.ChannelLobby, false, days(8).Add(time.Minute))
	zombiePut(t, r, archived, store.ChannelLobby, true, days(8))
	zombiePut(t, r, dm, "", true, days(8))
	zombiePut(t, r, prio, store.ChannelLobby, true, days(8))
	zombiePut(t, r, young, store.ChannelLobby, true, days(6))
	if _, err := r.e.st.SetArchived(ctx, r.op, archived, "HUM-2", days(8), true); err != nil {
		t.Fatal(err)
	}
	if _, err := r.e.st.(store.TopicPriorityStore).SetTopicPriority(ctx, r.op, prio, 3, "HUM-2", days(8)); err != nil {
		t.Fatal(err)
	}

	code, v, ids := getZombies(t, r, zombiePath+"?idle_days=7")
	if code != http.StatusOK {
		t.Fatalf("GET %s?idle_days=7: %d (404 = the route is missing)", zombiePath, code)
	}
	if !slices.Equal(ids, []string{idle}) {
		t.Fatalf("idle_days=7 listed %v, want only the idle topic %s (archived %s, dm %s, prioritised %s, idle 6 days %s)",
			ids, idle, archived, dm, prio, young)
	}
	// last_msg_id is the topic's latest line, not its card (SPL-5520 R7 W1:
	// a box tail that ends elsewhere keeps the topic).
	if got := v.Topics[0].LastMsgID; got != idleLast {
		t.Fatalf("idle topic last_msg_id %q, want its latest line %s (card %s)", got, idleLast, idle)
	}
	if v.IdleDays != 7 || v.Limit != 500 {
		t.Fatalf("answer idle_days %d limit %d, want 7 and the default 500", v.IdleDays, v.Limit)
	}
	if _, _, ids = getZombies(t, r, zombiePath); !slices.Equal(ids, []string{idle}) {
		t.Fatalf("default idle_days listed %v, want [%s]", ids, idle)
	}
	// idle_days=5: the 6-day topic joins, oldest first; limit=1 keeps the oldest.
	if _, _, ids = getZombies(t, r, zombiePath+"?idle_days=5"); !slices.Equal(ids, []string{idle, young}) {
		t.Fatalf("idle_days=5 listed %v, want [%s %s]", ids, idle, young)
	}
	if _, _, ids = getZombies(t, r, zombiePath+"?idle_days=5&limit=1"); !slices.Equal(ids, []string{idle}) {
		t.Fatalf("idle_days=5&limit=1 listed %v, want [%s]", ids, idle)
	}
	// order=newest (spec 041 section 7, SPL-5520): the young end first, so a
	// limit keeps the newest idle topic; order=oldest is the default.
	if _, v, ids = getZombies(t, r, zombiePath+"?idle_days=5&order=newest"); !slices.Equal(ids, []string{young, idle}) || v.Order != "newest" {
		t.Fatalf("idle_days=5&order=newest listed %v (order %q), want [%s %s] newest", ids, v.Order, young, idle)
	}
	if _, _, ids = getZombies(t, r, zombiePath+"?idle_days=5&order=newest&limit=1"); !slices.Equal(ids, []string{young}) {
		t.Fatalf("idle_days=5&order=newest&limit=1 listed %v, want [%s]", ids, young)
	}
	if _, v, _ = getZombies(t, r, zombiePath+"?idle_days=5"); v.Order != "oldest" {
		t.Fatalf("the default order is %q, want oldest", v.Order)
	}
	// Read only: the listed topic is still unarchived after every read.
	if _, _, ids = getZombies(t, r, zombiePath); !slices.Equal(ids, []string{idle}) {
		t.Fatalf("a second read listed %v: a read changed a head", ids)
	}
}

// TestZombieTopicsRefusals: bad numbers; the operator developer, an admin of
// another workspace and an anonymous caller (R7 W1).
func TestZombieTopicsRefusals(t *testing.T) {
	r := newFleetTokensRig(t)
	for _, q := range []string{"?idle_days=0", "?idle_days=x", "?idle_days=3651", "?limit=0", "?limit=5001", "?limit=-1", "?order=random", "?order=NEWEST", "?scope=private", "?scope=OPEN"} {
		if code, _, _ := getZombies(t, r, zombiePath+q); code != http.StatusBadRequest {
			t.Errorf("GET %s%s: %d, want 400", zombiePath, q, code)
		}
	}
	for name, who := range map[string][2]string{"operator developer": {r.op, r.dev}, "other workspace admin": {r.other, r.otherA}, "anonymous": {r.op, ""}} {
		if code, body := call(t, r.e, who[0], http.MethodGet, zombiePath, who[1], nil); code != http.StatusForbidden || body["permission"] != "operator.workspaces" {
			t.Errorf("GET %s as %s: %d %v, want 403 operator.workspaces", zombiePath, name, code, body)
		}
	}
}

// TestZombieTopicsOpenScope: scope=open (spec 041 section 7, SPL-5520 R7
// W4) lists only a topic any desk agent may post in; scope=all (the default)
// lists every idle topic as before.
func TestZombieTopicsOpenScope(t *testing.T) {
	if os.Getenv("SPOOL_TEST_PG_DSN") == "" {
		t.Skip("topic heads need Postgres (SPOOL_TEST_PG_DSN)")
	}
	r := newFleetTokensRig(t)
	ctx := context.Background()
	st := r.e.st.(*store.Postgres)
	now := time.Now().UTC().Truncate(time.Microsecond)
	at := now.Add(-2 * 24 * time.Hour)
	for _, c := range []string{"open-ch", "members", "humans", "ai-off", "scoped", "topic-scoped"} {
		if err := st.CreateChannel(ctx, store.Channel{TenantID: r.op, ChannelID: c, Name: c, CreatedBy: "HUM-2", CreatedAt: at}); err != nil {
			t.Fatal(err)
		}
	}
	err := pgx.BeginFunc(ctx, st.Pool(), func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', 'operator', true)`); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `UPDATE channels SET is_private = true WHERE tenant_id = $1 AND channel_id = 'members'`, r.op)
		return err
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := st.SetChannelHumansOnly(ctx, r.op, "humans", true, at); err != nil {
		t.Fatal(err)
	}
	off := false
	if err := st.SetChannelAIAgents(ctx, r.op, "ai-off", &off, at); err != nil {
		t.Fatal(err)
	}
	if err := st.SetPrivateScope(ctx, r.op, store.ScopeChannel, "scoped", true, at); err != nil {
		t.Fatal(err)
	}
	ids := map[string]string{}
	for _, c := range []string{"open-ch", "members", "humans", "ai-off", "scoped", "topic-scoped", store.ChannelLobby} {
		ids[c] = uuidV4()
		zombiePut(t, r, ids[c], c, true, at)
	}
	if err := st.SetPrivateScope(ctx, r.op, store.ScopeTopic, ids["topic-scoped"], true, at); err != nil {
		t.Fatal(err)
	}
	code, v, got := getZombies(t, r, zombiePath+"?idle_days=1&order=newest&scope=open")
	if code != http.StatusOK || v.Scope != "open" || !slices.Equal(got, []string{ids["open-ch"]}) {
		t.Fatalf("scope=open: %d %q %v, want 200 open [%s] (topics %v)", code, v.Scope, got, ids["open-ch"], ids)
	}
	if _, v, got = getZombies(t, r, zombiePath+"?idle_days=1"); v.Scope != "all" || len(got) != len(ids) {
		t.Fatalf("default scope: %q %v, want all and the %d topics %v", v.Scope, got, len(ids), ids)
	}
}

// TestZombieTopicsLeavesOutUnarchivable (SPL-9117): the list holds only a
// topic an archive can take. An idle topic with its card is a candidate; one
// whose every line is past retention (no card, no anchor: the archive
// answers not_found), one in #issues and one an issue rides on in another
// channel (both issue_topic) are left out and counted, whatever the limit. RED CONTROL (origin/master 13acbb8d3b): all
// three are listed and the answer carries no expiring / issue_topic count.
func TestZombieTopicsLeavesOutUnarchivable(t *testing.T) {
	if os.Getenv("SPOOL_TEST_PG_DSN") == "" {
		t.Skip("topic heads need Postgres (SPOOL_TEST_PG_DSN)")
	}
	r := newFleetTokensRig(t)
	now := time.Now().UTC().Truncate(time.Microsecond)
	days := func(d int) time.Time { return now.Add(-time.Duration(d) * 24 * time.Hour) }
	ctx := context.Background()
	carded, expired, issue, ridden := uuidV4(), uuidV4(), uuidV4(), uuidV4()
	zombiePut(t, r, carded, store.ChannelLobby, true, days(8))
	zombiePut(t, r, ridden, store.ChannelLobby, true, days(8))
	is := r.e.st.(store.Issues)
	if _, err := is.CreateIssueLabel(ctx, store.IssueLabel{TenantID: r.op, LabelID: store.IssueEpicLabel, Name: store.IssueEpicLabel, CreatedBy: "HUM-2"}, now); err != nil {
		t.Fatal(err)
	}
	if _, err := is.CreateIssue(ctx, store.Issue{Discussions: []string{testDiscussion}, TenantID: r.op, Title: "Epic", Priority: 2,
		Labels: []string{store.IssueEpicLabel}, TaskID: ridden, CreatedBy: "HUM-2"}, now); err != nil {
		t.Fatal(err)
	}
	zombiePutExp(t, r, expired, store.ChannelLobby, true, days(40), days(10))
	zombiePutExp(t, r, expired, store.ChannelLobby, false, days(39), days(9))
	zombiePut(t, r, issue, store.ChannelIssues, true, days(8))

	for _, q := range []string{"?idle_days=7", "?idle_days=7&order=newest", "?idle_days=7&limit=1"} {
		code, v, ids := getZombies(t, r, zombiePath+q)
		if code != http.StatusOK || !slices.Equal(ids, []string{carded}) {
			t.Fatalf("GET %s: %d %v, want 200 [%s] only (no card %s, #issues %s, issue %s)", q, code, ids, carded, expired, issue, ridden)
		}
		if v.Expiring == nil || *v.Expiring != 1 || v.IssueTopic == nil || *v.IssueTopic != 2 {
			t.Fatalf("GET %s: expiring %v issue_topic %v, want 1 and 2", q, v.Expiring, v.IssueTopic)
		}
	}
	// No candidate left: the counts still come back, the list is empty.
	if _, err := r.e.st.SetArchived(ctx, r.op, carded, "HUM-2", days(1), true); err != nil {
		t.Fatal(err)
	}
	code, v, ids := getZombies(t, r, zombiePath+"?idle_days=7")
	if code != http.StatusOK || len(ids) != 0 || v.Expiring == nil || *v.Expiring != 1 || v.IssueTopic == nil || *v.IssueTopic != 2 {
		t.Fatalf("no candidate: %d %v expiring %v issue_topic %v, want 200 [] 1 2", code, ids, v.Expiring, v.IssueTopic)
	}
}
