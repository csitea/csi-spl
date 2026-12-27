package store

import (
	"context"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/jackc/pgx/v5"
)

// dmPointersSQL is ViewDMPointers' read (dm_pointers.go). Each direction of
// the pair is one arm: the person's lines to the agent (a tag stored to the
// agent's box, or to box-wui for a browser channel post) and the agent's lines
// to the person. An arm is a range of rdb 0433's messages_pair_channel
// (tenant_id, from_id, to_id, received_at) over channel lines outside a loop,
// read newest first with no fence, so the LIMIT reaches the scan: the
// archived probe runs per line under it and the arm stops at the page. The
// read costs the page, not the pair's history (SPL-9749 part 3: prd HUM-10's
// DM with one agent passed the 5 s view limit when every channel line of the
// pair was materialized and sorted). An archived line still costs its probe.
// The arms' pages merge into the page. Each arm leads with an equality on
// both ids, so the ORDER BY .. LIMIT cannot tempt the planner into the
// backward walk of messages_received over the whole tenant that once found
// nothing for a pair that never met (the rows=1 misestimate of
// view_postgres.go). The agent's boxes are the peer's box, or
// every pinned box of the tenant when the peer names none. door is the read
// door (rdb 0028) on the line's channel, off for the door-off rig. The
// page's full rows are joined back by key.
// Without 0433 an arm reads the viewer's inbox; no hub serves without it:
// wf 20_hub-build-deploy.yml's step "Apply DB migrations before rolling"
// precedes the roll, and a failed migration fails the job before it.
// Parameters: $1 tenant, $2 now, $3 viewer, $4 agent, $5 agent box ("" =
// any), $6 box-wui, $7 lobby, $8 limit, then the door's $9 public channels
// and $10 the reader's created channels.
func dmPointersSQL(door bool) string {
	boxes := `(CASE WHEN $5::text = '' THEN ARRAY(SELECT p.box_id FROM pins p WHERE p.tenant_id = $1) ELSE ARRAY[$5::text] END)`
	both := " AND m.expires_at > $2 AND m.channel IS NOT NULL AND m.loop_id IS NULL" // spec 182 5.2
	if door {
		both += " AND (m.channel = ANY($9::text[]) OR m.channel = ANY($10::text[]))"
	}
	arm := func(where string) string {
		return `(SELECT m.msg_id, m.received_at FROM messages m
			WHERE m.tenant_id = $1 AND ` + where + both + archivedHideSQL("m", "$1", "$7::text") + `
			ORDER BY m.received_at DESC, m.msg_id::text DESC
			LIMIT $8)`
	}
	return `WITH p AS MATERIALIZED (
			SELECT a.msg_id FROM (` +
		arm(`m.from_id = $3 AND m.to_id = $4 AND m.to_box = ANY(`+boxes+` || $6::text)`) + `
			UNION ALL ` +
		arm(`m.from_id = $4 AND m.to_id = $3 AND m.from_box = ANY(`+boxes+`)`) + `) a
			ORDER BY a.received_at DESC, a.msg_id::text DESC
			LIMIT $8)
		SELECT c.msg_id::text, c.received_at, c.env, c.edited_at, c.edited_by,
			CASE WHEN c.edited_at IS NULL THEN 0 ELSE COALESCE((SELECT MAX(revision)
				FROM message_revisions r WHERE r.tenant_id = c.tenant_id AND r.msg_id = c.msg_id), 0) END,
			c.is_parent, c.typed_by, c.responsible, c.ref_task_id::text, c.mirror_of::text, c.kind, c.kind_set_at, c.kind_set_by, ` + moveCols("c") + `, c.note_to_self
		FROM p JOIN messages c ON c.tenant_id = $1 AND c.msg_id = p.msg_id
		ORDER BY c.received_at DESC, c.msg_id::text DESC`
}

func (s *Postgres) ViewDMPointers(ctx context.Context, tenant string, q DMPointerQuery) ([]ViewMsg, error) {
	if q.Viewer == "" || q.Agent == "" {
		return nil, nil
	}
	args := []any{tenant, q.Now, q.Viewer, q.Agent, q.AgentBox, msg.PeersToBox, q.Lobby, dmPointerLimit(q.Limit)}
	if q.Reader != "" {
		args = append(args, PublicChannels, q.ReaderChannels)
	}
	p := &topicPage{idx: map[string]int{}}
	err := s.queryTenant(ctx, tenant, dmPointersSQL(q.Reader != ""), args, func(rows pgx.Rows) error {
		v, err := scanViewMsg(rows)
		if err != nil {
			return err
		}
		p.add(v)
		return nil
	})
	if err != nil {
		return nil, err
	}
	return p.finish(ctx, s, tenant)
}
