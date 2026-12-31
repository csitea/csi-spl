package auth_test

import (
	"errors"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/mail"
)

// SPL-9389: the sign-up log tells a mail that may have gone out (a warning)
// from one that did not (an error), with no address; the answer is the same.
func TestRegisterLogsMailOutcome(t *testing.T) {
	const warn, failed = `"level":"warn"`, `"level":"error"`
	for _, c := range []struct {
		err       error
		level, no string
		message   string
	}{
		{errors.New("mail: RCPT TO: 550"), failed, warn, "auth.native_mail_send (non-fatal)"},
		{fmt.Errorf("mail: %w: timeout", mail.ErrOutcomeUnknown), warn, failed, "auth.native_mail_outcome_unknown (non-fatal)"},
	} {
		logs := &syncBuf{}
		r := newResetRig(t, true, logs, &memRevoker{})
		r.box.Err = c.err
		got := r.post(t, nil, "register", map[string]string{"email": "new@example.com", "password": pwA})
		out := logs.String()
		if got.code != http.StatusAccepted || !strings.Contains(out, c.level) || strings.Contains(out, c.no) ||
			!strings.Contains(out, `"message":"`+c.message) || strings.Contains(out, "new@example.com") {
			t.Errorf("%v: %d, log %s", c.err, got.code, out)
		}
	}
}
