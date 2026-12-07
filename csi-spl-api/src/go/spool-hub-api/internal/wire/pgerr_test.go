package wire

import (
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgconn"
)

var errSentinel = errors.New("store: sentinel")

// TestPublicErrorHidesPostgresText (SPL-7408): a Postgres error anywhere in
// the chain reaches a client only as its SQLSTATE, even when a wrapper copied
// the detail into its own text.
func TestPublicErrorHidesPostgresText(t *testing.T) {
	pe := &pgconn.PgError{Severity: "ERROR", Code: "23505",
		Message: `duplicate key value violates unique constraint "members_email_key"`,
		Detail:  "Key (email)=(x) already exists"}
	err := fmt.Errorf("store: add member: %w (%s): %w", pe, pe.Detail, errSentinel)
	got := PublicError(err)
	if got.Error() != "database error (SQLSTATE 23505)" {
		t.Errorf("text = %q", got.Error())
	}
	for _, leak := range []string{pe.Detail, pe.Message, "members_email_key"} {
		if strings.Contains(got.Error(), leak) {
			t.Errorf("Postgres text %q reaches the client: %q", leak, got.Error())
		}
	}
	var back *pgconn.PgError
	if !errors.As(got, &back) || back != pe || !errors.Is(got, errSentinel) {
		t.Errorf("the chain is lost: %v", got)
	}
}

// TestPublicErrorKeepsOtherErrors: an error without Postgres in its chain
// comes back unchanged, nil included.
func TestPublicErrorKeepsOtherErrors(t *testing.T) {
	err := fmt.Errorf("spool: bad task id: %w", errSentinel)
	if got := PublicError(err); got != err {
		t.Errorf("PublicError(%v) = %v, want it unchanged", err, got)
	}
	if got := PublicError(nil); got != nil {
		t.Errorf("PublicError(nil) = %v", got)
	}
}
