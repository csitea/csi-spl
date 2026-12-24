package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// cmdMessageTagsBackfill tags, once, a workspace's existing messages with the
// issues they name (spec 212 row M2b, SPL-9439), straight on the hub DB like
// `spool migrate`:
//
//	message-tags-backfill --tenant <id> --lobby <uuid|none> [--db <dsn>] [--after <ts>,<msg_id>] [--batch n] [--write]
//	message-tags-backfill --tenant <id> --undo [--db <dsn>] [--batch n] [--write]
//
// Without --write it counts and writes nothing. Each committed batch prints
// "progress <json>" on stderr with the cursor --after continues from; the
// totals go to stdout as JSON. Run by csi-spl-orc do_spl_message_tags_backfill
// through the Cloud SQL proxy.
func cmdMessageTagsBackfill(args []string) int {
	fs := flag.NewFlagSet("message-tags-backfill", flag.ContinueOnError)
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	tenant := fs.String("tenant", "", "the workspace (required)")
	lobby := fs.String("lobby", "", "the hub's lobby task id, or none (required, but for --undo)")
	after := fs.String("after", "", "continue after this message: <RFC3339 ts>,<msg_id>, as a stopped run printed it")
	batch := fs.Int("batch", store.IssueTagBatch, "messages (undo: links) per transaction")
	undo := fs.Bool("undo", false, "delete the back-filled tags instead")
	write := fs.Bool("write", false, "write (default: count only)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *dsn == "" || *tenant == "" || (*lobby == "") != *undo || (*undo && *after != "") || fs.NArg() != 0 {
		return fail(errors.New("--db / $SPOOL_HUB_DB_DSN, --tenant and one of --lobby and --undo are required; --after goes with --lobby"))
	}
	ts, id, err := backfillCursor(*after)
	if err != nil {
		return fail(err)
	}
	ctx, stop := interruptible()
	defer stop()
	pg, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer pg.Close()
	var res any
	if *undo {
		res, err = pg.UndoIssueTagBackfill(ctx, *tenant, *batch, *write, time.Now(), func(r store.IssueTagUndoResult) { printProgress(r) })
	} else {
		res, err = pg.BackfillIssueTags(ctx, store.IssueTagBackfill{Tenant: *tenant, Lobby: strings.TrimPrefix(*lobby, "none"), Batch: *batch,
			Write: *write, At: time.Now(), AfterTS: ts, AfterID: id, Progress: func(r store.IssueTagBackfillResult) { printProgress(r) }})
	}
	if err != nil {
		return fail(err)
	}
	if err := json.NewEncoder(os.Stdout).Encode(res); err != nil {
		return fail(err)
	}
	return 0
}

// printProgress is one committed batch's line.
func printProgress(r any) {
	b, _ := json.Marshal(r) //nolint:errcheck // two plain structs
	fmt.Fprintf(os.Stderr, "progress %s\n", b)
}

// backfillCursor parses --after; "" is the start.
func backfillCursor(s string) (time.Time, string, error) {
	if s == "" {
		return time.Time{}, "", nil
	}
	at, id, _ := strings.Cut(s, ",")
	ts, err := time.Parse(time.RFC3339Nano, at)
	if err != nil || !msg.IsUUID(id) {
		return time.Time{}, "", fmt.Errorf("--after %q is not <RFC3339 ts>,<msg_id>", s)
	}
	return ts, id, nil
}
