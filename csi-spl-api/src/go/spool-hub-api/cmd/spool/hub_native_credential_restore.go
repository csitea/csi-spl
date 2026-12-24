package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"regexp"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

var nativeRestoreHumanRe = regexp.MustCompile(`^HUM-[0-9]+$`)

// cmdHubNativeCredentialRestore takes a test account's sign-in rows to a file
// before a password is set on it, and puts them back after (spec 015 FR-006d).
// The verdict holds table names, row counts and equal or not, nothing else.
func cmdHubNativeCredentialRestore(args []string) int {
	fs := flag.NewFlagSet("hub-native-credential-restore", flag.ContinueOnError)
	mode := fs.String("mode", "", "snapshot (reads only, writes --file) | rehearse (restore, compare, always roll back) | restore (commit only when every row is equal)")
	human := fs.String("human", "", "the test account, HUM-<n>; every membership must be in e2e or e2e-<x>")
	file := fs.String("file", "", "the snapshot: a new file for snapshot (0600), an existing one for the others")
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if (*mode != "snapshot" && *mode != "rehearse" && *mode != "restore") || !nativeRestoreHumanRe.MatchString(*human) || *file == "" || *dsn == "" {
		return fail(errors.New("--mode snapshot|rehearse|restore, --human HUM-<n>, --file and --db / $SPOOL_HUB_DB_DSN are required"))
	}
	ctx, stop := interruptible()
	defer stop()
	pg, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer pg.Close()
	verdict := map[string]any{"mode": *mode, "human_id": *human, "status": "snapshot"}
	if *mode == "snapshot" {
		snap, err := pg.NativeCredentialSnapshot(ctx, *human)
		if err == nil {
			err = writeNativeSnapshot(*file, snap)
		}
		if err != nil {
			return fail(err)
		}
		rows := map[string]int{}
		for table, r := range snap.Rows {
			rows[table] = len(r)
		}
		verdict["rows"] = rows
		fmt.Println(action.JSON(verdict))
		return 0
	}
	raw, err := os.ReadFile(*file)
	if err != nil {
		return fail(err)
	}
	var snap store.NativeSnapshot
	if json.Unmarshal(raw, &snap) != nil {
		return fail(store.ErrNativeSnapshot) // never the parse error: it may quote the file
	}
	report, err := pg.NativeCredentialRestore(ctx, *human, snap, *mode == "restore")
	verdict["tables"], verdict["status"] = report, map[string]string{"rehearse": "rehearsed", "restore": "restored"}[*mode]
	if err != nil {
		verdict["status"] = "refused"
	}
	fmt.Println(action.JSON(verdict))
	if err != nil {
		return fail(err)
	}
	return 0
}

// writeNativeSnapshot writes a NEW 0600 file; an existing path is refused.
func writeNativeSnapshot(path string, snap store.NativeSnapshot) error {
	b, err := json.Marshal(snap)
	if err != nil {
		return err
	}
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	_, err = f.Write(b)
	if err = errors.Join(err, f.Sync(), f.Close()); err != nil {
		return errors.Join(err, os.Remove(path)) // half a snapshot is none
	}
	return nil
}
