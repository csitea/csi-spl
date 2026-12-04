package spool

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
)

// Refused names each rejected/ envelope by its msg_id with its .reason token,
// its status, or "local"; other files and a missing dir add nothing (SPL-7230).
func TestRefusedReadsRejectedDir(t *testing.T) {
	cfg := testkit.NewConfig(t)
	st := New(cfg)
	if got := st.Refused(); len(got) != 0 {
		t.Fatalf("no rejected/ dir: %v, want empty", got)
	}
	dir := filepath.Join(cfg.HubDir(), "rejected")
	files := map[string]string{
		"20261202T185000Z--aaa.json":          "{}",
		"20261202T185000Z--aaa.json.reason":   `{"status":409,"token":"duplicate_to_human"}`,
		"20261202T185001Z--bbb.json":          "{}",
		"20261202T185001Z--bbb.json.reason":   `{"status":403}`,
		"20261202T185002Z--ccc.json":          "{}",
		"20261202T185003Z--ddd.json":          "{}",
		"20261202T185003Z--ddd.json.reason":   "not json",
		"noseparator.json":                    "{}",
		"20261202T185004Z--eee.json.typed_by": "x",
	}
	if err := os.MkdirAll(filepath.Join(dir, "sub--fff.json"), 0o775); err != nil {
		t.Fatal(err)
	}
	for name, body := range files {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	want := map[string]string{"aaa": "duplicate_to_human", "bbb": "status 403", "ccc": "local", "ddd": "local"}
	if got := st.Refused(); !reflect.DeepEqual(got, want) {
		t.Fatalf("Refused() = %v, want %v", got, want)
	}
}
