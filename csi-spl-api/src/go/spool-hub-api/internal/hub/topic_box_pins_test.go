package hub_test

import (
	"context"
	"fmt"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// pinTopic is a new topic with one line (pinLine).
func pinTopic(t *testing.T, e *env, tenant, channel, to string) string {
	t.Helper()
	return pinLine(t, e, tenant, uuidV4(), channel, to)
}

// pinLine stores a line in task from an agent to `to`, in channel ("" = a
// DM), and returns task.
func pinLine(t *testing.T, e *env, tenant, task, channel, to string) string {
	t.Helper()
	id, now := uuidV4(), time.Now().UTC()
	m := store.Message{TenantID: tenant, MsgID: id, TaskID: task, Channel: channel, IsParent: 1, TS: now, FromBox: "box-x", FromID: "CLE-07",
		ToBox: "box-wui", ToID: to, Kind: "note", Body: "topic " + id, Files: []byte(`[]`), Msg: []byte(`{"v":1}`),
		Env: []byte(`{"id":"` + id + `"}`), ReceivedAt: now, ExpiresAt: now.Add(24 * time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), m); err != nil {
		t.Fatal(err)
	}
	return task
}

// listedPins is box_pins per task of a list read's rows (key topics or lines).
func listedPins(t *testing.T, e *env, tenant, as, path, key string) map[string]string {
	t.Helper()
	code, body := call(t, e, tenant, http.MethodGet, path, as, nil)
	rows, _ := body[key].([]any)
	if code != http.StatusOK || len(rows) == 0 {
		t.Fatalf("GET %s: %d %v", path, code, body)
	}
	out := map[string]string{}
	for _, raw := range rows {
		row := raw.(map[string]any)
		out[row["task_id"].(string)] = fmt.Sprint(boxPinsOf(t, row)) // fails on a row with no box_pins list
	}
	return out
}

// Spec 164 row D2: GET and PUT a discussion's box pins and the box_pins of
// every topic row. The CONTROLS are the row's: 403 without tenant.settings,
// 404 for a topic the caller cannot read, 400 for an unknown or revoked box,
// 400 for a box outside a pinned channel's list (owner QD2), and a topic in a
// default channel is pinned, not refused (owner QD1).
func TestTopicBoxPinsAPI(t *testing.T) {
	e := rbacEnv(t)
	ctx := context.Background()
	ta, _ := e.tenant()
	tb, _ := e.tenant()
	admin, dev, adminB := seat(t, e, ta, rbac.Admin), seat(t, e, ta, rbac.Developer), seat(t, e, tb, rbac.Admin)
	if code, out := call(t, e, ta, http.MethodPost, "/v1/channels", admin, map[string]string{"channel": "deploys", "name": "Deploys"}); code != http.StatusCreated {
		t.Fatalf("create: %d %v", code, out)
	}
	for _, b := range []string{"box-x", "box-y", "box-r"} {
		pinBox(t, e, ta, b)
	}
	if err := e.st.RevokePin(ctx, ta, "box-r", time.Now().Add(time.Millisecond), time.Now()); err != nil {
		t.Fatal(err)
	}
	pinBox(t, e, tb, "box-b")
	lob, plain, dm := pinTopic(t, e, ta, "lobby", dev), pinTopic(t, e, ta, "deploys", admin), pinTopic(t, e, ta, "", dev)
	pinLine(t, e, ta, lobby, "lobby", dev) // the container holds a line, so only its own rule refuses it
	path := func(task string) string { return "/v1/topics/" + task + "/box-pins" }
	put := func(task, as string, boxes ...string) (int, map[string]any) {
		return call(t, e, ta, http.MethodPut, path(task), as, map[string]any{"box_pins": append([]string{}, boxes...)})
	}
	refused := func(what string, code int, body map[string]any, status int, token string) {
		t.Helper()
		if code != status || body["error"] != token {
			t.Fatalf("CONTROL %s: %d %v, want %d %s", what, code, body, status, token)
		}
	}
	// want reads the answer: the topic's own list, the channel's, the effective one.
	want := func(task, as, own, channel, effective string) {
		t.Helper()
		code, b := call(t, e, ta, http.MethodGet, path(task), as, nil)
		if got := fmt.Sprint(b["box_pins"], b["channel_box_pins"], b["effective"]); code != http.StatusOK || b["task_id"] != task ||
			got != own+" "+channel+" "+effective || b["is_pinned"] != (own != "[]") {
			t.Fatalf("GET as %s: %d %v, want %s %s %s", as, code, b, own, channel, effective)
		}
	}

	want(lob, dev, "[]", "[]", "[]")
	code, body := put(lob, dev, "box-x")
	refused("developer PUT", code, body, http.StatusForbidden, "forbidden")
	want(lob, dev, "[]", "[]", "[]")

	// QD1: a discussion in #lobby is pinned; sorted, deduped.
	if code, body := put(lob, admin, "box-y", " box-x", "box-y"); code != http.StatusOK || fmt.Sprint(body["box_pins"]) != "[box-x box-y]" || body["channel"] != "lobby" {
		t.Fatalf("PUT in a default channel: %d %v", code, body)
	}
	want(lob, dev, "[box-x box-y]", "[]", "[box-x box-y]")

	// 404 unknown_topic for both verbs: the admin is no end of the DM; no such
	// topic; no uuid; the lobby itself is no topic. A caller who may neither
	// read nor pin gets 404 too, never 403.
	for _, c := range [][2]string{{dm, admin}, {plain, dev}, {uuidV4(), admin}, {"not-a-uuid", admin}, {lobby, admin}} {
		code, body := put(c[0], c[1], "box-x")
		refused("PUT "+c[0], code, body, http.StatusNotFound, "unknown_topic")
		code, body = call(t, e, ta, http.MethodGet, path(c[0]), c[1], nil)
		refused("GET "+c[0], code, body, http.StatusNotFound, "unknown_topic")
	}
	for _, bad := range []string{"box-z", "box-r", "box-b", "Bad Box"} {
		code, body := put(lob, admin, "box-x", bad)
		refused("PUT "+bad, code, body, http.StatusBadRequest, "unknown_box")
	}
	code, body = call(t, e, ta, http.MethodPut, path(lob), admin, map[string]any{})
	refused("no box_pins", code, body, http.StatusBadRequest, "bad_json")
	if code, _ := put(lob, adminB, "box-x"); code == http.StatusOK {
		t.Fatal("B's admin set A's topic pins")
	}
	want(lob, dev, "[box-x box-y]", "[]", "[box-x box-y]")

	// QD2: only the boxes in both lists.
	if err := e.st.SetChannelBoxPins(ctx, ta, "deploys", []string{"box-x"}, admin); err != nil {
		t.Fatal(err)
	}
	want(plain, admin, "[]", "[box-x]", "[box-x]")
	code, body = put(plain, admin, "box-x", "box-y")
	refused("a box outside the channel's list", code, body, http.StatusBadRequest, "topic_box_outside_channel")
	want(plain, admin, "[]", "[box-x]", "[box-x]")
	if code, body := put(plain, admin, "box-x"); code != http.StatusOK {
		t.Fatalf("a box in both lists: %d %v", code, body)
	}
	// The channel moves to box-y later: the lists share no box, so none runs it.
	if err := e.st.SetChannelBoxPins(ctx, ta, "deploys", []string{"box-y"}, admin); err != nil {
		t.Fatal(err)
	}
	want(plain, admin, "[box-x]", "[box-y]", "[]")

	// Every topic row carries box_pins: a channel's list, the whole list, the
	// Flow's lines and the issues' list; [] = no topic pin.
	other := pinTopic(t, e, ta, "lobby", dev)
	for _, c := range [][2]string{{"/v1/view/topics?channel=lobby", "topics"}, {"/v1/view/topics", "topics"}, {"/v1/view/flow?fold=day", "lines"}} {
		if got := listedPins(t, e, ta, dev, c[0], c[1]); got[lob] != "[box-x box-y]" || got[other] != "[]" {
			t.Fatalf("GET %s box_pins: %v", c[0], got)
		}
	}
	code, body = call(t, e, ta, http.MethodPost, "/v1/issues", dev, map[string]any{"title": "pinned issue"})
	if code != http.StatusCreated {
		t.Fatalf("issue: %d %v", code, body)
	}
	issue := issueOf(t, body)["task_id"].(string)
	if got := listedPins(t, e, ta, dev, "/v1/view/topics?channel=issues", "topics"); got[issue] != "[]" {
		t.Fatalf("issue row box_pins: %v", got)
	}
	if err := e.st.SetTopicBoxPins(ctx, ta, issue, []string{"box-x"}, admin); err != nil {
		t.Fatal(err)
	}
	if got := listedPins(t, e, ta, dev, "/v1/view/topics?channel=issues", "topics"); got[issue] != "[box-x]" {
		t.Fatalf("pinned issue row box_pins: %v", got)
	}

	// [] clears the pin: back to the channel's list.
	if code, body := put(plain, admin); code != http.StatusOK || body["is_pinned"] != false || fmt.Sprint(body["effective"]) != "[box-y]" {
		t.Fatalf("clear: %d %v", code, body)
	}
}
