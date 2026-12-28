package hub

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The table of store's TestIssueAttrBackfillMigrate (rdb 0444, SPL-9355, spec
// 135 section 14.3) holds what IssueAttrValue and dodBlock give; a blank value
// (a lone no-break space) counts as none.
func TestIssueAttrBackfillTable(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "store", "testdata", "issue_attr_backfill.json"))
	if err != nil {
		t.Fatal(err)
	}
	var table []struct {
		Name, Desc string
		Want       map[string]string
	}
	if err := json.Unmarshal(raw, &table); err != nil || len(table) == 0 {
		t.Fatalf("table: %d rows, %v", len(table), err)
	}
	for _, c := range table {
		for n, v := range issueLineValues(c.Desc) {
			if strings.TrimSpace(v) == "" {
				v = ""
			}
			if f := issueFieldLines[n].name; v != c.Want[f] {
				t.Errorf("%s: %s = %q, want %q", c.Name, f, v, c.Want[f])
			}
		}
	}
}
