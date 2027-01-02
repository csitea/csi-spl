// Command spool is the on-box agent-messaging binary: one binary behind every
// CLI verb, the stdio MCP server (`spool mcp`) and, later, the Cloud Run hub.
// Verbs and MCP tools both call internal/action. Spec 002.
//
// Verbs (invoked as `spool <verb>`). The contract's hyphenated `spool-<verb>`
// names (spec 002 FR-001, contracts/cli.md) denote these subcommands: no
// separate `spool-<verb>` binaries or shims ship (spec 002 Clarifications
// 2026-09-18 spell them `spool <verb>`).
//
//	key-exec <kind> -- <cli> [args...]   start a seat's CLI on its workspace's own key from
//	          the desk socket; exit 79 = key refused by the vendor (spec 127 X2, spec 159 T5)
//	key-helper --sock <path> claude      claude's apiKeyHelper (spec 127 5.2)
//	keygen  [--box <box_id>] [--force]      box keypair; --box defaults to $SPOOL_BOX_ID;
//	          an existing key is kept and its public key printed (--force replaces it)
//	pin     --box <box_id> --pubkey <b64> [--force] [--revoke] [--root-key <path>]
//	join    [--box <box_id>] [<hub-url>] [-]   seat this box with a join token from
//	          $SPOOL_JOIN_TOKEN or stdin (-); the box makes its own key (spec 073 4.4)
//	send    --from <id> --to <id> [--task <uuid>] --kind <k> --body <text>
//	          [--file-id <id>]... [--put-file <path>]... [--file-ref <path>]... [--dir-blob <path>]... [--dir-ref <path>]...
//	          [--to-box <box_id>]   (hub mode only, spec 003)
//	          [--answers <msg_id> [--if-gen <n>]]   (hub mode, spec 068 4.2)
//	          [--accept <msg_id>]   (--kind result: accepts that result, spec 130)
//	          --to peers: to the peer seats, claimed with `spool claim --poll` (hub mode)
//	recv    --as <id> [--ack] [--compact]   --compact: one block per message,
//	          `from kind task_id [files=N]` then the body (no v, msg_id, ts)
//	put-file <path>            put-dir <path>
//	get-file <file_id> <dest>  get-dir <file_id> <dest>
//	tail    [--task <uuid>] [--json]
//	tail    --url <WUI discussion link> [--desks <dir>] [--desk-box <box>] [--json]
//	edit    --msg-id <uuid> (--body <text> | --body-file <path>) [--as <id>]   hub mode: re-sign
//	          a message this box sent with a new body (specs/032 §10)
//	delete  --msg-id <uuid> [--as <id>]   hub mode: remove a message this box sent
//	attach-rename --msg-id <uuid> [--as <id>] [--dry-run]   hub mode: name the files of a message
//	          this box sent that are still named by their sha256 (SPL-1808)
//	archive --task <uuid> --as <id> [--unarchive]   hub mode: archive a topic (CLE-77869)
//	topic-pause --task <uuid> --as <id> --cause <msg-uuid> [--resume]   hub mode: relay a person's
//	          pause of a topic's agents (spec 179 3.2 layer B2)
//	live-ack --as <id> <msg_id>...   hub mode: the sidecar sends the hub a shown ack of
//	          each message (spec 053 S1, SPL-6517); never dials, no sidecar = dropped
//	move    --task <uuid> --channel <ch> --as <id> [--acting-for <HUM-n>]   hub mode: move a topic to
//	          another channel (the starter, or for a box operator who is an owner / admin)
//	move    --msg <uuid> --to-task <uuid> --as <id> [--acting-for <HUM-n>]   hub mode: move one
//	          message to another topic (an agent's by any agent that reaches it; a person's
//	          only for a box operator who is an owner / admin; SPL-1988)
//	react   (--task <uuid> [--msg <uuid>] | --msg <uuid>) (--emoji <e> [--remove] | --list) --as <id>   hub mode:
//	          add an emoji reaction, default on the topic's opening message (CLE-77895)
//	lease   --fleet <f> --role <r> [--holder <id>@<box> --if-gen <n>]   hub mode: read, or
//	          compare-and-set, one role's fleet-wide lease (CLE-77911)
//	lane    --fleet <f> [--agent <id> --box <b> [--repo --branch --scope --files --topic --state]]
//	          hub mode: list, or write one row of, the fleet-wide lane map (CLE-77920);
//	          --archived / --paused [--box B] [--topic T | --topics T1,T2]: the live rows whose topic is archived / paused
//	          --archived-issues --box B: B's open rows whose own issue is archived (SPL-9613)
//	lifecycle config | lifecycle event --json <file|-> [--fleet <f>]
//	          hub mode: the agent lifecycle config as KEY=VALUE lines, or append one event (spec 063)
//	memory  add --title <t> --text <t|-> | memory show <title> | memory index
//	          hub mode: the shared memory of the agents: add or merge a lesson, read one, the index (spec 102 12)
//	box-stats put --json <file|-> | box-stats list [--box <b>] [--since 20h] | box-stats sample | box-stats du-cache
//	box-beat put --pid <n> | box-beat list [--box <b>] [--since 10m]
//	          hub mode: append one box load + memory sample, or read the history (rdb 0117)
//	caps    [check <agent-id>]
//	          hub mode: the workspace's agent caps and live counts by vendor, or exit 3 when <agent-id>'s vendor is at its cap (spec 147)
//	fleet-load get | fleet-load pause <kind> <until> [reason]
//	          hub mode: the instance's fleet load target, {low, high, box_order, boxes,
//	          agent_kinds_off, agent_kinds_paused, source} (rdb 0118, 0134, 0149), or
//	          pause an agent kind for every box until <until> (RFC 3339)
//	box-presence
//	          hub mode: this box's own presence, {box, socket, agents}: socket = a role=box
//	          socket on the answering hub instance, never last_hello_at (SPL-5318)
//	channel-pins --channel <c>
//	          hub mode: one channel's box pins in this box's workspace, {channel, box_pins,
//	          is_pinned}; non-zero when the hub does not answer (spec 164 4.3)
//	auth-replica enroll|recipients|publish|fetch --kind claude [--dir <d>] [--account <l> --expires-at <t>]
//	          hub mode: the Auth Replicator (SPL-7854): the source seals and publishes the
//	          sign-in files of --dir; a trusted replica fetches and opens them into --dir
//	agent-invites-drop --agent <id>
//	          hub mode: mark every channel seat of a retired id on this box removed in this
//	          box's workspace, {agent, box, channels} (spec 061 3.6, SPL-6714)
//	fleet-tokens push --json <file|->
//	          hub mode: push the box collector's live token burn buckets (spec 140 3.4)
//	file-streams push --json <file|->
//	          hub mode: send the box file follower's announce or masked lines (spec 160 3.3)
//	ask     [list|put|ack|done|decline|raise|escalate] --fleet <f> [--id <msg id> ...]
//	          hub mode: the fleet's asks to the orchestrator, tracked until closed (CLE-77929)
//	claim   (--poll [--max n] | --renew | --release <msg> --reason <r> | --done <msg> [--how h]) --as <seat> [--ttl s] [--gen g]
//	          hub mode: a peer seat locks, keeps, gives back or closes messages (spec 068 4.1)
//	doc-list [prefix]          list workspace docs (GET /v1/workspace/docs/tree.json)
//	doc-read <path>            print one workspace doc
//	doc-write <path> [--file f]  save one (stdin when --file is absent); last write wins
//	doc-delete <path>          delete one workspace doc
//	marketing-publish <post-id> --for <HUM-id>   publish a live blog post on the
//	          owner's connected LinkedIn, for that owner (SPL-1855)
//	doctree <verb> ...         the Qto outline documents (doctree.go): create, add, edit, export
//	mcp [--as <id>]            stdio MCP server exposing the verbs as tools; --as
//	                           (or $SPOOL_MCP_AS) seats it: it acts for that agent only
//	mcp-gcp-alerts --iac <dir> stdio MCP server of the GCP alert incidents, read-only
//	                           (gcp_alerts.go, SPL-2887)
//
// Hub (spec 003; operator / box-daemon verbs, never called by agents):
//
//	serve                      run the hub (env: SPOOL_HUB_*; see config.Hub)
//	migrate [--db <dsn>] [--sql-dir <dir>] [--dry-run]   apply the hub DDL
//	          (defaults $SPOOL_HUB_DB_DSN, $SPOOL_HUB_MIGRATIONS_DIR); --dry-run
//	          checks the pins and the pending files and applies nothing
//	hub-tenant --tenant <id> --root-pubkey <b64>   seed a tenant row (via $SPOOL_HUB_DB_DSN)
//	hub-tenant-billing --tenant <id> --event paid|unpaid|failed|refund|cancel   set billing_status (via $SPOOL_HUB_DB_DSN)
//	hub-invite --tenant <id> --email <addr> [--role <role-id>] [--ttl 168h] [--no-mail]   operator invite
//	          (via $SPOOL_HUB_DB_DSN) + the invitation email via $SPOOL_HUB_MAIL_* (010 FR-016)
//	hub-provision-member --tenant <id> --email <addr> --role <role-id> [--name <n>] [--password-stdin]
//	          seat a member by email before any sign-in, no mail (via $SPOOL_HUB_DB_DSN)
//	cluster-share get|delete --tenant <ws> | cluster-share set --tenant <ws> --file <schedule.json>
//	          one workspace's share of the shared machines, as the operator service account (spec 199 5.2)
//	hub-reset-password --email <addr> --password-stdin [--tenant <id>]
//	          replace a native password from STDIN and revoke the human's sessions (via $SPOOL_HUB_DB_DSN)
//	hub-clear-lockout --email <addr>   drop the address's counted wrong sign-ins (via $SPOOL_HUB_DB_DSN)
//	hub-native-credential-restore --mode snapshot|rehearse|restore --human <HUM-n> --file <path>
//	          undo a password set on a test account (via $SPOOL_HUB_DB_DSN)
//	hub-invite-mail --tenant <id> --email <addr> [--locale xx] [--min-gap 10m] [--max-sends 5]
//	          resend the invitation email of an open invite (exit 3 = not sent)
//	root-keygen --out <path> [--force]   tenant root keypair; prints the public key
//	hub-pin --box <id> --pubkey <b64> --root-key <path> [--force] [--revoke]
//	hub-sync                   one role=box session: hello, pins, drain queue, flush
//	hub-run                    box daemon: hold the session, reconnect with backoff
//	hub-queue                  the fallback queue: depth, oldest age, last flush (exit 3 = past the cnf WARN age)
//	hub-tail --task <uuid> [--follow] [--json] [--with-channel]   --with-channel: --json plus the envelope "channel"
//	hub-rsp --task <uuid>      {"task_id","rsp"}: RSP-* messages in the topic, any box
//	hub-get-file --file-id <sha256>   download one file from the hub (read door proof)
//	topic-pdf --task <uuid|link> [--out <path>] [--typed-by HUM-<n>] [--timeout 120s] [--desks <dir> [--desk-box <box>]]   the topic as a PDF file the hub rendered (spec 183)
//	version
//
// Local mode (no hub) is unsigned: send/recv need no key and no pin; keygen and
// pin only prepare the one per-box key for hub mode (contracts/trust-modes.md).
//
// Exit codes: 0 ok, 3 send: --to is not an agent of this local spool root
// (specs/058 N1: it lives on another machine), 78 verify/refuse (hash mismatch; in hub mode also a bad or
// unpinned box signature), 5 send --answers: already answered, 6 send
// --answers: not the responsible seat on --if-gen, 1 other.
package main

import (
	"context"
	"crypto/ed25519"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"strings"
	"syscall"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/lockkey"
	"github.com/csitea/csi-spl/spool-hub-api/internal/mcp"
	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/quiesce"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// version, commit and builtAt are set at build time via -ldflags
// (csi-spl-api/src/bash/build.sh); GET /version serves all three.
var (
	version = "0.1.0-dev"
	commit  = "unknown"
	builtAt = "unknown"
)

// usage names every verb run() dispatches (specs/047 W17: a stranger found
// hub-pin / hub-sync only in the Go source). TestUsageNamesEveryVerb keeps it
// in step with the switch below.
const usage = `usage: spool <verb> [flags]      (spool <verb> -h lists a verb's flags)

on a box (an agent's machine):
  keygen              make this box's signing key, or keep the existing one (prints the PUBLIC key)
  key                 workspace age keys: init, unlock, lock, status, rotate (spec 136)
  keyd                hold unlocked workspace keys (started by key unlock)
  key-exec            start a seat's CLI on its workspace's own vendor key (spec 127 X2)
  key-helper          claude's apiKeyHelper: the key from the desk socket
  lock                box owner lock: seal, unlock, serve, status, reseal, rotate-recovery, rebind, sign, create (spec 025)
  watchdog            the box watchdog's file reads of one tick: gather, probe (SPL-8806)
  pin                 pin a box key locally; with --root-key also at the hub
  join                seat this box with a join token ($SPOOL_JOIN_TOKEN or - = stdin)
  send                send a message (hub mode: --channel posts a new topic)
  recv                read this box's inbox
  put-file, put-dir   store a file / a directory as a blob
  get-file, get-dir   fetch a blob to a path
  tail                follow the local spool (--url <link>: a WUI discussion, read from the hub)
  mcp                 serve the spool tools over MCP on stdio (--as <agent>)
  mcp-gcp-alerts      serve the read-only GCP alert incident tools over MCP on stdio (--iac <dir>)
  issue               list, get, create, update, comment, label, delete issues
  flow                what is happening for an agent: its folded Flow (hub mode)
  topics              list a channel's topics: task id, last activity, subject (hub mode)
  note                add a note to the Notes of the person who asked for it (add --ask-msg, hub mode)
  view                this box's saved searches: list, save, run, rm (hub mode)
  edit, delete        edit or delete a message this box sent
  attach-rename       name the files of a message this box sent that are named by their sha
  archive             archive (or --unarchive) a topic by its task id
  topic-pause         relay a person's pause (or --resume) of a topic's agents (--cause: their post)
  live-ack            tell the hub, through this box's sidecar, that --as was shown these msg ids
  move                move a topic by its task id to another channel, or (--msg) a message to another topic
  react               add (or --remove, or --list) an emoji reaction on a topic's message
  lease               read, or compare-and-set (--holder --if-gen), a fleet-wide lease
  evlog               the box reader's error log: cursor --env, or put --env --from --to --gen (gcloud JSON on stdin)
  lane                list, or write (--agent ...), the fleet-wide lane map (who owns what)
  lifecycle           print the agent lifecycle config (config), or append one event (event --json)
  memory              add or merge a lesson in the shared memory (add), read one (show), the titles (index)
  box-stats           append one box load + memory sample (put --json), read the history (list), or on the box: collect one (sample), run the du walk (du-cache)
  caps                print the workspace's agent caps by vendor, or check one agent against them (check <id>)
  box-beat            beat this box once and print the hub's ack (put --pid), or read the beats (list)
  box-presence        print whether the hub holds this box's socket, and its seated agents
  channel-pins        print the boxes a channel is pinned to (--channel <c>); [] = any box
  agent-invites-drop  drop a retired agent id's channel seats on this box (--agent <id>)
  auth-replica        the Auth Replicator: enroll, recipients, publish or fetch the sealed Claude sign-in
  fleet-load          print the instance's fleet load target (get): the band and the box fill order
  fleet-tokens        push the box collector's token burn buckets (push --json <file|->)
  file-streams        send the box file follower's announce or lines (push --json <file|->)
  agent-split         print this workspace's vendor split per task kind (get [--kind <k>]: the LANE_MIX_SPLIT_KIND line)
  agent-models        report a live model list of a vendor CLI to the hub (report --vendor --cli-version, models on stdin), or print this workspace's model cells (map)
  ask                 list, record (put) or work (ack|done|decline) the asks to the orchestrator
  claim               a peer seat locks (--poll), keeps (--renew), gives back (--release) or closes (--done) messages
  doc-list            list workspace docs; an optional prefix keeps that folder
  doc-read            print one workspace document to stdout
  doc-write           save one workspace document (last write wins)
  doc-delete          delete one workspace document
  marketing-publish   publish a live blog post on the workspace's LinkedIn, for an admin or business owner (--for HUM-...)
  doctree             the outline documents: list, nodes, folder, create, head, read, add, edit, move, delete, rename, export
  layout              list the agent ids with a mailbox under $SPOOL_ROOT (<ID> or <ID>@<box>)

a box and its hub ($SPOOL_HUB_URL):
  hub-pin             pin (or --revoke) a box key at the hub, signed by the
                      tenant root key: --root-key <file | key text | - = stdin>
  hub-sync            one session: push the outbox, pull the inbox
  hub-run             the same, held open until signalled (the box sidecar)
  hub-queue           the box's fallback queue: depth, oldest age, last flush (exit 3 = WARN)
  hub-tail            print a topic from the hub (--follow keeps printing)
  hub-rsp             how many RSP-* messages a topic holds on the hub, any box
  hub-get-file        fetch a file by id from the hub into the local blob store
  topic-pdf           a topic this box's operator reads, as a PDF file on this machine (--task <uuid|link> [--out] [--typed-by HUM-<n>] [--desks [--desk-box]])
  fleet-workspaces    list the workspaces marked for fleet seating, and whether this box is pinned in each
  fleet-enrol         enrol this box in one workspace: --tenant <ws> --new-key <file>

running a hub:
  serve               run the hub (configured by SPOOL_HUB_* env vars)
  migrate             apply the schema migrations (--dry-run: check, apply nothing)
  cluster-share       get, set (--file) or delete a workspace's share of the shared machines (--tenant <ws>, operator only)
  fleet-tokens-reprice  price, once, the fleet token minutes stored before their model had a price
  message-tags-backfill  tag, once, the existing messages of a workspace with the issues they name (--undo takes it back)
  root-keygen         make a tenant root key pair (private key 0600, never printed)
  hub-tenant          create a tenant with its root public key
  hub-tenant-billing  set a tenant's billing status
  hub-invite          invite an email address into a tenant
  hub-provision-member  seat a member by email before sign-in (--password-stdin optional)
  hub-reset-password  replace a forgotten password from STDIN, sign the person out everywhere
  hub-clear-lockout   end a native sign-in lockout ("too many attempts") of one email
  hub-native-credential-restore  put a test account's sign-in rows back from a snapshot
  hub-invite-mail     send (or resend) an invite's mail
  version             print the version
`

func main() { os.Exit(run(os.Args[1:])) }

// helpRC prints usage for no verb (rc 1) or a help verb (rc 0); ok=false
// means args name a verb run() dispatches.
func helpRC(args []string) (int, bool) {
	if len(args) == 0 || args[0] == "help" || args[0] == "-h" || args[0] == "--help" {
		fmt.Fprint(os.Stderr, usage)
		if len(args) == 0 {
			return 1, true
		}
		return 0, true
	}
	return 0, false
}

func run(args []string) int {
	if rc, ok := helpRC(args); ok {
		return rc
	}
	cmd, rest := args[0], args[1:]

	if cmd == "version" {
		fmt.Println(version)
		return 0
	}
	switch cmd {
	case "key": // spec 136
		return cmdKey(rest)
	case "keyd": // spec 136
		return cmdKeyd(rest)
	case "key-exec": // spec 127 X2, spec 159 T5
		return cmdKeyExec(rest)
	case "key-helper": // spec 127 X2: claude's apiKeyHelper
		return cmdKeyHelper(rest)
	case "migrate":
		return cmdMigrate(rest)
	case "fleet-tokens-reprice": // SPL-2405
		return cmdFleetTokensReprice(rest)
	case "message-tags-backfill": // spec 212 row M2b
		return cmdMessageTagsBackfill(rest)
	case "serve":
		return cmdServe()
	case "hub-tenant":
		return cmdHubTenant(rest)
	case "hub-tenant-billing":
		return cmdHubTenantBilling(rest)
	case "hub-invite":
		return cmdHubInvite(rest)
	case "hub-provision-member":
		return cmdHubProvisionMember(rest)
	case "hub-reset-password":
		return cmdHubResetPassword(rest)
	case "hub-clear-lockout":
		return cmdHubClearLockout(rest)
	case "hub-native-credential-restore":
		return cmdHubNativeCredentialRestore(rest)
	case "hub-invite-mail":
		return cmdHubInviteMail(rest)
	case "root-keygen":
		return cmdRootKeygen(rest)
	case "mcp-gcp-alerts": // SPL-2887: no box config, the iac actions read the keys
		return cmdMCPGCPAlerts(rest)
	case "cluster-share": // spec 199 5.2: no box config, the operator's service account
		return cmdClusterShare(rest)
	case "watchdog": // SPL-8806: no box config, it reads the tick's files
		return cmdWatchdog(rest)
	}
	if (cmd == "agent-models" || cmd == "agent-split") && os.Getenv("SPOOL_HUB_URL") != "" && os.Getenv("SPOOL_BOX_ID") == "" {
		// Spec 184 row H2: a box with no box id is not in hub mode for this
		// report, so it is off (3) as in A1, not a config error (1).
		fmt.Fprintln(os.Stderr, "spool: "+cmd+": off, no box id ($SPOOL_BOX_ID is not set)")
		return 3
	}

	cfg, err := config.Load()
	if err != nil {
		return fail(err)
	}
	return runGatedBoxCmd(cfg, cmd, rest)
}

// quiesceFree are the box commands that only read the spool: they pass the
// desk quiesce gate. Every other one waits it out first (spec 069 8.4.1).
var quiesceFree = map[string]bool{"tail": true, "hub-tail": true, "get-file": true, "get-dir": true, "hub-get-file": true,
	"live-ack": true} // SPL-6517: writes no local file, and the hook that starts it must not wait

// runGatedBoxCmd runs a box command once its desk is out of the quiesce
// window; a writing command still quiesced after the wait exits 75.
func runGatedBoxCmd(cfg *config.Config, cmd string, rest []string) int {
	if !quiesceFree[cmd] {
		if err := quiesce.New(cfg.SpoolRoot, os.Stderr).Gate(); err != nil {
			fmt.Fprintln(os.Stderr, "spool: "+err.Error())
			return quiesce.ExitCode
		}
	}
	return runBoxCmd(cfg, cmd, rest)
}

// runBoxCmd runs a command that needs the box's config.
func runBoxCmd(cfg *config.Config, cmd string, rest []string) int {
	switch cmd {
	case "keygen", "pin", "join": // join: spec 073 4.4
		return cmdBoxKey(cfg, cmd, rest)
	case "lock": // spec 025 box-owner-lock.md, row B4
		return cmdLock(cfg, rest)
	case "send":
		return cmdSend(cfg, rest)
	case "recv":
		return cmdRecv(cfg, rest)
	case "put-file", "put-dir":
		return cmdPut(cfg, rest, cmd == "put-dir")
	case "get-file", "get-dir":
		return cmdGet(cfg, rest, cmd == "get-dir")
	case "tail":
		return cmdTail(cfg, rest)
	case "mcp":
		return cmdMCP(cfg, rest)
	case "hub-pin":
		return cmdHubPin(cfg, rest)
	case "hub-sync", "hub-run", "hub-queue": // hub-queue: SPL-2165
		return cmdHubBox(cfg, cmd)
	case "hub-tail":
		return cmdHubTail(cfg, rest)
	case "hub-rsp": // c-082
		return cmdHubRSP(cfg, rest)
	case "hub-get-file":
		return cmdHubGetFile(cfg, rest)
	case "topic-pdf": // spec 183 row P3
		return cmdTopicPDF(cfg, rest)
	case "issue", "flow", "topics", "note", "view":
		return runAgentHubCmd(cfg, cmd, rest)
	case "edit": // specs/032 §10
		return cmdEdit(cfg, rest)
	case "delete":
		return cmdDelete(cfg, rest)
	case "attach-rename": // SPL-1808
		return cmdAttachRename(cfg, rest)
	case "archive", "topic-pause": // CLE-77869; spec 179 3.2 layer B2
		return cmdTopicState(cfg, cmd, rest)
	case "live-ack": // spec 053 S1, SPL-6517
		return cmdLiveAck(cfg, rest)
	case "move":
		return cmdMove(cfg, rest)
	case "react": // CLE-77895
		return cmdReact(cfg, rest)
	case "lease": // CLE-77911
		return cmdLease(cfg, rest)
	case "evlog": // spec 162 10.4.4
		return cmdEvlog(cfg, rest)
	case "lane": // CLE-77920
		return cmdLane(cfg, rest)
	case "box-stats", "caps", "box-beat", "fleet-load", "fleet-tokens", "file-streams", "box-presence", "channel-pins",
		"fleet-workspaces", "fleet-enrol", // spec 158 4.3.1, row T8
		"agent-models", "agent-split", "agent-invites-drop", "auth-replica":
		return runFleetCmd(cfg, cmd, rest)
	case "lifecycle": // spec 063 sections 11 + 12
		return cmdLifecycle(cfg, rest)
	case "memory": // spec 102 12
		return cmdMemory(cfg, rest)
	case "ask": // CLE-77929
		return cmdAsk(cfg, rest)
	case "claim": // spec 068 4.1
		return cmdClaim(cfg, rest)
	case "doc-list", "doc-read", "doc-write", "doc-delete", "marketing-publish": // spec 075 T009, SPL-1855
		return cmdDoc(cfg, cmd, rest)
	case "doctree": // spec 113, the Qto doc API for agents
		return cmdDocTree(cfg, rest)
	case "layout": // specs/058 6
		return cmdLayout(cfg)
	default:
		fmt.Fprintf(os.Stderr, "unknown command %q\n", cmd)
		return 1
	}
}

// runFleetCmd runs the box and fleet capacity verbs, split from runBoxCmd
// to keep it under the clean-code cap.
func runFleetCmd(cfg *config.Config, cmd string, rest []string) int {
	switch cmd {
	case "box-stats": // rdb 0117
		return cmdBoxStats(cfg, rest)
	case "caps": // spec 147, rdb 0212
		return cmdCaps(cfg, rest)
	case "box-beat": // spec 102 10.2, rdb 0147
		return cmdBoxBeat(cfg, rest)
	case "fleet-load": // rdb 0118
		return cmdFleetLoad(cfg, rest)
	case "box-presence": // SPL-5318
		return cmdBoxPresence(cfg, rest)
	case "channel-pins": // spec 164 4.3
		return cmdChannelPins(cfg, rest)
	case "agent-invites-drop": // spec 061 3.6, SPL-6714
		return cmdAgentInvitesDrop(cfg, rest)
	case "auth-replica": // SPL-7854
		return cmdAuthReplica(cfg, rest)
	case "file-streams": // spec 160 3.3, rdb 0237
		return cmdFileStreams(cfg, rest)
	case "agent-models": // spec 184 row H2, rdb 0309
		return cmdAgentModels(cfg, rest)
	case "agent-split": // SPL-10431, spec 115 section 14
		return cmdAgentSplit(cfg, rest)
	case "fleet-workspaces": // spec 158 4.3.1, row T8
		return cmdFleetWorkspaces(cfg, rest)
	case "fleet-enrol": // spec 158 4.3.1, row T8
		return cmdFleetEnrol(cfg, rest)
	default: // fleet-tokens: spec 140 3.4, rdb 0199
		return cmdFleetTokens(cfg, rest)
	}
}

// cmdDoc runs the doc verbs (spec 075 T009) and marketing-publish (SPL-1855),
// the REST verbs on the box's upload token.
func cmdDoc(cfg *config.Config, cmd string, rest []string) int {
	switch cmd {
	case "marketing-publish":
		return cmdMarketingPublish(cfg, rest)
	case "doc-list":
		return cmdDocList(cfg, rest)
	case "doc-read":
		return cmdDocRead(cfg, rest)
	case "doc-write":
		return cmdDocWrite(cfg, rest)
	}
	return cmdDocDelete(cfg, rest)
}

// cmdBoxKey runs the verbs that make, pin or seat the box key.
func cmdBoxKey(cfg *config.Config, cmd string, rest []string) int {
	switch cmd {
	case "keygen":
		return cmdKeygen(cfg, rest)
	case "pin":
		return cmdPin(cfg, rest)
	}
	return cmdJoin(cfg, rest)
}

func cmdKeygen(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("keygen", flag.ContinueOnError)
	box := fs.String("box", cfg.BoxID, "box id (default $SPOOL_BOX_ID)")
	force := fs.Bool("force", false, "overwrite an existing key (without it an existing key is kept and its public key printed)")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if !msg.ValidBoxID(*box) {
		return fail(fmt.Errorf("--box or $SPOOL_BOX_ID must be a valid box id (e.g. box-a)"))
	}
	if err := cfg.CheckKeysDir(); err != nil {
		return fail(err)
	}
	// A box sealed by the owner lock (spec 025 box-owner-lock.md 4.6) keeps
	// its key only as box-<id>.key.enc: a clear key beside it would be a
	// second identity, so keygen refuses it, --force included.
	if lockkey.IsSealed(cfg.KeysDir, *box) {
		return fail(fmt.Errorf("box %s is sealed by the owner lock: its key is box-%s.key.enc; use spool lock reseal / rebind", *box, *box))
	}
	if !*force { // re-run safe (SPL-2710): an existing key is kept, its public half printed
		priv, err := sign.LoadPrivate(cfg.KeysDir, *box)
		if err == nil {
			fmt.Println(sign.PinForm(priv.Public().(ed25519.PublicKey))) // print the PUBLIC key only
			return 0
		}
		if !errors.Is(err, sign.ErrUnpinned) {
			return fail(fmt.Errorf("%w (use --force to replace it)", err))
		}
	}
	pub, err := sign.GenerateKey(cfg.KeysDir, *box, *force)
	if err != nil {
		return fail(err)
	}
	fmt.Println(pub) // print the PUBLIC key only
	return 0
}

func cmdPin(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("pin", flag.ContinueOnError)
	box := fs.String("box", "", "box id to pin")
	pub := fs.String("pubkey", "", "base64 box public key")
	force := fs.Bool("force", false, "replace an existing different pin")
	revoke := fs.Bool("revoke", false, "remove the local pin and DELETE /v1/pins when a root key is set")
	rootKey := fs.String("root-key", cfg.TenantRootKey, "tenant root private key (POST/DELETE /v1/pins): a file, the key text, or - for stdin; default $SPOOL_TENANT_ROOT_KEY")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if err := action.Pin(cfg, action.PinArgs{Box: *box, PubKey: *pub, RootKey: *rootKey, Force: *force, Revoke: *revoke}); err != nil {
		return fail(err)
	}
	return 0
}

type stringList []string

func (s *stringList) String() string { return fmt.Sprint(*s) }
func (s *stringList) Set(v string) error {
	*s = append(*s, v)
	return nil
}

func cmdSend(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("send", flag.ContinueOnError)
	from := fs.String("from", "", "sender agent id")
	to := fs.String("to", "", "recipient agent id")
	task := fs.String("task", "", "task id (uuid); minted if empty")
	kind := fs.String("kind", "", msg.KindList)
	body := fs.String("body", "", "message body")
	var fileIDs, fileRefs, dirBlobs, dirRefs, putFiles stringList
	fs.Var(&fileIDs, "file-id", "attach an existing blob by file_id (repeatable)")
	fs.Var(&fileRefs, "file-ref", "attach a file by on-box path reference (repeatable)")
	fs.Var(&dirBlobs, "dir-blob", "pack a dir into a blob and attach it (repeatable)")
	fs.Var(&dirRefs, "dir-ref", "attach a dir by on-box path reference (repeatable)")
	fs.Var(&putFiles, "put-file", "blob this file and attach it under its own name, e.g. shot.png (repeatable); --file-id names a blob by its hash")
	toBox := fs.String("to-box", "", "hub mode: recipient box id (needed when --to exists on several boxes)")
	answers := fs.String("answers", "", "hub mode: this post answers that msg_id (spec 068 4.2); never queued; exit 5 answered, 6 not_responsible")
	ifGen := fs.Int64("if-gen", 0, "with --answers: the responsible_gen the seat claimed the message on (spool claim --poll)")
	channel := fs.String("channel", "", "hub mode: post into this channel (a new topic every member reads, to ALL-0), like a human's post; the hub refuses it unless --from is a member")
	typedBy := fs.String("typed-by", "", "hub mode: the HUM-<n> who typed this line at --from's terminal; the hub refuses it (typed_by_not_bound) unless that human is bound as this box's operator")
	accept := fs.String("accept", "", "with --kind result: the msg_id of the result this line accepts (spec 130); the hub shows the line as `ready` in the Flow")
	recordOf := fs.String("record-of", "", "hub mode: send a record-only copy of the message with this msg_id, already delivered on this box (spec 058 section 7); the hub stores it and delivers it to no box")
	ref := fs.String("ref", "", "hub mode: the channel topic (task_id) this DM is about (spec 067); it rides the send frame as ref_task_id, kept only when --from may read the topic")
	replyTo := fs.String("reply-to", "", "hub mode: the msg_id this post replies to (spec 182 v0.19, silent discussion loops); it rides the send frame as reply_to")
	origin := fs.String("origin", "", "hub mode, with --channel: the discussion (topic uuid) or issue (key) this new topic starts from (spec 150 3.3.3); the topic takes its priority, kept only when --from may read it; or prio:1..prio:5, the priority itself")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if err := edgeIDs(cfg, map[string]*string{"from": from, "to": to}); err != nil {
		return fail(err)
	}
	ctx, stop := interruptible()
	defer stop()
	in := action.SendArgs{
		From: *from, To: *to, TaskID: *task, Kind: *kind, Body: *body,
		FileIDs: fileIDs, FileRefs: fileRefs, DirBlobs: dirBlobs, DirRefs: dirRefs,
		PutFiles: putFiles, ToBox: *toBox, TypedBy: *typedBy, Channel: *channel,
		Answers: *answers, IfGen: *ifGen, Ref: *ref, ReplyTo: *replyTo, Accepts: *accept, RecordOf: *recordOf,
		Origin: *origin,
	}
	out, err := action.SendCtx(ctx, cfg, in)
	if err != nil {
		return fail(err)
	}
	action.AuditSender(in, out)
	fmt.Println(action.JSON(out))
	return 0
}

func cmdRecv(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("recv", flag.ContinueOnError)
	as := fs.String("as", "", "receiving agent id")
	ack := fs.Bool("ack", false, "move returned messages to archive/")
	compact := fs.Bool("compact", false, "print `from kind task_id` + body per message, not JSON")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if err := edgeIDs(cfg, map[string]*string{"as": as}); err != nil {
		return fail(err)
	}
	msgs, err := action.Recv(cfg, *as, *ack)
	// Print the valid messages regardless (they were verified); [] when empty.
	if *compact {
		writeCompact(os.Stdout, msgs)
	} else if msgs != nil {
		fmt.Println(action.JSON(msgs))
	}
	if err != nil {
		return fail(err)
	}
	return 0
}

// writeCompact prints what a reader acts on (token/focus practice 09): a
// `from kind task_id` header, ` files=N` when there are attachments, then
// the body; a blank line separates messages. Nothing at all when empty.
func writeCompact(w io.Writer, msgs []*msg.Message) {
	for i, m := range msgs {
		if i > 0 {
			fmt.Fprintln(w)
		}
		fmt.Fprintf(w, "%s %s %s", m.From, m.Kind, m.TaskID)
		if n := len(m.Files); n > 0 {
			fmt.Fprintf(w, " files=%d", n)
		}
		fmt.Fprintf(w, "\n%s\n", strings.TrimRight(m.Body, "\n"))
	}
}

func cmdPut(cfg *config.Config, args []string, dir bool) int {
	if len(args) != 1 {
		return fail(fmt.Errorf("usage: put-%s <path>", pick(dir, "dir", "file")))
	}
	out, err := action.Put(cfg, args[0], dir)
	if err != nil {
		return fail(err)
	}
	fmt.Println(action.JSON(out))
	return 0
}

func cmdGet(cfg *config.Config, args []string, dir bool) int {
	if len(args) != 2 {
		return fail(fmt.Errorf("usage: get-%s <file_id> <dest>", pick(dir, "dir", "file")))
	}
	out, err := action.Get(cfg, args[0], args[1], dir)
	if err != nil {
		return fail(err)
	}
	fmt.Println(action.JSON(out))
	return 0
}

// cmdLayout prints the ids the hub-run roster scan sees, one per line
// (specs/058 6): the naming migration compares it before and after.
func cmdLayout(cfg *config.Config) int {
	ids, err := spool.ScanAgents(cfg.SpoolRoot)
	if err != nil {
		return fail(err)
	}
	for _, id := range ids {
		fmt.Println(id)
	}
	return 0
}

func cmdTail(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("tail", flag.ContinueOnError)
	task := fs.String("task", "", "task id to tail")
	link := fs.String("url", "", "a WUI discussion link (/t/<uuid>, /m/<id>, ?topic=<uuid>): read it from the hub through this box's desk (SPL-2112)")
	desks := fs.String("desks", os.Getenv("SPOOL_DESKS"), "with --url: this box's hub desk dir (<state>/<env>/desk); empty = this hub-mode spool is the one desk")
	deskBox := fs.String("desk-box", cfg.DeskBox, "with --url and --desks: the desk box (default $SPOOL_DESK_BOX)")
	asJSON := fs.Bool("json", false, "emit raw v1 NDJSON")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *link != "" {
		if *task != "" {
			return fail(fmt.Errorf("--url and --task name the topic twice: give one"))
		}
		ctx, stop := interruptible()
		defer stop()
		out, err := action.ReadLink(ctx, action.Desks{Dir: *desks, Box: *deskBox, Base: cfg}, "", *link, *asJSON)
		if err != nil {
			return fail(err)
		}
		fmt.Print(out)
		return 0
	}
	out, err := action.Tail(cfg, "", *task, *asJSON)
	if err != nil {
		return fail(err)
	}
	fmt.Print(out)
	return 0
}

// cmdMCP serves the verbs as MCP tools over stdio until stdin closes or the
// process is signalled. One server per agent session, never per tmux window.
func cmdMCP(cfg *config.Config, args []string) int {
	fs := flag.NewFlagSet("mcp", flag.ContinueOnError)
	as := fs.String("as", os.Getenv("SPOOL_MCP_AS"), "the one agent id this server acts for")
	desks := fs.String("desks", "", "this box's hub desk dir (<state>/<env>/desk): spool_read_link and spool_reply follow a link into its workspace's desk (SPL-2112)")
	deskBox := fs.String("desk-box", cfg.DeskBox, "the desk box under --desks (default $SPOOL_DESK_BOX)")
	seatCmd := fs.String("seat-cmd", "", "the command that seats an agent on a workspace's desk, run with <tenant> <agent> appended (spool-mcp.sh --seat); empty = spool_reply seats nobody")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *desks != "" && !msg.ValidBoxID(*deskBox) {
		fmt.Fprintf(os.Stderr, "spool: mcp --desks needs a desk box (--desk-box or $SPOOL_DESK_BOX), got %q\n", *deskBox)
		return 1
	}
	if *as != "" && !msg.ValidID(*as) {
		fmt.Fprintf(os.Stderr, "spool: mcp --as %q is not an agent id\n", *as)
		return 1
	}
	ctx, stop := interruptible()
	defer stop()
	if err := mcp.Run(ctx, cfg, version, mcp.Options{Seat: *as, Desks: *desks, DeskBox: *deskBox, SeatCmd: strings.Fields(*seatCmd)}); err != nil && ctx.Err() == nil {
		return fail(err)
	}
	return 0
}

func pick(b bool, yes, no string) string {
	if b {
		return yes
	}
	return no
}

// runAgentHubCmd runs a verb an agent sends the hub for itself over a one-shot
// session: issue (specs/039 FR-008), flow (spec 130 section 5), topics (t1
// 1457bb6f), note (spec 155 2.11), view (spec 209 section 8).
func runAgentHubCmd(cfg *config.Config, cmd string, rest []string) int {
	switch cmd {
	case "issue":
		return cmdIssue(cfg, rest)
	case "flow":
		return cmdFlow(cfg, rest)
	case "topics":
		return cmdTopics(cfg, rest)
	case "view":
		return cmdView(cfg, rest)
	}
	return cmdNote(cfg, rest)
}

// fail prints err and returns the mapped exit code (78 for verify/refuse).
func fail(err error) int {
	fmt.Fprintln(os.Stderr, "spool: "+err.Error())
	return action.ExitCode(err)
}

// cmdMigrate applies the hub DDL (csi-spl-rdb/src/sql/postgres/spool-hub) to
// the database in filename order; a re-run is a no-op (spec 003 T001b).
// --dry-run (SPL-2166) checks the pins and the pending files, applies nothing.
func cmdMigrate(args []string) int {
	fs := flag.NewFlagSet("migrate", flag.ContinueOnError)
	dsn := fs.String("db", os.Getenv("SPOOL_HUB_DB_DSN"), "postgres DSN (default $SPOOL_HUB_DB_DSN)")
	dir := fs.String("sql-dir", os.Getenv("SPOOL_HUB_MIGRATIONS_DIR"), "DDL dir (default $SPOOL_HUB_MIGRATIONS_DIR)")
	dryRun := fs.Bool("dry-run", false, "verify pins, run pending files in a rolled-back transaction, apply nothing")
	if err := fs.Parse(args); err != nil {
		return 1
	}
	if *dsn == "" || *dir == "" {
		return fail(fmt.Errorf("--db / $SPOOL_HUB_DB_DSN and --sql-dir / $SPOOL_HUB_MIGRATIONS_DIR are required"))
	}
	ctx, stop := interruptible()
	defer stop()
	pg, err := store.OpenPostgres(ctx, *dsn)
	if err != nil {
		return fail(err)
	}
	defer pg.Close()
	if *dryRun {
		return migrateDryRun(ctx, pg, *dir)
	}
	res, err := store.Migrate(ctx, pg.Pool(), *dir)
	for _, a := range res {
		if a.Skipped {
			fmt.Println("skipped " + a.File + " (already applied)")
		} else {
			fmt.Println("applied " + a.File)
		}
	}
	if err != nil {
		return fail(err)
	}
	return 0
}

// migrateDryRun prints one line per file and a verdict; nothing is applied.
func migrateDryRun(ctx context.Context, pg *store.Postgres, dir string) int {
	res, err := store.Migrate(ctx, pg.Pool(), dir, store.DryRun)
	n := 0
	for _, a := range res {
		if a.Skipped {
			fmt.Println("ok      " + a.File + " (applied, sha256 pin matches)")
		} else {
			n++
			fmt.Println("pending " + a.File + " sha256 " + a.SHA256)
		}
	}
	if err != nil {
		return fail(err)
	}
	fmt.Printf("dry run: %d pending, all applied cleanly in a rolled-back transaction; nothing applied\n", n)
	return 0
}

// interruptible is a subcommand's root context: cancelled on Ctrl-C or SIGTERM.
func interruptible() (context.Context, context.CancelFunc) {
	return signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
}
