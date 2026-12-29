package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
)

// askOps is every `spool ask` op, for the usage line.
const askOps = "list put ack done decline raise escalate release dead queue pause enqueue lock-next renew reopen pool category holds holds_merge position"

// cmdAsk is `spool ask <op>` (CLE-77929): record, work or list the fleet's
// asks to the orchestrator - the primitive do_spl_asks_* build on - and the
// OD pool's jobs, role od (spec 134 3.4: enqueue, lock-next, renew, release,
// done, decline, reopen, pool, list --role od --free), and position, the
// dispatch holder's move of a queued row on the owner's word (spec 153
// 3.22.7). Prints the hub's answer {fleet, created, asks[, dead][, pool]}.
func cmdAsk(cfg *config.Config, args []string) int {
	op := "list"
	if len(args) > 0 && len(args[0]) > 0 && args[0][0] != '-' {
		op, args = args[0], args[1:]
	}
	fs := flag.NewFlagSet("ask", flag.ContinueOnError)
	fleet := fs.String("fleet", "", "the fleet (a lowercase slug)")
	id := fs.String("id", "", "the ask id: the msg_id of the message that raised it")
	role := fs.String("role", "", "put: the recipient role (default orch); list: only that role")
	kind := fs.String("kind", "", "put: blocker, task or escalation; enqueue: route_post, spawn, lane_verify or box_op")
	from := fs.String("from", "", "put|enqueue: the sender, <ID> or <ID>@<box>")
	topic := fs.String("topic", "", "put|enqueue: the topic (task id)")
	summary := fs.String("summary", "", "put|enqueue: one line, up to 500 bytes")
	deadline := fs.String("deadline", "", "put|enqueue: when it is due, RFC 3339 (optional)")
	discussion := fs.String("discussion", "", "put: the owner topic it works for, a lowercase uuid (default: the hub resolves --topic dispatch-<topic8>)")
	var sourceMsgs stringList
	fs.Var(&sourceMsgs, "source-msg", "put: a source message uuid the ask acts on (repeatable)")
	by := fs.String("by", "", "ack|done|decline|raise|escalate|release|dead|queue|renew|reopen|position|pool --set: the acting agent, <ID>@<box>")
	reason := fs.String("reason", "", "done|decline|dead: why (a decline and a dead-letter need one)")
	placement := fs.String("placement", "", "queue: what the placer launches, <vendor>:<slug> (optional)")
	class := fs.String("class", "", "queue: the work class, ci, refactor, bug or feature (required unless stored)")
	flagF := fs.String("flag", "", "queue: urgent (a bug over its band) or bypass (a feature outside the bands, the owner's ask)")
	flagMsg := fs.String("flag-msg", "", "queue --flag bypass: the owner message id that asked for it")
	workKind := fs.String("work-kind", "", "category: the brief's work kind (spec 143 4.4), e.g. complex_coding")
	category := fs.String("category", "", "category: the brief's category path, e.g. coding/hard")
	all := fs.Bool("all", false, "list: also the closed asks of the last week")
	onlyQueued := fs.Bool("only-queued", false, "ack: claim only while the ask is queued; a second claim, by the same id too, is refused ask_held (SPL-9991)")
	// role od (spec 134, rdb 0183)
	gen := fs.Int64("gen", 0, "renew|done|decline|release of an od job: the gen lock-next gave the holder")
	refuse := fs.String("refuse", "", "release of an od job: the harness that refuses it joins not_by (claude, grok, vibe)")
	free := fs.Bool("free", false, "list --role od: only the jobs a seat could lock now")
	seat := fs.String("seat", "", "lock-next: the locking seat, <ID>@<box>")
	vendor := fs.String("vendor", "", "lock-next: the seat's vendor (claude, grok)")
	harness := fs.String("harness", "", "lock-next: the seat's harness for not_by (default the vendor)")
	caps := fs.String("caps", "", "lock-next: the seat's caps, comma-separated (prd); the hub adds its box")
	issue := fs.String("issue", "", "enqueue|queue: the issue key, SPL-n")
	dedupe := fs.String("dedupe", "", "enqueue: one open job per kind and this key")
	vendorAllow := fs.String("vendor-allow", "", "enqueue: only this vendor's seats lock it (claude, grok)")
	needs := fs.String("needs", "", "enqueue: box:<box> or prd")
	lease := fs.Int("lease", 0, "enqueue: the lease in seconds, 15..86400 (default 120)")
	needsOwner := fs.Bool("needs-owner", false, "enqueue: the job waits for a human (needs_owner), never locked")
	set := fs.Bool("set", false, "pool: write the fields given below (with --by)")
	holds := fs.String("holds", "", `holds: the placer's whole map as a JSON object {"<ask_id>": "<reason>"}; {} clears every hold. holds_merge: only the named asks, "" clears one`)
	poolFields := askPoolFlags(fs)
	above, below, ownerMsg := askPositionFlags(fs)
	briefSHA, briefFile := askBriefFlags(fs)
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if fs.NArg() > 0 {
		fmt.Fprintf(os.Stderr, "ask: unexpected argument %q (ops: %s)\n", fs.Arg(0), askOps)
		return 1
	}
	if err := edgeIDs(cfg, map[string]*string{"from": from, "by": by, "seat": seat}); err != nil {
		return fail(err)
	}
	holdMap, err := askHoldsFlag(op, *holds)
	if err != nil {
		return fail(err)
	}
	ctx, stop := interruptible()
	defer stop()
	out, err := action.Ask(ctx, cfg, action.AskArgs{Fleet: *fleet, Op: op, AskID: *id, Role: *role, Kind: *kind, From: *from,
		Topic: *topic, Discussion: *discussion, SourceMsgIDs: sourceMsgs, Summary: *summary, Deadline: *deadline, By: *by, Reason: *reason, Place: *placement, All: *all, OnlyQueued: *onlyQueued,
		Class: *class, Flag: *flagF, FlagMsg: *flagMsg,
		Gen: *gen, Refuse: *refuse, Free: *free, Seat: *seat, Vendor: *vendor, Harness: *harness, Caps: splitList(*caps),
		IssueKey: *issue, DedupeKey: *dedupe, VendorAllow: *vendorAllow, Needs: *needs, LeaseS: *lease, NeedsOwner: *needsOwner,
		PoolSet: *set, Pool: poolFields(), WorkKind: *workKind, CategoryPath: *category, Holds: holdMap,
		Above: *above, Below: *below, OwnerMsg: *ownerMsg, BriefSHA: *briefSHA, BriefFile: *briefFile})
	if err != nil {
		return fail(err)
	}
	fmt.Println(string(out))
	return 0
}

// askHoldsFlag reads --holds: a JSON object of strings, required by the
// holds and holds_merge ops and refused with any other.
func askHoldsFlag(op, raw string) (map[string]string, error) {
	if op != "holds" && op != "holds_merge" {
		if raw != "" {
			return nil, fmt.Errorf("ask: --holds goes with holds or holds_merge only")
		}
		return nil, nil
	}
	m := map[string]string{}
	if err := json.Unmarshal([]byte(raw), &m); err != nil {
		return nil, fmt.Errorf("ask: --holds must be a JSON object of ask id to reason, e.g. {} or {\"<ask_id>\": \"<why>\"}")
	}
	return m, nil
}

// askPositionFlags declares the position flags (spec 153 3.22.7): the
// dispatch holder moves a queued row on the owner's word.
func askPositionFlags(fs *flag.FlagSet) (above, below, ownerMsg *string) {
	above = fs.String("above", "", "position: move --id directly above this queued ask, taking its priority (or --below)")
	below = fs.String("below", "", "position: move --id directly below this queued ask (or --above)")
	ownerMsg = fs.String("owner-msg", "", "position: the owner message id that asked for the move (a UUID; recorded in rank_by)")
	return above, below, ownerMsg
}

// askBriefFlags declares the queue op's brief flags (SPL-8520, rdb 0406): a
// brief any box of the fleet reads from the hub, so a placer on another box
// than the enqueuer's finds it.
func askBriefFlags(fs *flag.FlagSet) (sha, file *string) {
	sha = fs.String("brief-sha", "", "queue: the brief's sha256 file id, a blob already on the hub")
	file = fs.String("brief", "", "queue: a brief file: blob it, upload it to the hub and name it as --brief-sha")
	return sha, file
}

// askPoolFlags declares the pool --set fields on fs; the func it returns,
// called after fs.Parse, reads the ones given as od_pool fields.
func askPoolFlags(fs *flag.FlagSet) func() map[string]any {
	claudeN := fs.Int("claude-n", 0, "pool --set: the Claude seat target")
	grokN := fs.Int("grok-n", 0, "pool --set: the Grok seat target")
	minBoxes := fs.Int("min-boxes", 0, "pool --set: the boxes the seats spread over")
	vendorOut := fs.String("vendor-out", "", "pool --set: the vendor that is out (claude, grok, or empty)")
	outUntil := fs.String("out-until", "", "pool --set: until when, RFC 3339 (empty clears it)")
	kinds := fs.String("kinds", "", "pool --set: the job kinds the seats lock, comma-separated (empty: none)")
	return func() map[string]any {
		pool := map[string]any{}
		fs.Visit(func(f *flag.Flag) {
			switch f.Name {
			case "claude-n":
				pool["claude_n"] = *claudeN
			case "grok-n":
				pool["grok_n"] = *grokN
			case "min-boxes":
				pool["min_boxes"] = *minBoxes
			case "vendor-out":
				pool["vendor_out"] = *vendorOut
			case "out-until":
				pool["out_until"] = *outUntil
			case "kinds":
				pool["kinds"] = splitList(*kinds)
			}
		})
		return pool
	}
}

// splitList is a comma-separated flag as a list ("" = empty, never nil).
func splitList(s string) []string {
	out := []string{}
	for _, p := range strings.Split(s, ",") {
		if p = strings.TrimSpace(p); p != "" {
			out = append(out, p)
		}
	}
	return out
}
