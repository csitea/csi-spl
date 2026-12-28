package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// rdb 0439's read_only_member policies (specs/025 section 14, SPL-9220): the
// database refuses a visitor's insert whatever the hub decided. Postgres only.

// readOnlyRig is one workspace with a stored message and document, and one
// insert per policy, each naming its author as $1.
type readOnlyRig struct {
	pg   *Postgres
	tid  string
	sqls map[string]string
}

func newReadOnlyRig(t *testing.T) readOnlyRig {
	t.Helper()
	pg := rlsStore(t)
	tid, msgID := rlsTenant(t, pg)
	var doc string
	if err := pg.inTenant(context.Background(), tid, func(tx pgx.Tx) error {
		if err := tx.QueryRow(context.Background(), `INSERT INTO workspace_doc (tenant_id, title, created_by) VALUES ($1, 'd', 'c-001') RETURNING id::text`, tid).Scan(&doc); err != nil {
			return err
		}
		_, err := tx.Exec(context.Background(), `INSERT INTO workspace_doc_item (tenant_id, doc_id, parent_id, ord) VALUES ($1, $2, NULL, 1)`, tid, doc)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	copyMsg := func(copied string) string {
		return `INSERT INTO messages (tenant_id, msg_id, task_id, ts, from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, expires_at, copied_from)
			SELECT tenant_id, gen_random_uuid(), task_id, ts, from_box, $1, to_box, to_id, kind, body, msg, env_sig, env, expires_at, ` + copied + `
			FROM messages WHERE msg_id = '` + msgID + `'`
	}
	revision := func(n string) string {
		return `INSERT INTO message_revisions (tenant_id, msg_id, revision, body, edited_by, edited_at) VALUES ('` + tid + `', '` + msgID + `', ` + n + `, 'b', $1, now())`
	}
	version := func(kind string) string {
		return `INSERT INTO workspace_doc_version (tenant_id, doc_id, version_no, actor, kind, start_doc_rev, end_doc_rev, doc_title)
			VALUES ('` + tid + `', '` + doc + `', 7, $1, '` + kind + `', 0, 0, 'd')`
	}
	return readOnlyRig{pg: pg, tid: tid, sqls: map[string]string{
		"messages":              copyMsg("NULL"),
		"message_reactions":     `INSERT INTO message_reactions (tenant_id, msg_id, actor, emoji) VALUES ('` + tid + `', '` + msgID + `', $1, 'x')`,
		"message_revisions":     revision("2"),
		"channels":              `INSERT INTO channels (tenant_id, channel_id, name, created_by) VALUES ('` + tid + `', 'ro-chan', 'ro', $1)`,
		"workspace_doc":         `INSERT INTO workspace_doc (tenant_id, title, created_by) VALUES ('` + tid + `', 'x', $1)`,
		"workspace_doc_version": version("edit"),
		"issues": `INSERT INTO issues (tenant_id, number, title, task_id, created_by, updated_by)
			VALUES ('` + tid + `', 990001, 't', gen_random_uuid(), $1, $1)`,
		// rows that record an older author, never refused
		"older messages":              copyMsg("gen_random_uuid()"),
		"older message_revisions":     revision("1"),
		"older workspace_doc_version": version("baseline"),
	}}
}

var errReadOnlyRollback = errors.New("rollback")

// refused runs one insert as author in the workspace's scope, after pre, and
// always rolls back; true = the database answered 42501.
func (r readOnlyRig) refused(t *testing.T, name, author, pre string) bool {
	t.Helper()
	ctx := context.Background()
	var insErr error
	err := r.pg.inTenant(ctx, r.tid, func(tx pgx.Tx) error {
		if pre != "" {
			if _, err := tx.Exec(ctx, pre); err != nil {
				return err
			}
		}
		_, insErr = tx.Exec(ctx, r.sqls[name], author)
		return errReadOnlyRollback
	})
	if !errors.Is(err, errReadOnlyRollback) {
		t.Fatalf("%s: %v", name, err)
	}
	var pe *pgconn.PgError
	if errors.As(insErr, &pe) && pe.Code == "42501" {
		return true
	}
	if insErr != nil {
		t.Fatalf("%s as %s: %v", name, author, insErr)
	}
	return false
}

var readOnlyTables = []string{"messages", "message_reactions", "message_revisions", "channels", "issues", "workspace_doc", "workspace_doc_version"}

// A visitor's row is refused on every table; a developer's, an architect's,
// an agent's and a visitor-and-developer's is not. RED CONTROL: with the
// policy dropped in the same transaction the visitor's row lands.
func TestReadOnlyMemberInsertRefused(t *testing.T) {
	r := newReadOnlyRig(t)
	visitor := admitAs(t, r.pg, r.tid, rbac.Visitor)
	both := admitAs(t, r.pg, r.tid, rbac.Developer)
	if err := r.pg.SetMemberRoles(context.Background(), r.tid, both, []string{rbac.Visitor, rbac.Developer}, rbac.Visitor, nil); err != nil {
		t.Fatal(err)
	}
	passes := map[string]string{"developer": admitAs(t, r.pg, r.tid, rbac.Developer), "architect": admitAs(t, r.pg, r.tid, rbac.Architect),
		"visitor and developer": both, "an agent": "c-001"}
	for _, table := range readOnlyTables {
		if !r.refused(t, table, visitor, "") {
			t.Errorf("%s: a visitor's insert landed", table)
		}
		for who, id := range passes {
			if r.refused(t, table, id, "") {
				t.Errorf("CONTROL: %s: the insert of %s was refused", table, who)
			}
		}
		if r.refused(t, table, visitor, `DROP POLICY read_only_member ON `+table) {
			t.Errorf("RED CONTROL: %s: refused without the policy, so something else refuses it", table)
		}
	}
	for _, name := range []string{"older messages", "older message_revisions", "older workspace_doc_version"} {
		if r.refused(t, name, visitor, "") {
			t.Errorf("%s: another member's write that records a visitor as the older author was refused", name)
		}
	}
}

// The policy asks each table's own permission through the workspace's list:
// notes.send granted to the visitor role opens messages, reactions and edits
// and nothing else; a tester (no channels.manage) who is no visitor is never
// refused, so no existing role changed.
func TestReadOnlyMemberFollowsWorkspaceGrants(t *testing.T) {
	r := newReadOnlyRig(t)
	ctx := context.Background()
	visitor, tester := admitAs(t, r.pg, r.tid, rbac.Visitor), admitAs(t, r.pg, r.tid, rbac.Tester)
	if err := r.pg.SetRoleCells(ctx, r.tid, "HUM-1", []RoleCell{cellOf(rbac.NotesSend, rbac.Visitor, true)}, time.Now()); err != nil {
		t.Fatal(err)
	}
	opened := map[string]bool{"messages": true, "message_reactions": true, "message_revisions": true}
	for _, table := range readOnlyTables {
		if got := r.refused(t, table, visitor, ""); got == opened[table] {
			t.Errorf("%s with notes.send granted: refused %v, want %v", table, got, !opened[table])
		}
		if r.refused(t, table, tester, "") {
			t.Errorf("%s: a tester was refused: the policy must only bind a visitor", table)
		}
	}
}

// An admin who takes the visitor role away again opens the member's writes at
// once: the policy reads the role set of the moment, nothing is cached. RED
// CONTROL: the same member before the change is refused on every table.
func TestReadOnlyMemberVisitorTakenAway(t *testing.T) {
	r := newReadOnlyRig(t)
	member := admitAs(t, r.pg, r.tid, rbac.Visitor)
	for _, table := range readOnlyTables {
		if !r.refused(t, table, member, "") {
			t.Errorf("RED CONTROL: %s: the visitor's insert landed before the role was taken away", table)
		}
	}
	if err := r.pg.SetMemberRoles(context.Background(), r.tid, member, []string{rbac.Developer}, rbac.Developer, nil); err != nil {
		t.Fatal(err)
	}
	for _, table := range readOnlyTables {
		if r.refused(t, table, member, "") {
			t.Errorf("%s: still refused after the admin took visitor away", table)
		}
	}
}
