package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
)

// cmdAuthReplica is the Auth Replicator's box side (SPL-7854, spec 058
// "Auth Replicator"), signed by the box's key and scoped to its own
// workspace:
//
//	auth-replica enroll --kind claude
//	auth-replica recipients --kind claude
//	auth-replica publish --kind claude --dir <d> --account acct-<8 hex> --expires-at <RFC 3339 | epoch ms>
//	                     [--signed-in-at <RFC 3339 | epoch ms> --base-gen <n>]   (a sign-in claim, SPL-8158)
//	                     [--boxes <a,b>]   (seal only to these trusted boxes, SPL-9953)
//	auth-replica fetch --kind claude --dir <d 0700>
//
// Each prints one JSON object (names, counts, the account label and times;
// never a byte of the sign-in) and exits non-zero on any refusal.
func cmdAuthReplica(cfg *config.Config, args []string) int {
	usage := errors.New("usage: spool auth-replica enroll|recipients|publish|fetch --kind claude [--dir <d>] [--account <label> --expires-at <t>] [--boxes <a,b>]")
	if len(args) == 0 {
		return fail(usage)
	}
	fs := flag.NewFlagSet("auth-replica "+args[0], flag.ContinueOnError)
	kind := fs.String("kind", "claude", "the CLI whose sign-in replicates")
	dir := fs.String("dir", "", "publish: the sign-in files; fetch: where they land (0700)")
	account := fs.String("account", "", "publish: the account label acct-<8 hex>")
	expires := fs.String("expires-at", "", "publish: the sign-in's expiry, RFC 3339 or epoch ms")
	signedIn := fs.String("signed-in-at", "", "publish: a sign-in claim, when a human signed in here, RFC 3339 or epoch ms")
	baseGen := fs.Int64("base-gen", 0, "publish: with --signed-in-at, the stored sign-in generation this box last saw")
	boxes := fs.String("boxes", "", "publish: seal only to these trusted boxes, comma separated (not given: to every one; empty: refused)")
	if err := fs.Parse(args[1:]); err != nil || fs.NArg() > 0 {
		return fail(usage)
	}
	in := action.AuthReplicaArgs{Kind: *kind, Dir: *dir, AccountLabel: *account, BaseGen: *baseGen}
	fs.Visit(func(f *flag.Flag) {
		if f.Name == "boxes" {
			in.Boxes = strings.Split(*boxes, ",")
		}
	})
	ctx, stop := interruptible()
	defer stop()
	var out any
	var err error
	switch args[0] {
	case "enroll":
		out, err = action.AuthReplicaEnroll(ctx, cfg, in)
	case "recipients":
		out, err = action.AuthReplicaRecipients(ctx, cfg, in)
	case "publish":
		if in.ExpiresAt, err = parseExpiry(*expires); err == nil && *signedIn != "" {
			in.SignedInAt, err = parseExpiry(*signedIn)
		}
		if err == nil {
			out, err = action.AuthReplicaPublish(ctx, cfg, in)
		}
	case "fetch":
		out, err = action.AuthReplicaFetch(ctx, cfg, in)
	default:
		return fail(usage)
	}
	if err != nil {
		return fail(err)
	}
	raw, _ := json.Marshal(out)
	fmt.Println(string(raw))
	return 0
}

// parseExpiry reads RFC 3339 or epoch milliseconds (claudeAiOauth.expiresAt).
func parseExpiry(s string) (time.Time, error) {
	if ms, err := strconv.ParseInt(s, 10, 64); err == nil && ms > 0 {
		return time.UnixMilli(ms).UTC(), nil
	}
	t, err := time.Parse(time.RFC3339, s)
	if err != nil {
		return time.Time{}, errors.New("--expires-at and --signed-in-at must be RFC 3339 or epoch ms")
	}
	return t, nil
}
