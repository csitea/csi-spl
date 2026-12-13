package blob

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// SPL-7841 (CodeQL go/path-injection): a Dir key never reaches outside Root,
// whatever door it comes through.
func TestDirRefusesAKeyOutsideRoot(t *testing.T) {
	base := t.TempDir()
	root := filepath.Join(base, "root")
	if err := os.MkdirAll(root, 0o755); err != nil {
		t.Fatal(err)
	}
	outside := filepath.Join(base, "outside")
	if err := os.WriteFile(outside, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	d := Dir{Root: root}
	ctx := context.Background()
	for _, key := range []string{"../outside", "a/../../outside", "/etc/passwd", "..", "a/../.."} {
		if err := d.Put(ctx, key, []byte("y")); !errors.Is(err, ErrBadKey) {
			t.Errorf("Put(%q) = %v; want ErrBadKey", key, err)
		}
		if _, err := d.Get(ctx, key); !errors.Is(err, ErrBadKey) {
			t.Errorf("Get(%q) = %v; want ErrBadKey", key, err)
		}
		if err := d.Delete(ctx, key); !errors.Is(err, ErrBadKey) {
			t.Errorf("Delete(%q) = %v; want ErrBadKey", key, err)
		}
		if _, err := d.Exists(ctx, key); !errors.Is(err, ErrBadKey) {
			t.Errorf("Exists(%q) = %v; want ErrBadKey", key, err)
		}
		if _, err := d.Promote(ctx, "tmp/a", key); !errors.Is(err, ErrBadKey) {
			t.Errorf("Promote(_, %q) = %v; want ErrBadKey", key, err)
		}
	}
	if b, err := os.ReadFile(outside); err != nil || string(b) != "x" {
		t.Fatalf("the file outside Root changed: %q, %v", b, err)
	}
	// the whole store (prefix "") and an ordinary key still work
	if err := d.Put(ctx, "t1/files/ab", []byte("z")); err != nil {
		t.Fatalf("Put(ordinary key) = %v", err)
	}
	if n, err := d.PrefixBytes(ctx, ""); err != nil || n != 1 {
		t.Fatalf("PrefixBytes(\"\") = %d, %v; want 1, nil", n, err)
	}
}
