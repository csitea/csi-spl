package store

import (
	"context"
	"errors"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/csitea/csi-spl/spool-hub-api/internal/auth"
)

// nativeAccount is a member of tenant with a password, no operator identity
// and no name, as a person who registered by themselves has.
func nativeAccount(t *testing.T, pg *Postgres, tenant string) (hum, email string) {
	t.Helper()
	ctx, then := context.Background(), time.Now().UTC().Add(-48*time.Hour)
	email = uid("member-") + "@example.com"
	hash, _ := auth.HashPassword("the-first-pass", auth.Argon2Params{MemoryKiB: 64, Iterations: 1})
	hum, _, err := pg.ProvisionMember(ctx, ProvisionInput{Tenant: tenant, Email: email, Role: RoleTenantOwner, PasswordHash: hash}, then)
	if err != nil {
		t.Fatal(err)
	}
	nativeExec(t, pg, `DELETE FROM human_identities WHERE provider = 'operator' AND human_id = $1`, hum)
	nativeExec(t, pg, `INSERT INTO password_reset_tokens (token_hash, provider, subject, expires_at)
		VALUES (md5($1) || md5($1), 'password', $1, now())`, email)
	return hum, email
}

func nativeExec(t *testing.T, pg *Postgres, sql string, args ...any) {
	t.Helper()
	if _, err := pg.Pool().Exec(context.Background(), sql, args...); err != nil {
		t.Fatal(err)
	}
}

// nativeChange sets a password the operator's way and signs in with it.
func nativeChange(t *testing.T, pg *Postgres, tenant, email string) {
	t.Helper()
	ctx, now := context.Background(), time.Now().UTC()
	hash, _ := auth.HashPassword("the-test-pass", auth.Argon2Params{MemoryKiB: 64, Iterations: 1})
	if _, err := pg.ProvisionMemberReport(ctx, ProvisionInput{Tenant: tenant, Email: email, DisplayName: "FirstName LastName",
		Role: RoleTenantOwner, PasswordHash: hash}, now); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.Admit(ctx, Identity{Provider: ProviderNative, Subject: email, Email: email}, tenant, AdmitPolicy{}, now); err != nil {
		t.Fatal(err)
	}
	if err := (auth.PgCredStore{Pool: pg.Pool()}).TouchLogin(ctx, email, now); err != nil {
		t.Fatal(err)
	}
}

// nativeState reads whole rows with its own SQL, not the code under test's.
func nativeState(t *testing.T, pg *Postgres, hum, email string) []string {
	t.Helper()
	rows, err := pg.Pool().Query(context.Background(), `SELECT 'humans ' || to_jsonb(h)::text FROM humans h WHERE human_id = $1
		UNION ALL SELECT 'identity ' || to_jsonb(i)::text FROM human_identities i WHERE human_id = $1 OR email = $2
		UNION ALL SELECT 'credential ' || to_jsonb(c)::text FROM password_credentials c WHERE subject = $2
		UNION ALL SELECT 'revocation ' || to_jsonb(r)::text FROM session_revocations r WHERE human_id = $1
		UNION ALL SELECT 'token ' || to_jsonb(k)::text FROM password_reset_tokens k WHERE subject = $2 ORDER BY 1`, hum, email)
	if err != nil {
		t.Fatal(err)
	}
	out, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		t.Fatal(err)
	}
	return out
}

func nativePG(t *testing.T) (*Postgres, string) {
	t.Helper()
	pg, ok := drivers(t)["postgres"].(*Postgres)
	if !ok {
		t.Skip("needs SPOOL_TEST_PG_DSN")
	}
	return pg, nativeTenant(t, pg, "e2e-")
}

func nativeTenant(t *testing.T, pg *Postgres, prefix string) string {
	t.Helper()
	id := uid(prefix)
	if err := pg.CreateTenant(context.Background(), Tenant{ID: id, RootPubKey: pubkey()}); err != nil {
		t.Fatal(err)
	}
	return id
}

// SPL-9421: set a password, sign in, then rehearse (the changed state stays)
// and restore (every row, whole, is what it was; the mail token survives).
func TestNativeCredentialRestorePutsEveryRowBack(t *testing.T) {
	ctx := context.Background()
	pg, tid := nativePG(t)
	for name, prep := range map[string]string{
		"a credential":              "",
		"a credential and a cutoff": `INSERT INTO session_revocations (human_id, revoked_at) SELECT human_id, now() - interval '1 day' FROM human_identities WHERE email = $1`,
		"a cloud sign-in only":      `WITH c AS (DELETE FROM password_credentials WHERE subject = $1) UPDATE human_identities SET provider = 'google' WHERE email = $1`,
	} {
		t.Run(name, func(t *testing.T) {
			hum, email := nativeAccount(t, pg, tid)
			if prep != "" {
				nativeExec(t, pg, prep, email)
			}
			before := nativeState(t, pg, hum, email)
			snap, err := pg.NativeCredentialSnapshot(ctx, hum)
			if err != nil {
				t.Fatal(err)
			}
			nativeChange(t, pg, tid, email)
			changed := nativeState(t, pg, hum, email)
			if slices.Equal(before, changed) {
				t.Fatal("CONTROL: the password set and sign-in changed nothing")
			}
			report, err := pg.NativeCredentialRestore(ctx, hum, snap, false)
			if err != nil || len(report) != 4 {
				t.Fatalf("rehearse: %+v %v", report, err)
			}
			if !slices.Equal(changed, nativeState(t, pg, hum, email)) {
				t.Fatal("rehearse changed the database")
			}
			if report, err = pg.NativeCredentialRestore(ctx, hum, snap, true); err != nil {
				t.Fatalf("restore: %+v %v", report, err)
			}
			if got := nativeState(t, pg, hum, email); !slices.Equal(before, got) {
				t.Fatalf("after the restore:\n%s\nwant:\n%s", strings.Join(got, "\n"), strings.Join(before, "\n"))
			}
		})
	}
}

// A row that cannot be put back rolls everything back, and no error quotes a row.
func TestNativeCredentialRestoreRollsBack(t *testing.T) {
	ctx := context.Background()
	pg, tid := nativePG(t)
	hum, email := nativeAccount(t, pg, tid)
	good, err := pg.NativeCredentialSnapshot(ctx, hum)
	if err != nil {
		t.Fatal(err)
	}
	nativeChange(t, pg, tid, email)
	changed := nativeState(t, pg, hum, email)
	other, _ := nativeAccount(t, pg, tid)
	for name, c := range map[string]struct {
		table, old, new string
		want            string
	}{
		"another database's human": {"humans", `"created_at": "20`, `"created_at": "19`, ErrNativeNotEqual.Error()},
		"a hash the table refuses": {"password_credentials", "$argon2id$", "$other$", "SQLSTATE 23514"},
		"another account's id":     {"human_identities", hum, other, ErrNativeNotEqual.Error()},
	} {
		t.Run(name, func(t *testing.T) {
			snap := NativeSnapshot{V: 1, HumanID: hum, Rows: map[string][]string{}}
			for table, rows := range good.Rows {
				snap.Rows[table] = slices.Clone(rows)
			}
			snap.Rows[c.table][0] = strings.Replace(snap.Rows[c.table][0], c.old, c.new, 1)
			_, err := pg.NativeCredentialRestore(ctx, hum, snap, true)
			if err == nil || !strings.Contains(err.Error(), c.want) || strings.Contains(err.Error(), email) || strings.Contains(err.Error(), "$other$") {
				t.Fatalf("err %v, want %q and no row", err, c.want)
			}
			if !slices.Equal(changed, nativeState(t, pg, hum, email)) {
				t.Fatal("not rolled back")
			}
		})
	}
}

// Only a test account of ours, only its own complete snapshot, only its own address.
func TestNativeCredentialRestoreRefusals(t *testing.T) {
	ctx := context.Background()
	pg, tid := nativePG(t)
	refused := func(what, hum, email string, snap NativeSnapshot, want error) {
		t.Helper()
		before := nativeState(t, pg, hum, email)
		for _, commit := range []bool{false, true} {
			if _, err := pg.NativeCredentialRestore(ctx, hum, snap, commit); !errors.Is(err, want) {
				t.Errorf("%s, commit %v: %v, want %v", what, commit, err, want)
			}
		}
		if !slices.Equal(before, nativeState(t, pg, hum, email)) {
			t.Errorf("%s: something changed", what)
		}
	}
	hum, email := nativeAccount(t, pg, tid)
	snap, err := pg.NativeCredentialSnapshot(ctx, hum)
	if err != nil {
		t.Fatal(err)
	}
	other, otherEmail := nativeAccount(t, pg, tid)
	nativeChange(t, pg, tid, otherEmail)
	refused("another account's snapshot", other, otherEmail, snap, ErrNativeSnapshot)
	partial := NativeSnapshot{V: 1, HumanID: hum, Rows: map[string][]string{"humans": snap.Rows["humans"]}}
	refused("a snapshot without every table", hum, email, partial, ErrNativeSnapshot)

	nativeExec(t, pg, `INSERT INTO human_identities (provider, subject, human_id, email) VALUES ('google', $1, $2, $1)`, email, other)
	refused("a shared address", hum, email, snap, ErrNativeSharedAddress)
	if _, err := pg.NativeCredentialSnapshot(ctx, hum); !errors.Is(err, ErrNativeSharedAddress) {
		t.Errorf("snapshot, a shared address: %v", err)
	}
	nativeExec(t, pg, `DELETE FROM human_identities WHERE provider = 'google' AND subject = $1`, email)

	// One ordinary workspace next to the test one.
	if _, _, err := pg.ProvisionMember(ctx, ProvisionInput{Tenant: newTenant(t, pg), Email: email, Role: RoleTenantOwner}, time.Now()); err != nil {
		t.Fatal(err)
	}
	refused("an ordinary workspace", hum, email, snap, ErrNotTestAccount)
	if _, err := pg.NativeCredentialSnapshot(ctx, hum); !errors.Is(err, ErrNotTestAccount) {
		t.Errorf("snapshot, an ordinary workspace: %v", err)
	}
	if _, err := pg.NativeCredentialSnapshot(ctx, "HUM-999999999"); !errors.Is(err, ErrNotTestAccount) {
		t.Errorf("snapshot, no membership at all: %v", err)
	}
}

// nativeCrafted is snap with a copy of table's first row, changed by set, put
// before it (add) or in its place. Postgres renders the copy, so without the
// check under test it reads back equal and the restore commits it.
func nativeCrafted(t *testing.T, pg *Postgres, snap NativeSnapshot, table string, add bool, set map[string]any) NativeSnapshot {
	t.Helper()
	var row string
	if err := pg.Pool().QueryRow(context.Background(), `SELECT ($1::jsonb || $2::jsonb)::text`,
		snap.Rows[table][0], set).Scan(&row); err != nil {
		t.Fatal(err)
	}
	out := NativeSnapshot{V: 1, HumanID: snap.HumanID, Rows: map[string][]string{}}
	for k, rows := range snap.Rows {
		out.Rows[k] = slices.Clone(rows)
	}
	if add {
		out.Rows[table] = slices.Insert(out.Rows[table], 0, row)
	} else {
		out.Rows[table][0] = row
	}
	return out
}

// SPL-9421 round 1, W1: a snapshot of a real test account, edited to name
// somebody else's address, is refused with nothing changed on either side.
func TestNativeCredentialRestoreRefusesForeignRows(t *testing.T) {
	ctx := context.Background()
	pg, tid := nativePG(t)
	hash, _ := auth.HashPassword("a-persons-own", auth.Argon2Params{MemoryKiB: 64, Iterations: 1})
	for name, c := range map[string]struct {
		table string
		add   bool
		set   func(theirs string) map[string]any
		prep  func(hum, theirs string)
	}{
		"A: the credential of a person not admitted yet": {"password_credentials", true,
			func(theirs string) map[string]any { return map[string]any{"subject": theirs} },
			func(_, theirs string) {
				nativeExec(t, pg, `INSERT INTO password_credentials (subject, password_hash) VALUES ($1, $2)`, theirs, hash)
			}},
		"B: a credential for an address without an account": {"password_credentials", true,
			func(theirs string) map[string]any { return map[string]any{"subject": theirs} }, nil},
		"C2: a verified identity with an ordinary account's address": {"human_identities", true,
			func(theirs string) map[string]any {
				return map[string]any{"provider": "operator", "subject": theirs, "email": theirs, "created_at": "2001-01-01T00:00:00+00:00"}
			},
			func(_, theirs string) {
				_, email := nativeAccount(t, pg, newTenant(t, pg))
				nativeExec(t, pg, `DELETE FROM password_credentials WHERE subject = $1`, email)
				nativeExec(t, pg, `UPDATE human_identities SET provider = 'google', subject = 'g-' || $2, email = $2 WHERE email = $1`, email, theirs)
			}},
		"the account's own identity under another address": {"human_identities", false,
			func(theirs string) map[string]any { return map[string]any{"email": theirs} }, nil},
		"an unverified address turned verified": {"human_identities", false,
			func(string) map[string]any { return map[string]any{"email_verified": true} },
			func(hum, theirs string) {
				nativeExec(t, pg, `INSERT INTO human_identities (provider, subject, human_id, email) VALUES ('github', $1, $2, $1)`, theirs, hum)
			}},
		"another main address": {"humans", false,
			func(theirs string) map[string]any { return map[string]any{"email": theirs} }, nil},
	} {
		t.Run(name, func(t *testing.T) {
			hum, email := nativeAccount(t, pg, tid)
			theirs := uid("aaa-") + "@example.com"
			if c.prep != nil {
				c.prep(hum, theirs)
			}
			good, err := pg.NativeCredentialSnapshot(ctx, hum)
			if err != nil {
				t.Fatal(err)
			}
			nativeChange(t, pg, tid, email)
			crafted := nativeCrafted(t, pg, good, c.table, c.add, c.set(theirs))
			mine, other := nativeState(t, pg, hum, email), nativeState(t, pg, "", theirs)
			for _, commit := range []bool{false, true} {
				if _, err := pg.NativeCredentialRestore(ctx, hum, crafted, commit); !errors.Is(err, ErrNativeForeignRow) {
					t.Errorf("commit %v: %v, want %v", commit, err, ErrNativeForeignRow)
				}
				if !slices.Equal(mine, nativeState(t, pg, hum, email)) || !slices.Equal(other, nativeState(t, pg, "", theirs)) {
					t.Fatalf("commit %v: something changed", commit)
				}
			}
			if _, err := pg.NativeCredentialRestore(ctx, hum, good, true); err != nil {
				t.Errorf("CONTROL: the unedited snapshot: %v", err)
			}
		})
	}
}

// SPL-9421 round 1, W2 of the tests half: e2e<x> without the dash is an
// ordinary workspace name.
func TestNativeCredentialRestoreRefusesLookalikeWorkspace(t *testing.T) {
	ctx := context.Background()
	pg, tid := nativePG(t)
	hum, email := nativeAccount(t, pg, tid)
	snap, err := pg.NativeCredentialSnapshot(ctx, hum)
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := pg.ProvisionMember(ctx, ProvisionInput{Tenant: nativeTenant(t, pg, "e2ex"), Email: email, Role: RoleTenantOwner}, time.Now()); err != nil {
		t.Fatal(err)
	}
	before := nativeState(t, pg, hum, email)
	for _, commit := range []bool{false, true} {
		if _, err := pg.NativeCredentialRestore(ctx, hum, snap, commit); !errors.Is(err, ErrNotTestAccount) {
			t.Errorf("commit %v: %v, want %v", commit, err, ErrNotTestAccount)
		}
	}
	if _, err := pg.NativeCredentialSnapshot(ctx, hum); !errors.Is(err, ErrNotTestAccount) {
		t.Errorf("snapshot: %v, want %v", err, ErrNotTestAccount)
	}
	if !slices.Equal(before, nativeState(t, pg, hum, email)) {
		t.Error("something changed")
	}
}

// SPL-9421 round 1, W3 of the tests half: an ordinary membership another
// transaction is adding holds the restore at the human's row, and refuses it
// once committed.
func TestNativeCredentialRestoreWaitsForAMembership(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	pg, tid := nativePG(t)
	hum, email := nativeAccount(t, pg, tid)
	snap, err := pg.NativeCredentialSnapshot(ctx, hum)
	if err != nil {
		t.Fatal(err)
	}
	nativeChange(t, pg, tid, email)
	before, ordinary := nativeState(t, pg, hum, email), newTenant(t, pg)
	tx, err := pg.Pool().Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(context.Background()) //nolint:errcheck
	if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeTenant), ordinary); err != nil {
		t.Fatal(err)
	}
	var holder int
	if err := tx.QueryRow(ctx, `INSERT INTO tenant_memberships (tenant_id, human_id, role, admitted_by, created_at)
		VALUES ($1, $2, $3, 'operator', now()) RETURNING pg_backend_pid()`, ordinary, hum, RoleTenantOwner).Scan(&holder); err != nil {
		t.Fatal(err)
	}
	done := make(chan error, 1)
	go func() {
		_, err := pg.NativeCredentialRestore(ctx, hum, snap, true)
		done <- err
	}()
	for waiting := false; !waiting; {
		select {
		case err := <-done:
			t.Fatalf("the restore did not wait for the open membership: err %v", err)
		default:
		}
		if err := pg.Pool().QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_locks l
			WHERE NOT l.granted AND $1 = ANY(pg_blocking_pids(l.pid)))`, holder).Scan(&waiting); err != nil {
			t.Fatal(err)
		}
	}
	if err := tx.Commit(ctx); err != nil {
		t.Fatal(err)
	}
	if err := <-done; !errors.Is(err, ErrNotTestAccount) {
		t.Errorf("after the membership committed: %v, want %v", err, ErrNotTestAccount)
	}
	if !slices.Equal(before, nativeState(t, pg, hum, email)) {
		t.Error("something changed")
	}
}
