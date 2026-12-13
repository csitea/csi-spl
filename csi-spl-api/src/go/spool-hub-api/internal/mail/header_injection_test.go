package mail

import (
	"strings"
	"testing"
)

// SPL-7841 (CodeQL go/email-injection): a Subject that carries CR or LF must
// not start a header of its own; the line break folds into a space.
func TestBuildRFC822SubjectCannotInjectAHeader(t *testing.T) {
	for _, subj := range []string{"hi\r\nBcc: victim@example.com", "hi\nBcc: victim@example.com", "hi\rBcc: victim@example.com"} {
		raw := string(buildRFC822("from@example.com", Message{To: "to@example.com", Subject: subj, TextBody: "body"}))
		head, _, _ := strings.Cut(raw, "\r\n\r\n")
		for _, line := range strings.Split(head, "\r\n") {
			if strings.HasPrefix(line, "Bcc:") {
				t.Fatalf("subject %q injected a header line %q", subj, line)
			}
			if strings.ContainsAny(line, "\r\n") {
				t.Fatalf("subject %q left a bare CR or LF in header line %q", subj, line)
			}
		}
		if !strings.Contains(head, "Subject: hi Bcc: victim@example.com\r\n") {
			t.Fatalf("subject %q: want the break folded into one space, head:\n%s", subj, head)
		}
	}
}
