// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"reflect"
	"testing"
)

// Spec 212 row M2 (SPL-8921): the issue-key extractor.
//
//	go test ./internal/store -run IssueKeysIn -v

// TestIssueKeysInBoundaryTable is spec 212 4.2's table, plus the case of the
// prefix and a foreign prefix.
// RED CONTROL: drop issueKeyBounded's right-hand check and "SPL-12a" and
// "SPL-12.js" read 12; drop the fence range and the fenced key reads 12.
func TestIssueKeysInBoundaryTable(t *testing.T) {
	cases := []struct {
		name, body string
		want       []int
	}{
		{"exact", "See SPL-12 for details", []int{12}},
		{"12 vs 123", "SPL-123 and SPL-12", []int{123, 12}},
		{"prefix neighbours", "XSPL-12 1SPL-12 foo/SPL-12 @SPL-12 #SPL-12 a.SPL-12", nil},
		{"suffix neighbours", "SPL-12a SPL-12_bar SPL-12.js SPL-12-foo SPL-12/x SPL-12@x", nil},
		{"trailing punctuation", "Done (SPL-12). Also SPL-12, SPL-12:", []int{12}},
		{"leading zero", "SPL-012 SPL-12abc SPL-0", nil},
		{"empty", "", nil},
		{"quotes", `"see \"SPL-12\"" and 'SPL-123'`, []int{12, 123}},
		{"newline", "SPL-12\n", []int{12}},
		{"crlf", "SPL-12\r\n", []int{12}},
		{"fence and url", "```\nSPL-12\n``` https://x/SPL-12 www.x.io/SPL-12", nil},
		{"unclosed fence", "ok\n```\nSPL-12", nil},
		{"markdown link", "[SPL-12](/issues?issue=SPL-12)", nil},
		{"inline key alone", "`SPL-12`", []int{12}},
		{"inline code", "`fix SPL-12 now` and `git commit -m \"SPL-13\"`", nil},
		{"any case", "spl-7 and Spl-8", []int{7, 8}},
		{"foreign prefix", "CSI-35 and SPLX-3", nil},
		{"ten digits", "SPL-1234567890", nil},
	}
	for _, c := range cases {
		if got := issueKeysIn(c.body, "SPL"); !reflect.DeepEqual(got, c.want) {
			t.Errorf("%s: issueKeysIn(%q) = %v, want %v", c.name, c.body, got, c.want)
		}
	}
	if got := issueKeysIn("SPL-12", "not a prefix"); got != nil {
		t.Errorf("a bad prefix reads %v", got)
	}
}
