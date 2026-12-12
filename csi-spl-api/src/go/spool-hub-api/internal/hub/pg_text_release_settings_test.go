package hub_test

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Refactor round 18 row 07 (SPL-7784): the release-notes reads (bad_query,
// bad_ref) and the operator's workspace settings PATCH (bad_settings) answer
// a store error through wire.PublicError, so Postgres's own text (message,
// detail, constraint) never reaches the client. RED CONTROL: with each site
// back on err.Error() the planted detail shows in the body.

// pgLeakSecret is the stored value a Postgres detail would carry.
const pgLeakSecret = "Key (x)=(secret-7784)"

// pgLeakVersion is the one version ReleaseNotesOfVersion fails on, so the
// sha path still reaches ReleaseNote.
const pgLeakVersion = "v9.9.9"

func pgLeakErr() error {
	return &pgconn.PgError{Code: "23505", Message: `duplicate key value violates unique constraint "x_pkey"`,
		Detail: pgLeakSecret, ConstraintName: "x_pkey"}
}

// pgLeakStore is the memory store whose store calls behind the row's four
// sites fail with a Postgres error.
type pgLeakStore struct{ *store.Memory }

func (pgLeakStore) ListReleaseNotes(context.Context, string, string, string, int) ([]store.ReleaseNote, error) {
	return nil, pgLeakErr()
}

func (s pgLeakStore) ReleaseNotesOfVersion(ctx context.Context, tenant, repo, version string) ([]store.ReleaseNote, error) {
	if version == pgLeakVersion {
		return nil, pgLeakErr()
	}
	return s.Memory.ReleaseNotesOfVersion(ctx, tenant, repo, version)
}

func (pgLeakStore) ReleaseNote(context.Context, string, string, string) (store.ReleaseNote, error) {
	return store.ReleaseNote{}, pgLeakErr()
}

func (pgLeakStore) SetTenantConfig(context.Context, string, store.TenantConfigPatch) error {
	return pgLeakErr()
}

func TestPgTextNotInReleaseAndSettingsErrors(t *testing.T) {
	t.Setenv("SPOOL_TEST_PG_DSN", "") // the fake wraps the memory store
	e, tid, hum := releaseEnv(t, func(o *hub.Options) {
		o.Store, o.OperatorTenant = pgLeakStore{o.Store.(*store.Memory)}, "top7784"
	})
	sha := strings.Repeat("ab", 20)
	cases := []struct {
		name, token string
		do          func() (int, map[string]any)
	}{
		{"list", "bad_query", func() (int, map[string]any) {
			return call(t, e, tid, http.MethodGet, "/v1/release-notes", hum, nil)
		}},
		{"version", "bad_ref", func() (int, map[string]any) {
			return call(t, e, tid, http.MethodGet, "/v1/release-notes/"+pgLeakVersion, hum, nil)
		}},
		{"sha", "bad_ref", func() (int, map[string]any) {
			return call(t, e, tid, http.MethodGet, "/v1/release-notes/"+sha, hum, nil)
		}},
		{"settings", "bad_settings", func() (int, map[string]any) {
			return opCall(t, e, tid, http.MethodPatch, "/v1/operator/workspaces/"+tid, "good",
				map[string]any{"display_name": "renamed"})
		}},
	}
	for _, c := range cases {
		code, out := c.do()
		raw, _ := json.Marshal(out)
		body := string(raw)
		if code != http.StatusBadRequest || out["error"] != c.token {
			t.Errorf("%s: %d %s, want 400 %s", c.name, code, body, c.token)
		}
		for _, leak := range []string{"secret-7784", "x_pkey", "duplicate key"} {
			if strings.Contains(body, leak) {
				t.Errorf("%s: body carries Postgres text %q: %s", c.name, leak, body)
			}
		}
		if !strings.Contains(body, "SQLSTATE 23505") {
			t.Errorf("%s: body %s, want the SQLSTATE only", c.name, body)
		}
	}
}
