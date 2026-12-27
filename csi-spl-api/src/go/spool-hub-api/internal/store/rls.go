package store

import (
	"context"
	"errors"
	"regexp"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// Row level security scopes (rdb 0014, specs/017 FR-SEC-013). Every table that
// carries tenant_id shows and accepts only the rows of the tenant set by
// inTenant, or every row under asOperator. A statement run outside both sees
// zero rows. Both settings are transaction-local (set_config is_local = true),
// so they end at COMMIT / ROLLBACK and never leak to the next pool user.
const (
	pgScopeTenant   = `SELECT set_config('app.tenant_id', $1, true)`
	pgScopeOperator = `SELECT set_config('app.rls_scope', 'operator', true)`
	// pgScopeChannel is the tenant scope plus rdb 0169's channel scope, in one
	// statement, so no moment of the transaction holds one without the other.
	pgScopeChannel = `SELECT set_config('app.tenant_id', $1, true), set_config('app.channel_scope', $2, true)`
	// pgScopeMember is the tenant scope plus rdb 0176's member scope, in one
	// statement, like pgScopeChannel.
	pgScopeMember = `SELECT set_config('app.tenant_id', $1, true), set_config('app.member_id', $2, true)`
)

// ErrNoTenant: a tenant-scoped statement was asked for without a tenant. The
// store refuses it before it reaches Postgres (specs/017 FR-SEC-014): an empty
// scope is an error, never "every row" and never a silent empty answer.
var ErrNoTenant = errors.New("store: tenant-scoped statement without a tenant")

// checkTenant is the store half of fail-closed; 0021 is the database half.
func checkTenant(tenant string) error {
	if strings.TrimSpace(tenant) == "" {
		return ErrNoTenant
	}
	return nil
}

// inTenant runs fn in one transaction scoped to tenant. A query in fn that
// forgets WHERE tenant_id still cannot see or write another tenant's rows.
func (s *Postgres) inTenant(ctx context.Context, tenant string, fn func(pgx.Tx) error) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeTenant), tenant); err != nil {
			return err
		}
		return fn(tx)
	})
}

// pgScopePerson is the person scope of the personal realm (specs/119 7.2,
// rdb 0168's person_scope policy): transaction-local like app.tenant_id. Only
// inPerson sets it (TestPersonScopeCallers).
const pgScopePerson = `SELECT set_config('app.person_id', $1, true)`

// ErrNoPerson: a realm statement was asked for without a valid person. The
// store refuses "" and anything not HUM-<digits> before Postgres sees it
// (specs/119 7.2, T-N7); rdb 0168's NULLIF guard is the database half.
var ErrNoPerson = errors.New("store: person-scoped statement without a valid person")

// personIDRe is rdb 0168's person_id CHECK.
var personIDRe = regexp.MustCompile(`^HUM-[0-9]+$`)

// checkPerson is the store half of the person scope's fail-closed.
func checkPerson(person string) error {
	if !personIDRe.MatchString(person) {
		return ErrNoPerson
	}
	return nil
}

// humanKey carries the reader's human id on a context (WithHuman).
type humanKey struct{}

// WithHuman marks ctx as read by hum, a signed-in member who is not an
// act-as clone (spec 125 B8). Every scope statement of the store then also
// sets app.doc_human_id (humanScope), the one setting rdb 0256's human_lock
// opens a restricted document to. Only the hub calls it, from the verified
// session, never from a path, query, header or body; anything not
// HUM-<digits> leaves ctx unmarked, so the lock stays shut.
func WithHuman(ctx context.Context, hum string) context.Context {
	if checkPerson(hum) != nil {
		return ctx
	}
	return context.WithValue(ctx, humanKey{}, hum)
}

// HumanOf is the human WithHuman put on ctx, "" when none.
func HumanOf(ctx context.Context) string {
	hum, _ := ctx.Value(humanKey{}).(string)
	return hum
}

// humanScope is the set_config term that carries HumanOf(ctx) into a scope
// statement, "" when ctx has no human. The id is a literal: it matched
// personIDRe in WithHuman, so it holds only "HUM-" and digits.
func humanScope(ctx context.Context) string {
	hum := HumanOf(ctx)
	if hum == "" {
		return ""
	}
	return ", set_config('app.doc_human_id', '" + hum + "', true)"
}

// inPerson runs fn in one transaction scoped to person's realm (specs/119
// 7.2), the twin of inTenant. It never sets app.tenant_id, and it never nests
// with inTenant: rdb 0168's policy reads 0 realm rows while a tenant is set.
// person comes only from the authenticated human session, never from a path,
// query, header or body. Three audited callers take a person that is not the
// session's, each listed in personal_scope_test.go personCallers: 119's
// appendRealmReceipts (the leaver of a workspace), 154's contacts sync
// (contacts_sync.human_id of the claimed binding) and 155's CreateNoteOnAsk
// (m.FromID of a box-wui human message the hub verified as an ask in a topic
// the acting agent reads, spec 155 2.11), whose workspace checks close before
// it opens this scope.
func (s *Postgres) inPerson(ctx context.Context, person string, fn func(pgx.Tx) error) error {
	if err := checkPerson(person); err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, budgeted(ctx, pgScopePerson), person); err != nil {
			return err
		}
		return fn(tx)
	})
}

// ErrNoChannel: a channel-scoped statement was asked for without a channel a
// visitor can hold (specs/121 4.2). An empty scope reads as "no channel scope"
// to rdb 0169's policy, and a default channel (lobby, tasks, alerts) would
// open that channel to the visitor, so the store refuses both before
// Postgres sees them.
var ErrNoChannel = errors.New("store: channel-scoped statement without a visitor channel")

// checkChannel is the store half of the channel scope's fail-closed.
func checkChannel(channel string) error {
	if !ValidChannelID(channel) || ChannelReserved(channel) {
		return ErrNoChannel
	}
	return nil
}

// inChannel runs fn in one transaction scoped to tenant AND its one channel
// (specs/121 4.2, rdb 0169's restrictive channel_scope): every table a
// channel reader reaches shows and accepts only that channel's rows, so a
// visitor statement that forgets WHERE channel still cannot read or write
// another channel, a DM or lobby. A visitor request runs only here, never in
// inTenant (TestEmbedVisitorPathNeverInTenant). Transaction-local, like
// inTenant's scope.
func (s *Postgres) inChannel(ctx context.Context, tenant, channel string, fn func(pgx.Tx) error) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	if err := checkChannel(channel); err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeChannel), tenant, channel); err != nil {
			return err
		}
		return fn(tx)
	})
}

// ErrNoMember: a member-scoped statement was asked for without a member.
// An empty member reads as "no member scope" to rdb 0176's policy (every
// member's rows), so the store refuses it before Postgres sees it.
var ErrNoMember = errors.New("store: member-scoped statement without a member")

// inMember runs fn in one transaction scoped to tenant AND one member of it
// (spec 107 3.4, rdb 0176's restrictive member_scope on hours_entries,
// hours_entry_spans, hours_minutes): a statement in fn that forgets WHERE
// member_id still cannot read or write another member's hours rows.
// Transaction-local, like inTenant's scope.
func (s *Postgres) inMember(ctx context.Context, tenant, member string, fn func(pgx.Tx) error) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	if strings.TrimSpace(member) == "" {
		return ErrNoMember
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeMember), tenant, member); err != nil {
			return err
		}
		return fn(tx)
	})
}

// memberBatch is tenantBatch under inMember's scope: the scope and ONE
// statement in one round trip.
func (s *Postgres) memberBatch(ctx context.Context, tenant, member, sql string, args []any, use func(pgx.BatchResults) error) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	if strings.TrimSpace(member) == "" {
		return ErrNoMember
	}
	return s.scopeBatch(ctx, pgScopeMember, []any{tenant, member}, sql, args, use)
}

// execMember is one statement in member's scope.
func (s *Postgres) execMember(ctx context.Context, tenant, member, sql string, args ...any) (pgconn.CommandTag, error) {
	var tag pgconn.CommandTag
	err := s.memberBatch(ctx, tenant, member, sql, args, func(br pgx.BatchResults) (err error) {
		tag, err = br.Exec()
		return err
	})
	return tag, err
}

// queryMember is one query in member's scope; each is called once per row.
func (s *Postgres) queryMember(ctx context.Context, tenant, member, sql string, args []any, each func(pgx.Rows) error) error {
	return s.memberBatch(ctx, tenant, member, sql, args, func(br pgx.BatchResults) error {
		rows, err := br.Query()
		if err != nil {
			return err
		}
		return scanRows(rows, each)
	})
}

// tenantBatch sends the tenant scope and ONE statement as a single batch:
// one round trip, run by Postgres as one implicit transaction, so the scope
// ends with it (measured: inTenant's BEGIN / set_config / COMMIT added three
// round trips to every single-statement call).
func (s *Postgres) tenantBatch(ctx context.Context, tenant, sql string, args []any, use func(pgx.BatchResults) error) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	return s.scopeBatch(ctx, pgScopeTenant, []any{tenant}, sql, args, use)
}

// scopeBatch sends scope (a set_config statement) and ONE statement as a
// single batch, one implicit transaction.
func (s *Postgres) scopeBatch(ctx context.Context, scope string, scopeArgs []any, sql string, args []any, use func(pgx.BatchResults) error) error {
	b := &pgx.Batch{}
	b.Queue(budgeted(ctx, scope), scopeArgs...)
	b.Queue(sql, args...)
	br := s.pool.SendBatch(ctx, b)
	if _, err := br.Exec(); err != nil {
		br.Close()
		return err
	}
	if err := use(br); err != nil {
		br.Close()
		return err
	}
	return br.Close()
}

// execTenant is one statement in tenant's scope.
func (s *Postgres) execTenant(ctx context.Context, tenant, sql string, args ...any) (pgconn.CommandTag, error) {
	var tag pgconn.CommandTag
	err := s.tenantBatch(ctx, tenant, sql, args, func(br pgx.BatchResults) (err error) {
		tag, err = br.Exec()
		return err
	})
	return tag, err
}

// queryRowTenant is one single-row query in tenant's scope (pgx.ErrNoRows
// when it has no row).
func (s *Postgres) queryRowTenant(ctx context.Context, tenant, sql string, args []any, dest ...any) error {
	return s.tenantBatch(ctx, tenant, sql, args, func(br pgx.BatchResults) error {
		return br.QueryRow().Scan(dest...)
	})
}

// queryTenant is one query in tenant's scope; each is called once per row.
func (s *Postgres) queryTenant(ctx context.Context, tenant, sql string, args []any, each func(pgx.Rows) error) error {
	return s.tenantBatch(ctx, tenant, sql, args, func(br pgx.BatchResults) error {
		rows, err := br.Query()
		if err != nil {
			return err
		}
		return scanRows(rows, each)
	})
}

// tenantRead is one statement of a queryTenantBatch.
type tenantRead struct {
	sql  string
	args []any
	each func(pgx.Rows) error // once per row
}

// queryTenantBatch sends the tenant scope and several reads as ONE batch: one
// round trip, where inTenant paid BEGIN + scope + one per read + COMMIT
// The batch is one implicit transaction, like inTenant's, so the
// scope ends with it. Results are read in queue order, so a read's each may
// depend on what an earlier read's each stored.
func (s *Postgres) queryTenantBatch(ctx context.Context, tenant string, reads ...tenantRead) error {
	return s.queryTenantBatchUnder(ctx, pgScopeTenant, tenant, reads...)
}

// queryTenantBatchUnder is queryTenantBatch under scope: a statement that sets
// the tenant ($1) and, for the transaction, planner settings.
func (s *Postgres) queryTenantBatchUnder(ctx context.Context, scope, tenant string, reads ...tenantRead) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	b := &pgx.Batch{}
	b.Queue(budgeted(ctx, scope), tenant)
	for _, r := range reads {
		b.Queue(r.sql, r.args...)
	}
	br := s.pool.SendBatch(ctx, b)
	_, err := br.Exec()
	for i := 0; err == nil && i < len(reads); i++ {
		var rows pgx.Rows
		if rows, err = br.Query(); err == nil {
			err = scanRows(rows, reads[i].each)
		}
	}
	if cerr := br.Close(); err == nil {
		err = cerr
	}
	return err
}

// eachRow runs sql on tx and calls each once per row.
func eachRow(ctx context.Context, tx pgx.Tx, sql string, args []any, each func(pgx.Rows) error) error {
	rows, err := tx.Query(ctx, sql, args...)
	if err != nil {
		return err
	}
	return scanRows(rows, each)
}

func scanRows(rows pgx.Rows, each func(pgx.Rows) error) error {
	defer rows.Close()
	for rows.Next() {
		if err := each(rows); err != nil {
			return err
		}
	}
	return rows.Err()
}

// asOperator runs fn in one transaction that sees every tenant. It is the one
// cross-tenant path, and only these callers use it: Sweep (retention is
// global), the payment webhook and the checkout lookups (the tenant is unknown
// until the checkout row is read), ChannelMoveProofRead (P7's read-only proofs
// span <SRC> and the hub-wide tables), and Migrate. Anything else uses inTenant.
func (s *Postgres) asOperator(ctx context.Context, fn func(pgx.Tx) error) error {
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeOperator)); err != nil {
			return err
		}
		return fn(tx)
	})
}

// asOperatorSnapshot is asOperator in one REPEATABLE READ snapshot, for reads
// that compare with each other and so must see the same rows.
func (s *Postgres) asOperatorSnapshot(ctx context.Context, fn func(pgx.Tx) error) error {
	return pgx.BeginTxFunc(ctx, s.pool, pgx.TxOptions{IsoLevel: pgx.RepeatableRead}, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeOperator)); err != nil {
			return err
		}
		return fn(tx)
	})
}

// asOperatorQuery is asOperator for ONE read: the operator scope and the read
// go as a single batch, one round trip, where asOperator paid BEGIN + scope +
// the read + COMMIT. The batch is one implicit transaction, so the scope ends
// with it, as tenantBatch's does. It sees every tenant like asOperator, so
// TestOperatorScopeCallers lists its callers too. each is called once per row.
func (s *Postgres) asOperatorQuery(ctx context.Context, sql string, args []any, each func(pgx.Rows) error) error {
	b := &pgx.Batch{}
	b.Queue(budgeted(ctx, pgScopeOperator))
	b.Queue(sql, args...)
	br := s.pool.SendBatch(ctx, b)
	_, err := br.Exec()
	if err == nil {
		var rows pgx.Rows
		if rows, err = br.Query(); err == nil {
			err = scanRows(rows, each)
		}
	}
	if cerr := br.Close(); err == nil {
		err = cerr
	}
	return err
}

// asOperatorInTx is asOperatorQuery for a read inside an open transaction
// (spec 108 3.1, claimKey): the operator scope is switched on for the read
// alone, on tx itself, then set back to what it was, so the rest of tx keeps
// its own scope. Never asOperatorQuery while a tx is held: that takes a second
// pool connection, and N such callers on a pool of N deadlock it.
func (s *Postgres) asOperatorInTx(ctx context.Context, tx pgx.Tx, sql string, args []any, each func(pgx.Rows) error) error {
	var prev string
	if err := tx.QueryRow(ctx, `SELECT coalesce(current_setting('app.rls_scope', true), '')`).Scan(&prev); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, pgScopeOperator); err != nil {
		return err
	}
	if err := eachRow(ctx, tx, sql, args, each); err != nil {
		return err
	}
	_, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', $1, true)`, prev)
	return err
}

// RLSBypassed reports whether the connected role skips every policy
// (superuser or BYPASSRLS). The hub logs it at startup: 0014 protects nothing
// for such a role.
func (s *Postgres) RLSBypassed(ctx context.Context) (bool, error) {
	var by bool
	err := s.pool.QueryRow(ctx, `SELECT rolsuper OR rolbypassrls FROM pg_roles WHERE rolname = current_user`).Scan(&by)
	return by, err
}

// HubRoleCanLiftRLS lists every way the connected role could switch tenant
// row level security off for itself (specs/017 FR-SEC-014): superuser or
// BYPASSRLS, owning (or being able to SET ROLE to the owner of) a tenant_id
// table - an owner may ALTER TABLE ... NO FORCE / DISABLE ROW LEVEL SECURITY
// or DROP POLICY - or being able to SET ROLE to a superuser / BYPASSRLS role.
// Empty means the role is bound and cannot unbind itself.
func (s *Postgres) HubRoleCanLiftRLS(ctx context.Context) ([]string, error) {
	rows, err := s.pool.Query(ctx, `
		SELECT 'superuser or BYPASSRLS' FROM pg_roles WHERE rolname = current_user AND (rolsuper OR rolbypassrls)
		UNION ALL
		SELECT 'can SET ROLE to ' || r.rolname || ' (superuser or BYPASSRLS)' FROM pg_roles r
		 WHERE r.rolname <> current_user AND (r.rolsuper OR r.rolbypassrls) AND pg_has_role(current_user, r.oid, 'MEMBER')
		UNION ALL
		SELECT 'owns or can SET ROLE to the owner of ' || c.relname FROM pg_class c
		  JOIN pg_namespace n ON n.oid = c.relnamespace
		  JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'tenant_id' AND NOT a.attisdropped
		 WHERE n.nspname = current_schema() AND c.relkind IN ('r', 'p') AND pg_has_role(current_user, c.relowner, 'MEMBER')
		ORDER BY 1`)
	if err != nil {
		return nil, err
	}
	var out []string
	err = scanRows(rows, func(r pgx.Rows) error {
		var why string
		if err := r.Scan(&why); err != nil {
			return err
		}
		out = append(out, why)
		return nil
	})
	return out, err
}
