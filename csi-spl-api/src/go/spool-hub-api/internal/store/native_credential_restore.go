package store

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"slices"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// The undo of a password set on a TEST account (spec 015 FR-006d, SPL-9421):
// a snapshot of the account's sign-in rows is taken before
// ProvisionMemberReport and a sign-in change them, and the restore puts them
// back in one transaction that commits only when every row reads equal to
// the snapshot. No error or report here carries a row: a table name, a count,
// equal or not, and at most a SQLSTATE.

// NativeSnapshot holds one account's rows, table name -> to_jsonb(row) text.
// It holds a password hash and an email: a 0600 file, never a log.
type NativeSnapshot struct {
	V       int                 `json:"v"`
	HumanID string              `json:"human_id"`
	Rows    map[string][]string `json:"rows"`
}

// NativeTableReport is what may be printed of one table.
type NativeTableReport struct {
	Table string `json:"table"`
	Rows  int    `json:"rows"`
	Equal bool   `json:"equal"`
}

var (
	// ErrNotTestAccount: a membership outside the test workspaces, or none.
	ErrNotTestAccount = errors.New("not a test account: every membership must be in a test workspace (e2e or e2e-<x>), and it needs at least one; nothing changed")
	// ErrNativeSharedAddress: the credential could be another account's.
	ErrNativeSharedAddress = errors.New("an address of this account also belongs to another account; nothing changed")
	// ErrNativeForeignRow: a crafted snapshot; an honest one never is.
	ErrNativeForeignRow = errors.New("the snapshot names a sign-in row or an address that is not this account's in the database; nothing changed")
	// ErrNativeSnapshot: the snapshot is of another account, or incomplete.
	ErrNativeSnapshot = errors.New("the snapshot is not a complete one of this account; nothing changed")
	// ErrNativeNotEqual: the restore was rolled back.
	ErrNativeNotEqual = errors.New("not every row equals the snapshot: rolled back, nothing changed")

	errNativeRehearsed = errors.New("rehearsed")
)

// nativeReads names the rows of account $1. Of humans only what a password
// set or a sign-in can fill is restored (email, display_name); created_at
// ties the snapshot to its database, since HUM-4 exists in dev and in prd.
// $2 adds credential subjects whose identity is already gone.
var nativeReads = []struct{ table, sql string }{
	{"humans", `SELECT jsonb_build_object('human_id', human_id, 'email', email, 'display_name', display_name,
		'created_at', created_at)::text FROM humans WHERE human_id = $1 AND $2::text[] IS NOT NULL`},
	{"human_identities", `SELECT to_jsonb(i)::text FROM human_identities i
		WHERE i.human_id = $1 AND $2::text[] IS NOT NULL ORDER BY i.provider, i.subject`},
	{"password_credentials", `SELECT to_jsonb(c)::text FROM password_credentials c
		WHERE c.provider = 'password' AND (c.subject = ANY($2::text[]) OR c.subject IN (SELECT i.email
			FROM human_identities i WHERE i.human_id = $1 AND (i.email_verified OR i.provider = 'password')))
		ORDER BY c.subject`},
	{"session_revocations", `SELECT to_jsonb(r)::text FROM session_revocations r
		WHERE r.human_id = $1 AND $2::text[] IS NOT NULL`},
}

// nativeWrites puts the rows $1 of account $2 back; $3 is every credential
// subject before or after. A kept credential is updated, never deleted: its
// mail tokens hang on it (rdb 0009, ON DELETE CASCADE). An identity another
// account holds now is left alone, so the comparison fails.
var nativeWrites = []struct{ table, sql string }{
	{"humans", `UPDATE humans h SET email = r.email, display_name = r.display_name
		FROM jsonb_to_recordset($1::jsonb) AS r(email text, display_name text)
		WHERE h.human_id = $2 AND $3::text[] IS NOT NULL`},
	{"human_identities", `DELETE FROM human_identities i WHERE i.human_id = $2 AND $3::text[] IS NOT NULL
		AND NOT EXISTS (SELECT 1 FROM jsonb_to_recordset($1::jsonb) AS r(provider text, subject text)
			WHERE r.provider = i.provider AND r.subject = i.subject)`},
	{"human_identities", `INSERT INTO human_identities AS i
			(provider, subject, human_id, email, email_verified, created_at, last_login_at)
		SELECT provider, subject, $2, email, email_verified, created_at, last_login_at
		FROM jsonb_populate_recordset(NULL::human_identities, $1::jsonb) WHERE $3::text[] IS NOT NULL
		ON CONFLICT (provider, subject) DO UPDATE SET email = EXCLUDED.email, email_verified = EXCLUDED.email_verified,
			created_at = EXCLUDED.created_at, last_login_at = EXCLUDED.last_login_at WHERE i.human_id = $2`},
	{"password_credentials", `DELETE FROM password_credentials c WHERE c.provider = 'password' AND $2::text IS NOT NULL
		AND c.subject = ANY($3::text[]) AND NOT EXISTS (SELECT 1
			FROM jsonb_to_recordset($1::jsonb) AS r(subject text) WHERE r.subject = c.subject)`},
	{"password_credentials", `INSERT INTO password_credentials (provider, subject, password_hash, display_name,
			email_verified_at, created_at, updated_at, last_login_at, preferred_locale)
		SELECT provider, subject, password_hash, display_name, email_verified_at, created_at, updated_at,
			last_login_at, preferred_locale FROM jsonb_populate_recordset(NULL::password_credentials, $1::jsonb)
		WHERE $2::text IS NOT NULL AND $3::text[] IS NOT NULL
		ON CONFLICT (provider, subject) DO UPDATE SET password_hash = EXCLUDED.password_hash,
			display_name = EXCLUDED.display_name, email_verified_at = EXCLUDED.email_verified_at,
			created_at = EXCLUDED.created_at, updated_at = EXCLUDED.updated_at,
			last_login_at = EXCLUDED.last_login_at, preferred_locale = EXCLUDED.preferred_locale`},
	{"session_revocations", `DELETE FROM session_revocations
		WHERE human_id = $2 AND $1::jsonb IS NOT NULL AND $3::text[] IS NOT NULL`},
	{"session_revocations", `INSERT INTO session_revocations (human_id, revoked_at) SELECT $2, revoked_at
		FROM jsonb_populate_recordset(NULL::session_revocations, $1::jsonb) WHERE $3::text[] IS NOT NULL`},
}

// nativeForeign asks whether the snapshot rows $2 (humans), $3
// (human_identities) and $4 (password_credentials) name anything that is not
// account $1's own in the database now. A password set and a sign-in only add
// rows, fill an empty address and verify one, so an honest snapshot never
// does. It parses the rows the way nativeWrites does, so both see one text.
const nativeForeign = `SELECT EXISTS (SELECT 1 FROM jsonb_to_recordset($2::jsonb) AS r(email text)
		WHERE r.email IS NOT NULL AND NOT EXISTS (SELECT 1 FROM humans h WHERE h.human_id = $1 AND h.email = r.email))
	OR EXISTS (SELECT 1 FROM jsonb_to_recordset($3::jsonb) AS r(provider text, subject text, email text, email_verified boolean)
		WHERE NOT EXISTS (SELECT 1 FROM human_identities i WHERE i.human_id = $1
			AND i.provider = r.provider AND i.subject = r.subject AND (r.email IS NULL OR i.email = r.email)
			AND (i.email_verified OR r.email_verified IS NOT TRUE)))
	OR EXISTS (SELECT 1 FROM jsonb_to_recordset($4::jsonb) AS r(provider text, subject text)
		WHERE NOT EXISTS (SELECT 1 FROM password_credentials c JOIN human_identities i ON i.email = c.subject
			WHERE i.human_id = $1 AND (i.email_verified OR i.provider = 'password')
			AND c.provider = 'password' AND c.provider = r.provider AND c.subject = r.subject))`

// NativeCredentialSnapshot reads the rows of one test account.
func (s *Postgres) NativeCredentialSnapshot(ctx context.Context, humanID string) (NativeSnapshot, error) {
	snap := NativeSnapshot{V: 1, HumanID: humanID}
	err := s.asOperatorSnapshot(ctx, func(tx pgx.Tx) (err error) {
		if err = nativeGuardTx(ctx, tx, humanID); err == nil {
			snap.Rows, err = nativeRowsTx(ctx, tx, humanID, []string{})
		}
		return err
	})
	return snap, nativeErr("snapshot", err)
}

// NativeCredentialRestore puts snap's rows back in one transaction and
// compares them with it, row for row. It commits only with commit and every
// row equal; else it rolls back, with ErrNativeNotEqual when a row differs.
func (s *Postgres) NativeCredentialRestore(ctx context.Context, humanID string, snap NativeSnapshot, commit bool) ([]NativeTableReport, error) {
	_, err := nativeSubjects(snap.Rows)
	if err != nil || snap.V != 1 || snap.HumanID != humanID || len(snap.Rows["humans"]) != 1 {
		return nil, ErrNativeSnapshot
	}
	var report []NativeTableReport
	err = s.asOperator(ctx, func(tx pgx.Tx) error {
		// Holds off a sign-in or a password set that is linking this human.
		if _, err := tx.Exec(ctx, `SELECT 1 FROM humans WHERE human_id = $1 FOR UPDATE`, humanID); err != nil {
			return err
		}
		if err := nativeGuardTx(ctx, tx, humanID); err != nil {
			return err
		}
		if err := nativeOwnRowsTx(ctx, tx, snap); err != nil {
			return err
		}
		report, err = nativeRestoreTx(ctx, tx, snap)
		switch {
		case err != nil:
			return err
		case slices.ContainsFunc(report, func(r NativeTableReport) bool { return !r.Equal }):
			return ErrNativeNotEqual
		case !commit:
			return errNativeRehearsed
		}
		return nil
	})
	if errors.Is(err, errNativeRehearsed) {
		err = nil
	}
	return report, nativeErr("restore", err)
}

// nativeRestoreTx writes and compares. The credential subjects it touches are
// the account's in the database, never the file's; nativeOwnRowsTx ran before.
func nativeRestoreTx(ctx context.Context, tx pgx.Tx, snap NativeSnapshot) ([]NativeTableReport, error) {
	now, err := nativeRowsTx(ctx, tx, snap.HumanID, []string{})
	if err != nil {
		return nil, err
	}
	subjects, err := nativeSubjects(now)
	if err != nil {
		return nil, err
	}
	for _, w := range nativeWrites {
		if _, err := tx.Exec(ctx, w.sql, snap.array(w.table), snap.HumanID, subjects); err != nil {
			return nil, nativeErr(w.table, err)
		}
	}
	if now, err = nativeRowsTx(ctx, tx, snap.HumanID, subjects); err != nil {
		return nil, err
	}
	var report []NativeTableReport
	for _, r := range nativeReads {
		report = append(report, NativeTableReport{Table: r.table, Rows: len(now[r.table]),
			Equal: slices.Equal(now[r.table], snap.Rows[r.table])})
	}
	return report, nil
}

// nativeGuardTx refuses, in the caller's transaction, an account that is not
// a test account of ours, and one whose address another account carries too.
func nativeGuardTx(ctx context.Context, tx pgx.Tx, humanID string) error {
	var seats, ordinary int
	if err := tx.QueryRow(ctx, `SELECT count(*), count(*) FILTER (WHERE tenant_id !~ '^e2e(-[a-z0-9-]+)?$')
		FROM tenant_memberships WHERE human_id = $1`, humanID).Scan(&seats, &ordinary); err != nil {
		return err
	}
	if seats == 0 || ordinary > 0 {
		return ErrNotTestAccount
	}
	var shared bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM human_identities o WHERE o.human_id <> $1
		AND o.email IN (SELECT i.email FROM human_identities i WHERE i.human_id = $1))`, humanID).Scan(&shared); err != nil {
		return err
	}
	if shared {
		return ErrNativeSharedAddress
	}
	return nil
}

// nativeOwnRowsTx refuses, before any write and in the same transaction, a
// snapshot that names anybody else's rows.
func nativeOwnRowsTx(ctx context.Context, tx pgx.Tx, snap NativeSnapshot) error {
	var foreign bool
	err := tx.QueryRow(ctx, nativeForeign, snap.HumanID, snap.array("humans"), snap.array("human_identities"),
		snap.array("password_credentials")).Scan(&foreign)
	if err == nil && foreign {
		return ErrNativeForeignRow
	}
	return err
}

// array is one table's rows as a JSON array.
func (s NativeSnapshot) array(table string) string {
	return "[" + strings.Join(s.Rows[table], ",") + "]"
}

// nativeRowsTx reads every table's rows; UTC, so equal times are equal text.
func nativeRowsTx(ctx context.Context, tx pgx.Tx, humanID string, subjects []string) (map[string][]string, error) {
	if _, err := tx.Exec(ctx, `SELECT set_config('TimeZone', 'UTC', true)`); err != nil {
		return nil, err
	}
	out := map[string][]string{}
	for _, r := range nativeReads {
		rows, err := tx.Query(ctx, r.sql, humanID, subjects)
		if err != nil {
			return nil, nativeErr(r.table, err)
		}
		if out[r.table], err = pgx.CollectRows(rows, pgx.RowTo[string]); err != nil {
			return nil, nativeErr(r.table, err)
		}
	}
	return out, nil
}

// nativeSubjects is the credential subjects in rows, which must name every
// table: a missing one would read as "delete these rows".
func nativeSubjects(rows map[string][]string) ([]string, error) {
	out := []string{}
	for _, r := range nativeReads {
		if _, ok := rows[r.table]; !ok {
			return nil, ErrNativeSnapshot
		}
	}
	for _, row := range rows["password_credentials"] {
		var c struct{ Subject string }
		if json.Unmarshal([]byte(row), &c) != nil || c.Subject == "" {
			return nil, ErrNativeSnapshot
		}
		out = append(out, c.Subject)
	}
	return out, nil
}

// nativeErr keeps a database error's SQLSTATE and drops its text, which may
// quote the row.
func nativeErr(what string, err error) error {
	var pg *pgconn.PgError
	if errors.As(err, &pg) {
		return fmt.Errorf("%s: the database refused (SQLSTATE %s); nothing changed", what, pg.Code)
	}
	return err
}
