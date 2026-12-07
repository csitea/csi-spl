package wire

import (
	"encoding/json"
	"errors"
	"net/http"

	"github.com/jackc/pgx/v5/pgconn"
)

// WriteJSON answers status with v as the JSON body. Headers set before the
// call (Cache-Control, Retry-After) are kept. It is the one response writer
// of the hub, auth, payments and edge packages (SPL-1031).
func WriteJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	json.NewEncoder(w).Encode(v) //nolint:errcheck // the client went away; nothing to answer
}

// WriteError answers status with the shared error envelope
// (003 contracts/http-v1.md): {"error": token, "detail": detail}.
func WriteError(w http.ResponseWriter, status int, token, detail string) {
	WriteJSON(w, status, ErrorBody{Error: token, Detail: detail})
}

// PublicError keeps Postgres's own text away from a client (SPL-7408): when a
// *pgconn.PgError is anywhere in err's chain, the text is only its SQLSTATE
// and a generic line, since the message, the detail or a wrapper that copied
// them can carry a constraint name or a stored value. Any other error comes
// back as it is. errors.Is and errors.As still see the whole chain.
func PublicError(err error) error {
	var pe *pgconn.PgError
	if !errors.As(err, &pe) {
		return err
	}
	return &publicPgError{code: pe.Code, err: err}
}

type publicPgError struct {
	code string
	err  error
}

func (e *publicPgError) Error() string { return "database error (SQLSTATE " + e.code + ")" }

func (e *publicPgError) Unwrap() error { return e.err }
