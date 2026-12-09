package store

import (
	"context"
	"strings"
	"testing"
)

// TestOpenPostgresRequiresTLSOnTCP (r17-03, 017 F3): a DSN that may reach a
// TCP host without TLS is refused before any connection; a unix socket, a
// loopback host and the lde/compose override pass. The context is cancelled
// up front, so no case dials: a passing DSN ends in the cancelled ping, a
// refused one never gets that far.
func TestOpenPostgresRequiresTLSOnTCP(t *testing.T) {
	cases := []struct {
		name, dsn string
		allow     bool
		refused   bool
	}{
		{"tcp sslmode=disable", "postgres://u@10.0.0.1/db?sslmode=disable", false, true},
		{"tcp sslmode=prefer falls back to plaintext", "postgres://u@10.0.0.1/db?sslmode=prefer", false, true},
		{"tcp sslmode=allow starts in plaintext", "postgres://u@10.0.0.1/db?sslmode=allow", false, true},
		{"tcp no sslmode is prefer", "postgres://u@10.0.0.1/db", false, true},
		{"keyword form, tcp disable", "host=db.example.com user=u dbname=db sslmode=disable", false, true},
		{"second host of a list is plaintext tcp", "postgres://u@127.0.0.1,10.0.0.1/db?sslmode=disable", false, true},
		{"tcp sslmode=require", "postgres://u@10.0.0.1/db?sslmode=require", false, false},
		{"tcp sslmode=verify-full", "postgres://u@db.example.com/db?sslmode=verify-full", false, false},
		{"cloud run unix socket", "postgres://u@/db?host=/cloudsql/p:r:i", false, false},
		{"keyword form, unix socket", "host=/var/run/postgresql user=u dbname=db sslmode=disable", false, false},
		{"loopback v4", "postgres://u@127.0.0.1:5432/db?sslmode=disable", false, false},
		{"loopback v6", "postgres://u@[::1]:5432/db?sslmode=disable", false, false},
		{"localhost", "postgres://u@localhost/db?sslmode=disable", false, false},
		{"override lets compose through", "postgres://u@pg:5432/db?sslmode=disable", true, false},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if c.allow {
				t.Setenv("SPOOL_HUB_DB_ALLOW_PLAINTEXT", "1")
			} else {
				t.Setenv("SPOOL_HUB_DB_ALLOW_PLAINTEXT", "")
			}
			ctx, cancel := context.WithCancel(context.Background())
			cancel()
			st, err := OpenPostgres(ctx, c.dsn)
			if st != nil {
				st.Close()
				t.Fatal("OpenPostgres returned a store on a cancelled context")
			}
			if err == nil {
				t.Fatal("OpenPostgres returned no error on a cancelled context")
			}
			if got := strings.Contains(err.Error(), "without TLS"); got != c.refused {
				t.Fatalf("refused=%v, want %v: %v", got, c.refused, err)
			}
		})
	}
}
