#!/usr/bin/env bash
# spool-send.sh — deliver one message to a peer agent through the spool, then
# show it in the peer's tmux pane.
#
# The spool-native replacement for a box engine's inbox-send.sh:
#
#   inbox-send.sh (reference)               spool-send.sh (this)
#   ---------------------------------       -----------------------------------
#   writes <ts>--<from>--<slug>.md with     `spool send` writes ONE v:1 JSON
#   YAML frontmatter into the peer inbox    object into $SPOOL_ROOT/<to>/inbox/
#                                           and a copy in <from>/outbox/
#   free markdown body                      `body` string; kind one of
#                                           SPOOL_KINDS; task_id topics it
#   tmux poke = doorbell                    the line CARRIES the message
#                                           (specs/028, contracts/poke-line.md)
#                                           and the sender's own notice STRIP
#                                           gains an outbound record, so the
#                                           column reads as a conversation
#
# Across machines (specs/058 N1): --to that is NOT an agent of this machine's
# $SPOOL_ROOT (no dir, no registry.tsv row) is relayed through the hub by THIS
# machine's desk sidecar (scripts/spool-fleet-relay.sh); the hub roster names
# the box that holds it, and that machine's sidecar writes it into the agent's
# inbox there and rings its pane. delivery is then the hub's (sent|queued|
# pending), never "local", and no orphan inbox is made here; the sender's
# outbox still gets its copy, named --relayed-<id8> (SPL-4430). An id the hub
# cannot place either is refused, exit 13, nothing written.
# `--to <ID>@<box>` names the machine: this machine's own desk box sends
# locally, any other box is relayed with that to_box (the role ids 001-003
# exist on every machine, so a bare id can be ambiguous on the hub). The box
# must be where <ID> is live: when the fleet lane map has <ID> live on another
# box and not on that one, the send is refused, exit 8 (SPL-6270,
# lib/spool-send-box-guard.inc.sh).
# --tenant <workspace> names the workspace of this send (SPL-7304). Without it:
# the workspace of the desk whose spool root SPOOL_ROOT is (.../desk/<workspace>/
# <box>/spool), else the box config's, as ever (send_own_tenant). Another
# workspace than the sender's own is reached only by name, only through the hub
# and only when the sender has a seat on this box's desk there; the fleet's
# lease, lane map and ask book do not apply to it.
# `--to orchestrator` is whoever holds the fleet lease's orch role
# (lib/spool-fleet.inc.sh), not a fixed id on this machine.
# A bare role id (c-001, c-002, c-003, any vendor letter) sent by a sender
# that is not a role seat is its role's CURRENT holder, any box: 001 the orch
# lease, 002 / 003 the dispatch lease (send_role_route, SPL-8894).
#
# Peers (spec 068 4.1, lane L4), behind a switch that is OFF until this
# machine has a seat: with a seat line in $SPOOL_ROOT/peer/seats (L3's gate,
# written by L7; SPOOL_TO_PEERS=1|0 forces it) `--to orchestrator` (and
# `--to peers`) is ONE message to the peers: handed to the hub as
# `to: peers`, where exactly one seat claims it (`spool claim --poll`). Hub
# or desk unreachable: it is written once into $SPOOL_ROOT/peers/inbox/,
# where the seats of this machine take it by the local lock (L3). No pane is
# rung: the seats' poll loop rings its own. Without a seat nothing changes.
#
# The FILE is the source of truth; the pane line is the second leg (trust-modes
# §2: local mode = file + poll). Every non-zero exit below 10 therefore still
# means the message WAS delivered — only the pane was left alone. Local mode is
# unsigned: the written object carries no `sig`.
#
# Asks (CLE-77929, SPEC-spool-fleet-roles.md 4.3): a blocker or task sent to
# the orchestrator (--to orchestrator, or the orchestrator's id) is ALSO an
# ask: it is journaled under $SPOOL_ROOT/asks/<msg id>.json before this
# script returns and pushed to the hub (rdb 0097) in the background, so it
# stays OPEN until the acting orchestrator - or its successor on any machine -
# acks and closes it. Fire and forget: the sender never has to re-send.
# --ask <blocker|task|escalation> makes any send an ask; --no-ask (or
# SPOOL_ASKS=0) makes none; --ask-deadline <RFC 3339 UTC> sets when it is due.
#
# Acceptance (spec 130 section 4): `--kind result --accept <msg_id>` accepts
# that result. The line carries the v:1 key `accepts`, from which the hub
# shows it as `ready` in the Flow. A line the hub never stores fires nothing,
# so a same-machine acceptance goes through the hub too, to this machine's
# own desk box, whose sidecar delivers it here (once, rung by the sidecar).
# No hub leg (no desk, an old binary): it is delivered locally, as any send,
# with a WARN that the Flow shows no `ready` for it.
#
# Usage:
#   spool-send.sh --from <ID> --to <ID|ID@box|orchestrator|peers> --kind <SPOOL_KINDS>
#                 [--task <uuid>] (--body <text> | --body-file <path>)
#                 [--file-ref <path>]... [--file-id <id>]... [--no-poke]
#                 [--ask <kind> | --no-ask] [--ask-deadline <ts>]
#                 [--accept <msg_id>]    (--kind result only, spec 130)
#                 [--tenant <workspace>] (default: the sender's own)
#   spool-send.sh --poke-only --to <ID> [--from <ID>]   # ring, send nothing
#
# stdout: spool's JSON result {delivery, msg_id, task_id, ts}, then one
# `poke:` status line.
#
# Exit codes:
#   0   delivered and shown in the pane (or --no-poke)
#   5   delivered; no live window carries <to> — it reads its inbox on its own
#       (a relay to another machine exits 0: that machine rings the pane)
#   6   delivered; REFUSED to poke: the pane holds unsent typed text; the line
#       is queued, the retry daemon rings once the box is empty (SPL-9410)
#   7   delivered; the pane runs only bare shells (the agent has exited)
#   2   usage error (nothing sent), also an empty or whitespace-only body
#       (--body "" or an empty --body-file; a missing --body-file is an error)
#   3   refused (nothing sent): --kind task to a lane of this machine that
#       already owns another topic (its brief's Task: / Topic: /
#       Discussion:, else its first non-role task's task_id since spawn;
#       a role task such as dispatch-lease is never a topic, SPL-8605);
#       spawn a new lane. SPOOL_SECOND_TOPIC_OK=1 overrides, logged to
#       $SPOOL_ROOT/second-topic.log. Role seats (001-003, lease.conf) take
#       any topic. A body over 1200 chars only WARNs on stderr: send a path.
#       Also refused: --task <uuid> of an OWNER topic (scripts/spool-topic-
#       kind.sh: a HUM-* or channel post on the hub) to a non-human --to;
#       agents talk about it on --task dispatch-<first 8 hex>. No answer
#       from the hub: WARN and send (fail open).
#       Also refused: an agent's free-text go-ask to a human (--to HUM-*),
#       e.g. "Shall I proceed?" (lib/go-ask-guard.inc.sh, SPL-2280): just do
#       the step, or ask with a ```poll form, or name the owner gate.
#       SPOOL_GO_ASK_OK=1 sends it anyway, with a WARN.
#       Also refused: a --kind task body with a `Repo:` line whose owner-
#       order ledger refuses (unreadable, malformed; spec 168 B2). When it
#       answers, the owner's orders on the body's paths are appended to the
#       body word for word (lib/owner-orders.inc.sh) before it is sent.
#   8   refused (nothing written, no poke): --to <ID>@<box> names a box
#       where the fleet lane map does not have <ID> live, while it has <ID>
#       live on another box; the ERROR names that box and the right --to
#       (SPL-6270). A role seat (001-003), a bare id and an id the map does
#       not know are sent as before; a map that cannot be read WARNs and sends.
#   9   refused (nothing written, no poke): SPOOL_ROOT is a workspace desk's
#       spool root (.../desk/<tenant>/<box>/spool) and --from is not one of
#       its seats (a role seat, or the id a desk alias links to), SPL-3959.
#   10  refused (nothing written, no poke): --from is not the caller's own
#       proven id: another agent's, a seat's from another seat, or a caller
#       that proves none (SPL-3654, SPL-7850, send_from_guard below); or
#       the caller is a watcher seat and this is not a --kind note --to
#       orchestrator from its own id (spec 165,
#       send_watcher_guard below). `10 + 0` never comes from the line below.
#   10+ `spool send` failed: 10 + its exit code (nothing delivered); 13 = <to>
#       is on neither this machine nor any box the hub knows (or no fleet desk)
set -uo pipefail
# The poke ledger's send_ms (spec 053 section 8): when this script started, in us.
SPOOL_SEND_T0="${EPOCHREALTIME//[!0-9]/}"

_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
# shellcheck source=../lib/spool-notify.inc.sh
. "$_here/../lib/spool-notify.inc.sh"
# shellcheck source=../lib/spool-poke-queue.inc.sh
. "$_here/../lib/spool-poke-queue.inc.sh"
# shellcheck source=../lib/spool-fleet.inc.sh
. "$_here/../lib/spool-fleet.inc.sh"
# shellcheck source=../lib/spool-asks.inc.sh
. "$_here/../lib/spool-asks.inc.sh"
# shellcheck source=../lib/go-ask-guard.inc.sh
. "$_here/../lib/go-ask-guard.inc.sh"
# shellcheck source=../lib/spool-caller.inc.sh
. "$_here/../lib/spool-caller.inc.sh"
# shellcheck source=../lib/spool-send-box-guard.inc.sh
. "$_here/../lib/spool-send-box-guard.inc.sh"
# shellcheck source=../lib/spool-topic-kind-index.inc.sh
. "$_here/../lib/spool-topic-kind-index.inc.sh"
spool_env_resolve

usage() {
  sed -n '/^# Usage:/,/^# stdout:/p' "${BASH_SOURCE[0]}" | sed "s/^# \{0,1\}//; s/<SPOOL_KINDS>/${SPOOL_KINDS}/" >&2
  exit 2
}

SEND_BODY_WARN=1200

# ---- --from is the caller's own proven id (SPL-3654, SPL-7850) --------------
# m-857 sent itself ACCEPTED "from" c-296 and c-001 (2026-10-12): --from was
# never checked against the caller. SPL-3654 then refused a lane sending as a
# role seat, but trusted a chain with no agent in it and let any seat send as
# any seat, so seat 2, a detached process or a cron-less shell still sent as
# seat 1 (g-538, spec 206 section 5 point 6), and review-go's
# `review-verified:` notes trust seat 1 (R06). All agents share one uid, so
# the caller is read from its process chain (lib/spool-caller.inc.sh,
# send_caller_proof; the why of the walk: send_caller_env_id):
#   - an agent: its chain reaches its own tmux pane; the id is that window's,
#     whatever the environ says (a lane exports any SPOOL_AGENT_ID it likes).
#     TMUX_PANE is no proof (empty in a seat's Bash tool, dropped by `sudo -u
#     <user> env`): the pane is found from the chain.
#   - the box GC: the window gc@<box>; it sends as role seat 1 (do_spl_gc's
#     GC_FROM default) and only as that.
#   - a box job: no pane in the chain, and its own process is in the cron
#     unit's cgroup (no systemd: a cron parent). It may send as any id: the
#     crons send as seat 1 and as the lane they write to.
#   - anything else proves nothing and sends nothing: a process detached from
#     its agent, an env it set, a tmux window that names no agent.
# A seat's action that defaults to seat 1 (ASK_BY, spl_role_seat 1) is
# refused from seats 2 and 3: pass the seat's own id (ASK_BY=<id>@<box>, or
# SPOOL_AGENT_ID through `sudo -u <user> env`).
# Not closed, under one uid with sudo: a raw JSON write into an inbox, `spool
# send` called directly, a process started in a new tmux window named for
# another agent, a job added to cron. do_spl_sender_audit reports the agent
# sends it can judge; this closes the spool-send path.
# Judged: a send into the fleet root (/var/spool-hub, however spelled: no
# env names it, SPOOL_LIVE_ROOT included) or a desk's, always on the REAL
# /proc: SPOOL_TEST=1 relaxes nothing there (R7 W2: SPOOL_TEST=1 with
# SPOOL_LIVE_ROOT pointed away let a send into /var/spool-hub through with
# an empty proof). A private root (a test's sandbox) is read by nobody, so a
# forged --from there forges nothing: not judged, except under SPOOL_TEST=1
# with SPOOL_FROM_GUARD_PROC set, where the chain is read from that fake
# /proc starting at SPOOL_FROM_GUARD_PID (this file's test). One desk root is
# private too: under SPOOL_TEST=1, a desk inside a test's own mktemp dir,
# <TMPDIR>/tmp.XXXXXXXXXX/... (spool-send-desk-root.tst.sh): a real desk lives
# at <home>/.local/share/<app>/cloud/<env>/desk/... and has no such part,
# whatever TMPDIR says, and the fleet root is never desk-shaped.
send_sandbox_desk() {
  [ "${SPOOL_TEST:-}" = 1 ] && send_desk_root || return 1
  local r t
  r="$(realpath -m -- "$SPOOL_ROOT" 2>/dev/null)" && t="$(realpath -m -- "${TMPDIR:-/tmp}" 2>/dev/null)" || return 1
  [[ "$r" =~ ^"${t%/}"/tmp\.[A-Za-z0-9]{10}/ ]]
}
send_fleet_root() {
  send_desk_root && ! send_sandbox_desk && return 0
  [ "$(realpath -m -- "$SPOOL_ROOT" 2>/dev/null)" = "$(realpath -m -- /var/spool-hub)" ]
}
# Prints "real" or "seam" for a judged root; 1 when not judged.
send_from_judged_root() {
  if send_fleet_root; then echo real
  elif [ "${SPOOL_TEST:-}" = 1 ] && [ -n "${SPOOL_FROM_GUARD_PROC:-}" ]; then echo seam
  else return 1
  fi
}

# 0 = FROM may send. 1 = refused: one line on stderr. An empty proof refuses.
send_from_guard() {  # FROM
  local from="${1%%@*}" id="" how="" gc mode
  mode="$(send_from_judged_root)" || return 0
  read -r id how < <(send_caller_proof "$mode")
  case "$id" in
    job) return 0 ;;
    "") echo "ERROR: --from ${from}: the caller's process chain could not be read, so it proves no id (SPL-7850). Nothing was sent." >&2
        return 1 ;;
    gc) gc="$(spl_role_seat 1)"
        [ "$from" = "$gc" ] && return 0
        echo "ERROR: --from ${from}: the caller is the box GC (by its window gc@<box>), which sends only as role seat 1, ${gc} (SPL-7850). Nothing was sent." >&2
        return 1 ;;
    -) echo "ERROR: --from ${from}: this caller proves no agent id (${how}): an agent sends from its own window's process chain, a box job from cron (SPL-7850). Nothing was sent." >&2
       return 1 ;;
  esac
  [ "$id" = "$from" ] && return 0
  echo "ERROR: --from ${from} is not this caller's own id: this caller is ${id} (by its ${how}); a sender sends only as itself, seats included (SPL-3654, SPL-7850). Send --from ${id}. Nothing was sent." >&2
  return 1
}

# ---- a watcher sends one thing only (spec 165 3.3 (4), SPL-4344) ----------
# A caller with a watcher in its process chain (spl_watcher_why: the chain's
# uid, environ or pane, never --from) may send only --kind note to
# orchestrator, as its own id; a uid-only match may send as any watcher id
# (a marker). Anything else, a poke included, is refused, nothing written.
send_watcher_guard() {  # FROM TO KIND POKE_ONLY
  local who="" how="" from="${1%%@*}"
  read -r who how < <(spl_watcher_why)
  [ -n "$who" ] || return 0
  if [ "$4" -eq 0 ] && [ "$3" = note ] && [ "$2" = orchestrator ]; then
    [ "$from" = "$who" ] && return 0
    [ "$how" = uid ] && [[ $'\n'"$(spl_watcher_markers)" == *$'\n'"$from "* ]] && return 0
  fi
  echo "ERROR: the caller is watcher ${who} (by its ${how}): a watcher sends only --kind note --to orchestrator --from its own id, got --from ${1:-none} --to ${2:-none} --kind ${3:-none} (spec 165 3.3, SPL-4344). Nothing was sent." >&2
  return 1
}

# ---- a lane sends on the fleet root, never on a desk's (SPL-3959) -----------
# c-189's result 8458b482 (2026-10-27) was written into a workspace desk's
# spool root, <cloud>/<env>/desk/<tenant>/<box>/spool: the lane it was for
# reads the fleet root, so nothing read it and it reached nobody. A desk root
# is its own seats' only: the role seats (001-003) and the ids a desk alias in
# it links to (RSP-01 -> c-684). Any other --from is refused there; a DM to a
# human (--to HUM-*) goes to the hub, its reader, and is not. The root
# is matched resolved: a symlink, //, /. or /.. spelling of a desk root is one.
send_desk_root() {
  local r
  r="$(realpath -m -- "$SPOOL_ROOT" 2>/dev/null)" || r="$SPOOL_ROOT"
  [[ "${r%/}" =~ /desk/[^/]+/[^/]+/spool$ ]]
}
send_desk_seat() {  # ID
  local id="${1%%@*}" l
  spl_is_role_seat "$id" && return 0
  for l in "${SPOOL_ROOT%/}"/*; do
    [ -L "$l" ] && ! [[ "${l##*/}" =~ ^${SPOOL_AGENT_ID_NEW_RX}$ ]] && [ "$(readlink "$l")" = "$id" ] && return 0
  done
  return 1
}
# 0 = FROM may send on this SPOOL_ROOT. 1 = refused: one line on stderr.
send_desk_root_guard() {  # FROM TO
  [[ "${2:-}" =~ ^HUM- ]] && return 0
  send_desk_root || return 0
  send_desk_seat "$1" && return 0
  echo "ERROR: --from ${1} is not a seat of the desk whose spool root SPOOL_ROOT names (${SPOOL_ROOT}): nothing reads a lane's inbox there, so the message would reach nobody (SPL-3959). Send with SPOOL_ROOT=/var/spool-hub, the fleet root. Nothing was sent." >&2
  return 1
}

# The topics a live lane of this machine owns, one per line (SPL-8605). First
# its spawn record, $SPOOL_ROOT/<ID>/lifetime/brief.md (spawn_record_brief):
# its `Task:` id and the uuid of its `Topic:` / `Discussion:` line. SPAWN_LANE_
# TOPIC is recorded nowhere else, and the brief names it there. A brief older
# than the registry row (by more than SEND_LANE_BRIEF_SLACK s, 600) is a former
# lane's of the same id and does not count. Only a lane with no such brief
# falls back to the task_id of the first task it received since its registry
# row (a reused id starts clean), and a task on a role task never sets it:
# c-070@sat's first task came on dispatch-lease, so its own GO on its spawn
# topic was refused (c-001@sat b4ed178b, 2026-12-19).
# Read from the lane's own files, not from the hub lane map: that is a ~15 s
# signed hub call per send, and its topic column was empty in 186 of 186 live
# rows on 2026-10-03. Prints nothing for a role seat, an id with no registry
# row, or a lane that has no brief and no task yet.
SEND_ROLE_TASK_RX='^(dispatch-lease|review-go|(dispatch-rotate|lane-rotate|done-claim|gc)-[A-Za-z0-9._:-]+)$'
SEND_UUID_RX='[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
send_lane_topic() {  # ID
  local id="$1" since s_ep b t
  send_role_seat "$id" && return 0
  since="$(awk -F'\t' -v id="$id" '$1 == id { s = $5 } END { print s }' "$SPOOL_ROOT/registry.tsv" 2>/dev/null)"
  [[ "$since" =~ ^([0-9]{4})([0-9]{2})([0-9]{2})T([0-9]{2})([0-9]{2})([0-9]{2})Z$ ]] || return 0
  since="${BASH_REMATCH[1]}-${BASH_REMATCH[2]}-${BASH_REMATCH[3]}T${BASH_REMATCH[4]}:${BASH_REMATCH[5]}:${BASH_REMATCH[6]}Z"
  b="$SPOOL_ROOT/$id/lifetime/brief.md"
  s_ep="$(date -u -d "$since" +%s 2>/dev/null)" || s_ep=""
  if [ -n "$s_ep" ] && [ -r "$b" ] && [ "$(stat -c %Y "$b" 2>/dev/null || echo 0)" -ge $(( s_ep - ${SEND_LANE_BRIEF_SLACK:-600} )) ]; then
    t="$(send_brief_topics "$b")"
    [ -n "$t" ] && { printf '%s\n' "$t"; return 0; }
  fi
  find "$SPOOL_ROOT/$id/inbox" "$SPOOL_ROOT/$id/archive" -maxdepth 1 -name '*.json' -print0 2>/dev/null |
    xargs -0r jq -r --arg s "$since" 'select(.kind == "task" and .ts >= $s and (.task_id // "") != "") | "\(.ts)\t\(.task_id)"' 2>/dev/null |
    sort | cut -f2 | grep -vE "$SEND_ROLE_TASK_RX" | sed -n 1p
}
# The `Task:` id and the `Topic:` / `Discussion:` uuids a brief names, at the
# start of a line (backticks and a trailing note allowed), one per line.
send_brief_topics() {  # FILE
  sed -nE 's/^(Task|Topic|Discussion):[[:space:]]*`?([A-Za-z0-9._:-]+)`?([[:space:]].*)?$/\1 \2/p' "$1" 2>/dev/null |
    while read -r k v; do
      case "$k" in
        Task) [[ "$v" =~ $SEND_ROLE_TASK_RX ]] || echo "$v" ;;
        *) [[ "$v" =~ ^${SEND_UUID_RX}$ ]] && echo "$v" ;;
      esac
    done | awk '!seen[$0]++'
}
# 0 = TASK is one of the lane's topics (LIST, one per line), a role task, or
# dispatch-<first 8 hex of one of its topic uuids>[-<name>]: agents talk about
# an owner topic on that name (spool-send's owner-topic rule), the same topic.
send_lane_topic_has() {  # LIST TASK
  local t task="$2"
  [ -n "$task" ] || return 1
  [[ "$task" =~ $SEND_ROLE_TASK_RX ]] && return 0
  while IFS= read -r t; do
    [ "$t" = "$task" ] && return 0
    [[ "$t" =~ ^${SEND_UUID_RX}$ ]] && [[ "$task" =~ ^dispatch-${t:0:8}(-[A-Za-z0-9._:-]+)?$ ]] && return 0
  done <<<"$1"
  return 1
}

# "owner" or "agent" for a topic uuid (scripts/spool-topic-kind.sh, run as the
# desk user: the desk tree is its own, spec 069 8.3); non-zero when the hub
# cannot tell.
# SPOOL_OWNER_TOPIC_CMD replaces the lookup; under SPOOL_TEST=1 without it
# there is no lookup (no hub): 100, silently.
# The answer comes from the local index first (lib/spool-topic-kind-index.inc.sh,
# SPL-6512): the probe runs on the send path only for a topic the index does
# not hold, or holds as an agent one last asked over a day ago (SPL-9755); a
# younger stale agent entry is re-probed by a detached refresh.
send_topic_kind() {  # TASK
  local e k rc age old=""
  if [ -z "${SPOOL_OWNER_TOPIC_CMD:-}" ] && [ "${SPOOL_TEST:-}" = 1 ]; then return 100; fi
  topic_kind_index_on || { _send_topic_probe "$1"; return; }
  if e="$(topic_kind_index_get "$1")"; then
    k="${e%% *}"; age=$(( $(date +%s) - ${e##* } ))
    # a legacy line (epoch 0) has no known age: the detached refresh, as before
    if [ "$k" != agent ] || [ "${e##* }" -eq 0 ] || [ "$age" -lt "$_TOPIC_KIND_DAY" ]; then
      [ "$k" = agent ] && [ "$age" -ge "$(_topic_kind_ttl)" ] &&
        topic_kind_index_refresh_bg _send_topic_probe "$1"
      echo "$k"; return 0
    fi
    old="$k"
  fi
  k="$(_send_topic_probe "$1")" || {
    rc=$?
    [ -z "$k" ] && [ -n "$old" ] && { echo "$old"; return 0; }
    [ "$k" = unknown ] && topic_kind_index_del "$1" 2>/dev/null
    [ -n "$k" ] && echo "$k"
    return "$rc"
  }
  if [ "$k" != owner ] && [ "$k" != agent ]; then
    [ -n "$k" ] && echo "$k"
    return 3
  fi
  topic_kind_index_put "$1" "$k" 2>/dev/null
  topic_kind_index_refresh_bg _send_topic_probe
  echo "$k"
}

# One probe, within SPOOL_TOPIC_KIND_PROBE_TIMEOUT s (default: the probe's
# own per-desk SPOOL_TOPIC_KIND_TIMEOUT, 12, plus 3): a probe that hangs past
# its own bound (a sudo hop, a desk lookup) exits 124 and the send goes with
# the WARN line, as for any hub that cannot tell (SPL-7018). Across the sudo
# hop the bound runs INSIDE it too: the outer timeout cannot signal the desk
# user's processes (EPERM) and sudo passes TERM to the probe's bash only, so a
# probe child holding stdout kept the caller's $() open (c-553, n=1: 20,048 ms
# on a 2 s bound; 2,054 ms with the inner timeout). The outer one, 2 s longer,
# still bounds a sudo that never starts the probe.
_send_topic_probe() {  # TASK
  local lim="${SPOOL_TOPIC_KIND_PROBE_TIMEOUT:-}" t="${SPOOL_TOPIC_KIND_TIMEOUT:-12}"
  [[ "$t" =~ ^[0-9]+$ ]] || t=12
  [[ "$lim" =~ ^[1-9][0-9]*$ ]] || lim=$(( t + 3 ))
  if [ -n "${SPOOL_OWNER_TOPIC_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    timeout -k 2 "$lim" $SPOOL_OWNER_TOPIC_CMD "$1"; return
  fi
  local probe="$_here/spool-topic-kind.sh" du
  du="$(spool_desk_user)"
  if [ "$(id -un)" = "$du" ]; then
    timeout -k 2 "$lim" bash "$probe" --spool-root "$SPOOL_ROOT" "$1"
  else
    timeout -k 2 $(( lim + 2 )) sudo -n -u "$du" -- \
      timeout -k 2 "$lim" bash "$probe" --spool-root "$SPOOL_ROOT" "$1"
  fi
}

# The hub-down leg of a peers send: ONE v:1 object in <root>/peers/inbox (the
# seats' local lock reads it) and the sender's outbox copy; prints spool's
# result shape with delivery "peers-local". Its msg_id is PEERS_MSGID, the id
# the hub leg was handed (spec 101 D14), so a hub that committed the message
# and lost its reply holds the SAME id: `claim --adopt` inserts if absent, one
# row. A fresh id here made two rows, two owners (101 r2 3.5).
send_peers_local() {
  local id task ts f
  id="${PEERS_MSGID:-$(cat /proc/sys/kernel/random/uuid)}"; task="${TASK:-$(cat /proc/sys/kernel/random/uuid)}"
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  f="$(date -u +%Y%m%dT%H%M%SZ)--${FROM}--${id:0:8}.json"
  mkdir -p "$SPOOL_ROOT/peers/inbox" "$SPOOL_ROOT/$FROM/outbox" || return 1
  jq -n -c --arg id "$id" --arg t "$task" --arg ts "$ts" --arg f "$FROM" --arg k "$KIND" --arg b "$BODY" \
    '{v: 1, msg_id: $id, task_id: $t, ts: $ts, from: $f, to: "peers", kind: $k, body: $b, files: []}' \
    >"$SPOOL_ROOT/peers/inbox/.$f.tmp" || return 1
  cp "$SPOOL_ROOT/peers/inbox/.$f.tmp" "$SPOOL_ROOT/$FROM/outbox/$f" 2>/dev/null || true
  mv -f "$SPOOL_ROOT/peers/inbox/.$f.tmp" "$SPOOL_ROOT/peers/inbox/$f" || return 1
  printf '{"delivery":"peers-local","msg_id":"%s","task_id":"%s","ts":"%s"}\n' "$id" "$task" "$ts"
}

# SPL-4430: the sender's outbox copy of a send relayed to another machine. The
# relay writes the peer's inbox over there only, so every reader that takes
# the outbox as "sent" (GC, done-claim) missed the post. ONE v:1 object with
# the msg_id / task_id / ts the relay returned (OUT, its JSON); `to` is
# <id>@<box> when --to named the box, else the bare id (the hub placed it).
# The "relayed" marker is in the file name, not a key: msg.Parse refuses an
# unknown key, so `spool tail` would drop the copy. A failed copy WARNs only.
# Every hub leg calls it after its send succeeded: the cross-box relay, the
# peers hub leg and the accept-via-hub leg (SPL-4565); an acceptance keeps its
# accepts key. A msg_id that is no uuid names no file: WARN, nothing written.
send_relay_outbox() {  # OUT
  local id task ts to d f uuid='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  id="$(printf '%s' "$1" | sed -n 's/.*"msg_id" *: *"\([^"]*\)".*/\1/p')"
  task="$(printf '%s' "$1" | sed -n 's/.*"task_id" *: *"\([^"]*\)".*/\1/p')"
  ts="$(printf '%s' "$1" | sed -n 's/.*"ts" *: *"\([^"]*\)".*/\1/p')"
  to="$TO"; [ -n "$TO_BOX" ] && to="$TO@$TO_BOX"
  d="$SPOOL_ROOT/$FROM/outbox"
  f="$(date -u +%Y%m%dT%H%M%SZ)--${FROM}--relayed-${id:0:8}.json"
  if [[ "$id" =~ $uuid ]] && [ -n "$task" ] && { mkdir -p "$d" &&
       jq -n -c --arg id "$id" --arg t "$task" --arg ts "${ts:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}" \
         --arg f "$FROM" --arg to "$to" --arg k "$KIND" --arg b "$BODY" --arg acc "${ACCEPT:-}" \
         '{v: 1, msg_id: $id, task_id: $t, ts: $ts, from: $f, to: $to, kind: $k, body: $b, files: []}
          + (if $acc == "" then {} else {accepts: $acc} end)' \
         >"$d/.$f.tmp" && mv -f "$d/.$f.tmp" "$d/$f"; } 2>/dev/null; then
    return 0
  fi
  rm -f "$d/.$f.tmp" 2>/dev/null
  echo "outbox: WARN ${id:-(no msg_id)} was relayed to ${to}, but its copy in ${d} failed; do not resend" >&2
  return 0
}

# Spec 101 R2 (fleet-roles 3): the dispatcher that takes real lane work spawns
# the lane itself. A `task` from a dispatcher (?-002 / ?-003) to the
# orchestrator whose body asks for a new lane is that work handed back to the
# orch: one WARN on stderr; the message is still sent.
send_lane_ask_warn() {  # FROM TO KIND BODY
  [ "$3" = task ] && [[ "$(spl_role_seat_num "$1")" =~ ^00[23]$ ]] || return 0
  [ "$2" = orchestrator ] || [ "$(spl_role_seat_num "$2")" = 001 ] || return 0
  grep -qiE '(new|another|fresh|separate) (lane|agent|worker)|spawn (a |an |one )?(lane|agent|worker)|lane,? please' <<<"$4" || return 0
  echo "lane: WARN ${1} asks the orchestrator for a new lane: the dispatcher that takes real lane work spawns it itself (/spawn-an-agent; SPEC-spool-fleet-roles.md section 3). Sent anyway." >&2
}

# send_own_tenant: the sender's own workspace: the one its desk root names, else
# the box config's, else lease.conf's; nothing when none is known.
send_own_tenant() {
  local r
  if send_desk_root; then
    r="$(realpath -m -- "$SPOOL_ROOT" 2>/dev/null)" || r="$SPOOL_ROOT"
    r="${r%/*/spool}"; printf '%s' "${r##*/}"; return 0
  fi
  printf '%s' "${SPOOL_FLEET_TENANT:-$(_spool_fleet_conf LEASE_TENANT)}"
}

# send_via_hub: 0 when this send goes through the hub (the peers, an agent
# on another machine), the route the main branch below takes; 1 when it is
# written to a local inbox.
send_via_hub() {
  [ "$PEERS" -eq 1 ] || [ "$CROSS" -eq 1 ] || [ -n "$TO_BOX" ] || { ! spool_fleet_local "$TO" && ! spool_fleet_retired "$TO"; }
}

# An acceptance to an agent of THIS machine, through the hub to this
# machine's own desk box (--to-this-box), so the hub stores it and fires
# `ready`. Fails (non-zero, WARN) when there is no hub leg: the caller then
# delivers it locally.
send_accept_via_hub() {
  local rargs=(--from "$FROM" --to "$TO" --kind "$KIND" --body "$BODY" --accept "$ACCEPT" --to-this-box "${TARGS[@]}") rc
  [ -n "$TASK" ] && rargs+=(--task "$TASK")
  spool_fleet_relay "${rargs[@]}"; rc=$?
  [ "$rc" -eq 0 ] && return 0
  echo "accept: WARN no hub leg for the acceptance (relay rc=${rc}); delivered locally, the Flow shows no 'ready' for it" >&2
  return "$rc"
}

# send_owner_orders: appends the owner orders a task BODY with a `Repo:` line
# gets; 0 (also: no Repo: line, or the body carries them already), 1 refused
send_owner_orders() {
  local bf sec
  [[ "$BODY" =~ (^|$'\n')[*_\ ]*Repo: ]] || return 0
  # shellcheck source=../lib/owner-orders.inc.sh
  . "$_here/../lib/owner-orders.inc.sh"
  bf="$(mktemp)" && sec="$(mktemp)" || return 1
  printf '%s\n' "$BODY" >"$bf"
  if ! oo_section "$bf" "$sec"; then
    rm -f "$bf" "$sec"
    echo "ERROR: the owner-order ledger refused (above): a task is not handed over without the owner's orders on its paths. Nothing was sent." >&2
    return 1
  fi
  [ "$OO_COUNT" -eq 0 ] || BODY="${BODY}"$'\n'"$(cat "$sec")"
  rm -f "$bf" "$sec"
  echo "owner-orders: ${OO_COUNT} copied into the task body" >&2
}

# ---- a lane's bare role id follows the lease (SPL-8894) ----------------------
# The role ids 001-003 exist on EVERY box. A bare `--to c-002` from a lane
# went to THIS box's own seat even when it stood by and the lease was on
# another box: 2026-12-21 14:51Z an R7 PASS (msg 239e0ac8) sat in a standby
# c-002, do_spl_review_go on the holder's box never saw it, the row stalled
# ~30 min (n=1). Now a sender that is not a role seat has a bare role id
# resolved to that role's CURRENT holder, any box: 001 -> the orch lease,
# 002 / 003 -> the dispatch lease. Unchanged: <ID>@<box>, a role seat's own
# send (seats address their same-box siblings on purpose), a --poke-only, and
# a lease mirror that names no holder (sent locally as before, ONE WARN).
send_role_route() {  # FROM TO -> the --to to use
  local from="$1" to="$2" n h
  if [ -z "$from" ] || [[ "$to" == *@* ]] || ! n="$(spl_role_seat_num "$to")" || send_role_seat "${from%%@*}"; then
    printf '%s' "$to"; return 0
  fi
  if ! h="$(spool_fleet_role_holder "$n")"; then
    echo "to: WARN ${to}: no lease mirror names the current holder of role seat ${n}; sent to this box's ${to}" >&2
    printf '%s' "$to"; return 0
  fi
  [ "$h" = "$to" ] || echo "to: ${to} = ${h} (the current holder of role seat ${n}, by the lease; SPL-8894)" >&2
  printf '%s' "$h"
}

FROM=""; TO=""; KIND=""; TASK=""; MSGID=""; BODY=""; BODY_SET=0; POKE=1; POKE_ONLY=0; RELAY=0
ASK_KIND=""; NO_ASK=0; ASK_DEADLINE=""; ACCEPT=""; TENANT=""
EXTRA=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --from)      [ "$#" -ge 2 ] || usage; FROM="$2"; shift 2 ;;
    --to)        [ "$#" -ge 2 ] || usage; TO="$2"; shift 2 ;;
    --kind)      [ "$#" -ge 2 ] || usage; KIND="$2"; shift 2 ;;
    --task)      [ "$#" -ge 2 ] || usage; TASK="$2"; shift 2 ;;
    --body)      [ "$#" -ge 2 ] || usage; BODY="$2"; BODY_SET=1; shift 2 ;;
    --body-file) [ "$#" -ge 2 ] || usage
                 [ -r "$2" ] || { echo "ERROR: cannot read --body-file $2" >&2; exit 2; }
                 BODY="$(cat "$2")"; BODY_SET=1; shift 2 ;;
    --file-ref|--file-id|--dir-ref|--dir-blob)
                 [ "$#" -ge 2 ] || usage; EXTRA+=("$1" "$2"); shift 2 ;;
    --no-poke)   POKE=0; shift ;;
    --tenant)    [ "$#" -ge 2 ] || usage; TENANT="$2"; shift 2
                 [[ "$TENANT" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { echo "ERROR: --tenant takes a workspace id, got: '${TENANT}'. Nothing was sent." >&2; exit 2; } ;;
    --accept)    [ "$#" -ge 2 ] || usage; ACCEPT="$2"; shift 2
                 [[ "$ACCEPT" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || { echo "ERROR: --accept takes the msg_id (a lower-case uuid) of the accepted result, got: '${ACCEPT}'" >&2; exit 2; } ;;
    --ask)       [ "$#" -ge 2 ] || usage; ASK_KIND="$2"; shift 2
                 case "$ASK_KIND" in blocker|task|escalation) ;; *) echo "ERROR: --ask must be blocker|task|escalation" >&2; exit 2 ;; esac ;;
    --no-ask)    NO_ASK=1; shift ;;
    --ask-deadline) [ "$#" -ge 2 ] || usage; ASK_DEADLINE="$2"; shift 2
                 [[ "$ASK_DEADLINE" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || { echo "ERROR: --ask-deadline must be RFC 3339 UTC, e.g. 2026-10-02T06:00:00Z" >&2; exit 2; } ;;
    --poke-only) POKE_ONLY=1; shift ;;
    -h|--help)   usage ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage ;;
  esac
done

[ -n "$TO" ] || { echo "ERROR: --to is required" >&2; usage; }
send_watcher_guard "$FROM" "$TO" "$KIND" "$POKE_ONLY" || exit 10
send_lane_ask_warn "$FROM" "$TO" "$KIND" "$BODY"
# SPL-7304: TARGS is what the relay is told about the workspace: nothing for a
# seat of the box config's own (the fleet's), so its sends stay as they were.
CROSS=0 TARGS=()
if [ -n "$TENANT" ] && [ "$TENANT" != "$(send_own_tenant)" ]; then
  case "$TO" in orchestrator|peers) echo "ERROR: --to ${TO} is the fleet's own; with --tenant ${TENANT} name an agent id of that workspace. Nothing was sent." >&2; exit 2 ;; esac
  [ "$POKE_ONLY" -eq 0 ] || { echo "ERROR: --poke-only rings a pane of this machine, not workspace ${TENANT}" >&2; exit 2; }
  CROSS=1 NO_ASK=1 TARGS=(--tenant "$TENANT" --seated)
elif send_desk_root; then
  TARGS=(--tenant "$(send_own_tenant)")
fi
[ "$POKE_ONLY" -eq 1 ] || [ "$CROSS" -eq 1 ] || TO="$(send_role_route "$FROM" "$TO")"
PEERS=0
if [ "$TO" = orchestrator ] || [ "$TO" = peers ]; then
  if spool_fleet_peers_on; then
    PEERS=1
    [ "$TO" = orchestrator ] && echo "to: orchestrator = peers (a seat in ${SPOOL_ROOT}/peer/seats)" >&2
    TO=peers
  elif [ "$TO" = peers ]; then
    echo "ERROR: --to peers needs a seat in ${SPOOL_ROOT}/peer/seats (spec 068); none here. Nothing was sent." >&2; exit 2
  else
    TO="$(spool_fleet_orchestrator)"
    echo "to: orchestrator = ${TO}" >&2
  fi
fi
[ "$PEERS" -eq 0 ] || [ "$POKE_ONLY" -eq 0 ] || { echo "ERROR: --poke-only rings one agent, not the peers" >&2; exit 2; }
TO_BOX=""
NAMED_BOX=""  # the box --to named, THIS box too: the box guard checks it (R7 N1)
case "$TO" in
  *@*) TO_BOX="${TO##*@}"; TO="${TO%@*}"
       [[ "$TO_BOX" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { echo "ERROR: bad box in --to: '${TO_BOX}'" >&2; exit 2; }
       NAMED_BOX="$TO_BOX"
       [ "$CROSS" -eq 0 ] && [ "$TO_BOX" = "$(spool_fleet_box)" ] && TO_BOX="" ;;
esac
[ "$PEERS" -eq 1 ] || spool_valid_id "$TO" || exit 2
[ -z "$FROM" ] || spool_valid_id "$FROM" || exit 2

if [ "$POKE_ONLY" -eq 0 ]; then
  [ -n "$FROM" ] || { echo "ERROR: --from is required" >&2; usage; }
  spool_kind_in "$SPOOL_KINDS" "$KIND" || { echo "ERROR: --kind must be ${SPOOL_KINDS}, got: '${KIND}'" >&2; exit 2; }
  [ "$BODY_SET" -eq 1 ] || { echo "ERROR: --body or --body-file is required" >&2; exit 2; }
  # SPL-3953: `--body "$(cat <never-written file>)"` expanded to '' and 6
  # results from 2 review seats arrived empty (2026-10-27). Every kind.
  [[ "$BODY" =~ [^[:space:]] ]] || { echo "ERROR: the body is empty: if it came from \$(cat FILE), FILE is missing or empty; nothing was sent" >&2; exit 2; }
  [ -z "$ACCEPT" ] || [ "$KIND" = result ] || { echo "ERROR: --accept accepts a result: it needs --kind result, got: '${KIND}'. Nothing was sent." >&2; exit 2; }
  [ -z "$ACCEPT" ] || [ "$PEERS" -eq 0 ] || { echo "ERROR: --accept goes to the agent whose result it accepts, not to the peers. Nothing was sent." >&2; exit 2; }
  send_from_guard "$FROM" || exit 10
  send_desk_root_guard "$FROM" "$TO" || exit 9
  # peers is no <ID>@<box>: the hub fans it out to the seats, no lane to check
  [ "$PEERS" -eq 1 ] || [ "$CROSS" -eq 1 ] || send_box_guard "$TO" "$NAMED_BOX" || exit 8

  # ---- an owner topic is the owner's (owner rule 2026-10-08) ----------------
  # Agent-to-agent rows sent on an owner topic uuid land INSIDE the owner's
  # topic in the WUI: measured 2026-10-10 05:42Z..06:2xZ, n=69 rows in 6 owner
  # topics. The rule "use --task dispatch-<topic8>" lived in prose only.
  if [[ "$TASK" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] &&
     [[ ! "$TO" =~ ^HUM- ]] && [[ ! "$FROM" =~ ^HUM- ]]; then
    _tk="$(send_topic_kind "$TASK" 2>/dev/null)"; _tkrc=$?
    if [ "$_tkrc" -eq 0 ] && [ "$_tk" = owner ]; then
      echo "ERROR: ${TASK} is an owner topic (the owner reads it in the WUI); agents talk about it on --task dispatch-${TASK:0:8}. Nothing was sent." >&2
      exit 3
    elif [ "$_tk" = unknown ] && [ "${TASK:14:1}" != 5 ] && send_via_hub; then
      # SPL-8521: the hub answered, but this box sees no row of the topic it
      # did not relay itself (spool-topic-kind.sh), so it cannot rule out an
      # owner topic. 2026-12-18 a lane on another box relayed 9 rows on owner
      # topic 8f048051 this way. Moved, not refused: the row is still
      # delivered, on the name every agent uses for an owner topic. A v5 uuid
      # is a hashed task name (spool-fleet-relay.sh), never an owner topic.
      echo "topic: WARN cannot tell whether ${TASK} is an owner topic (this box sees no row of it but its own); sent on --task dispatch-${TASK:0:8} instead" >&2
      TASK="dispatch-${TASK:0:8}"
    elif [ "$_tkrc" -ne 100 ] && { [ "$_tkrc" -ne 0 ] || [ "$_tk" != agent ]; }; then
      echo "topic: WARN cannot tell whether ${TASK} is an owner topic (${_tk:-no hub answer}); sent anyway" >&2
    fi
  fi

  # ---- no free-text go-ask to the owner (SPL-2280) ---------------------------
  # Plan sdlc-round-1 row 12: 66 owner go/yes/ok nudges in a week, 60 right
  # after an agent post. Replayed on 2565 agent posts in owner topics (prd,
  # 7 days to 2026-10-17): 2 refused, both real go-asks.
  if [[ "$TO" =~ ^HUM- ]] && [[ ! "$FROM" =~ ^HUM- ]]; then
    if [ "${SPOOL_GO_ASK_OK:-0}" = 1 ]; then
      echo "go-ask: WARN SPOOL_GO_ASK_OK=1: the go-ask check is skipped for ${FROM} -> ${TO}" >&2
    elif ! _ga="$(spl_go_ask_check "$BODY")"; then
      echo "ERROR: $(spl_go_ask_refusal "$_ga")" >&2
      exit 3
    fi
  fi

  # ---- one topic per lane (token/focus practice 08) -------------------------
  # A task on a second topic makes one lane carry two contexts: it re-reads
  # both, and neither closes. Measured 2026-10-03 on the spool archive, n=35
  # worker lanes that got a task in 24 h: 8 got a second task topic.
  if [ "$KIND" = task ] && [ "$FROM" != "$TO" ] && [ -z "$TO_BOX" ] && [ "$PEERS" -eq 0 ] && [ "$CROSS" -eq 0 ]; then
    _lts="$(send_lane_topic "$TO")"; _lt="${_lts%%$'\n'*}"
    if [ -n "$_lt" ] && ! send_lane_topic_has "$_lts" "$TASK"; then
      if [ "${SPOOL_SECOND_TOPIC_OK:-0}" = 1 ]; then
        echo "topic: WARN SPOOL_SECOND_TOPIC_OK=1: ${FROM} gives ${TO} a second topic (${TASK:-new}) beside ${_lt}" >&2
        printf '%s\t%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$FROM" "$TO" "$_lt" "${TASK:-new}" \
          >>"$SPOOL_ROOT/second-topic.log" 2>/dev/null || true
      else
        echo "ERROR: ${TO}: that lane owns topic ${_lt}; spawn a new lane (or send on --task ${_lt}; SPOOL_SECOND_TOPIC_OK=1 overrides, logged). Nothing was sent." >&2
        exit 3
      fi
    fi
  fi
  # ---- an ask's topic is one the hub takes (SPL-7536) -------------------------
  # Only a send that becomes an ask is checked, and only when its topic breaks
  # the hub's rule: the normal path costs no orchestrator lookup.
  if [ -n "$TASK" ] && [ "$FROM" != "$TO" ] && ! spool_ask_topic_ok "$TASK" 2>/dev/null; then
    _af="$ASK_KIND"
    [ "$PEERS" -eq 1 ] && [ -z "$_af" ] && case "$KIND" in blocker|task) _af="$KIND" ;; esac
    if [ -n "$(spool_ask_wanted "$TO" "$KIND" "$_af" "$NO_ASK")" ]; then
      spool_ask_topic_ok "$TASK"
      echo "ERROR: this ${KIND} is an ask; its --task is ${#TASK} chars, the hub takes ${SPOOL_ASK_TOPIC_RULE}. Nothing was sent." >&2
      exit 2
    fi
  fi
  # ---- owner orders ride a task hand-off (spec 168 section 4, B2) -----------
  # A task handed over by message only, with no spawn, gets the same copy-in
  # as a brief: a body with a `Repo:` line has the owner's orders on its paths
  # appended by code (lib/owner-orders.inc.sh). A ledger that refuses refuses
  # the send (exit 3, nothing sent).
  if [ "$KIND" = task ]; then
    send_owner_orders || exit 3
  fi
  if [ "${#BODY}" -gt "$SEND_BODY_WARN" ]; then
    echo "body: WARN ${#BODY} chars > ${SEND_BODY_WARN}: put the detail in a file and send the path" >&2
  fi

  args=(send --from "$FROM" --to "$TO" --kind "$KIND" --body "$BODY")
  [ -n "$TASK" ] && args+=(--task "$TASK")
  [ -n "$ACCEPT" ] && args+=(--accept "$ACCEPT")
  args+=("${EXTRA[@]}")
  # specs/061 3.6: an id this machine retired inside its quarantine is not
  # relayed (the hub could hand it to another machine's holder of the same
  # number): the binary bounces it, a reject into the sender's inbox, exit 4.
  if [ "$PEERS" -eq 1 ]; then
    # spec 068 L4: one message to the peers, never a copy per seat. The hub
    # leg first (to: peers, claimed by exactly one seat of any machine); the
    # local peers inbox only when the hub leg fails, so no message is ever
    # both on the hub and in the local lock.
    [ "${#EXTRA[@]}" -eq 0 ] || { echo "ERROR: a message to the peers carries no --file-*/--dir-* attachment (send a path in the body). Nothing was sent." >&2; exit 2; }
    # spec 101 D14: ONE msg_id, minted before the hub leg and reused by the
    # local leg: a non-zero relay exit does not mean "not committed" (a
    # timeout after the commit, a sidecar crash). The relay gets it as
    # SPOOL_SEND_MSG_ID in its environment, not as an argument: the box-side
    # relay refuses an unknown argument.
    PEERS_MSGID="$(cat /proc/sys/kernel/random/uuid)"
    rargs=(--from "$FROM" --to peers --kind "$KIND" --body "$BODY" "${TARGS[@]}")
    [ -n "$TASK" ] && rargs+=(--task "$TASK")
    if out="$(export SPOOL_SEND_MSG_ID="$PEERS_MSGID"; spool_fleet_relay "${rargs[@]}")"; then
      RELAY=1
      send_relay_outbox "$out"
    else
      rc=$?
      echo "peers: the hub leg failed (rc=${rc}); written to ${SPOOL_ROOT}/peers/inbox for this machine's seats (local lock)" >&2
      out="$(send_peers_local)" || { echo "ERROR: cannot write ${SPOOL_ROOT}/peers/inbox; nothing was delivered" >&2; exit 11; }
    fi
  elif [ "$CROSS" -eq 1 ] || [ -n "$TO_BOX" ] || { ! spool_fleet_local "$TO" && ! spool_fleet_retired "$TO"; }; then
    # specs/058 N1: not on this machine. Attachments are local paths/blobs this
    # machine holds, so a relay carries the body only.
    [ "${#EXTRA[@]}" -eq 0 ] || { echo "ERROR: ${TO} is on another machine; --file-*/--dir-* attachments do not cross machines (send a path in the body). Nothing was sent." >&2; exit 2; }
    rargs=(--from "$FROM" --to "$TO" --kind "$KIND" --body "$BODY" "${TARGS[@]}")
    [ -n "$TASK" ] && rargs+=(--task "$TASK")
    [ -n "$TO_BOX" ] && rargs+=(--to-box "$TO_BOX")
    [ -n "$ACCEPT" ] && rargs+=(--accept "$ACCEPT")
    out="$(spool_fleet_relay "${rargs[@]}")"; rc=$?
    if [ "$rc" -ne 0 ]; then
      echo "ERROR: ${TO} is not an agent of this machine (${SPOOL_ROOT}) and the hub relay failed (rc=${rc}); nothing was delivered" >&2
      exit $((10 + rc))
    fi
    RELAY=1
    send_relay_outbox "$out"
  elif [ -n "$ACCEPT" ] && [ "${#EXTRA[@]}" -eq 0 ] && ! spool_fleet_retired "$TO" &&
       out="$(send_accept_via_hub)"; then
    RELAY=2
    send_relay_outbox "$out"
  else
    # specs/028 FR-008: the binary's own notify hook is OFF for this send. This
    # script rings the pane itself, below, so it can report the outcome as its
    # exit code; letting both fire would show the message twice.
    out="$(SPOOL_ROOT="$SPOOL_ROOT" SPOOL_NOTIFY_CMD=off spool_cli "${args[@]}")"; rc=$?
    if [ "$rc" -eq 4 ]; then
      echo "ERROR: ${TO} was retired on this machine less than ${SPOOL_ID_QUARANTINE_H:-24} h ago; nothing was delivered, a reject is in ${FROM}'s inbox" >&2
      exit 14
    fi
    if [ "$rc" -ne 0 ]; then
      echo "ERROR: '${SPOOL_BIN} send' failed (rc=${rc}); nothing was delivered" >&2
      exit $((10 + rc))
    fi
  fi
  printf '%s\n' "$out"
  TASK="$(printf '%s' "$out" | sed -n 's/.*"task_id" *: *"\([^"]*\)".*/\1/p')"
  MSGID="$(printf '%s' "$out" | sed -n 's/.*"msg_id" *: *"\([^"]*\)".*/\1/p')"
  DELIVERY="$(printf '%s' "$out" | sed -n 's/.*"delivery" *: *"\([^"]*\)".*/\1/p')"

  # ---- the NOTICE STRIP, both directions (lib/spool-poke-queue.inc.sh) -----
  #
  # The strip used to be INBOUND ONLY, and on THIS path it was not written at
  # all. Measured 2026-09-22 in the tests' own sandbox, n=1: one
  # `spool-send.sh --from CLE-90 --to CLE-91` left NEITHER agent with a
  # .pokes/notices.log. spool_poke_show is reached only through
  # scripts/spool-notify.sh, which the binary runs on delivery - and the send
  # above deliberately runs it with SPOOL_NOTIFY_CMD=off so this script can
  # ring the pane itself and report the outcome as its exit code. So a peer
  # message between two agents on one box rang a prompt and recorded nothing,
  # and the owner's "post and replies" column stayed empty.
  #
  # EXACTLY ONE writer per side, so nothing is painted twice:
  #   the SENDER's copy   - always; nothing else ever writes it
  #   the RECIPIENT's copy - only on a "local" delivery, which is precisely the
  #                          case where no notifier will run. A remote delivery
  #                          is logged by the RECEIVING box's own sidecar, on
  #                          its own log; writing it here as well would put the
  #                          message in two places and in one of them twice.
  #
  # This runs BEFORE the --no-poke check on purpose. --no-poke means "do not
  # type into the recipient's prompt"; the strip is the surface that injects
  # nothing and is the one the safe-poke rule deliberately does not gate, so
  # silencing it here would remove the record and keep none of the safety.
  _nb="$(spool_notify_shown_body "$BODY")"
  [ -n "$_nb" ] || _nb='(no body)'
  _nk="$(spool_notify_clean "$KIND")"; _nk="${_nk:-ping}"
  _nf="$(spool_notify_clean "$FROM")"; _nf="${_nf:-?}"
  spool_notice_record "$FROM" \
    "$(spool_notice_head_out "$TO" "$_nk" "$TASK" "$MSGID")" "$_nb" || true
  if [ "${DELIVERY:-}" = local ]; then
    spool_notice_record "$TO" \
      "$(spool_notice_head_in "$TO" "$_nk" "$_nf" "$TASK" "$MSGID")" "$_nb" || true
  fi
  # spec 058 section 7 (SPL-6513): a local delivery reaches the hub as a
  # record-only copy, DETACHED: the inbox file and the poke never wait on it.
  if [ "${DELIVERY:-}" = local ] && [ -n "$MSGID" ] && ! spool_notify_is_probe "$BODY" &&
     { [ -n "${SPOOL_RECORD_CMD:-}" ] || [ "${SPOOL_TEST:-0}" != 1 ]; }; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    ( ${SPOOL_RECORD_CMD:-bash $_here/spool-record-forward.sh} --from "$FROM" --to "$TO" --kind "$KIND" \
        --msg-id "$MSGID" --task "$TASK" --body "$BODY" </dev/null >/dev/null 2>&1 & ) 2>/dev/null
  fi
  # spec 206 F7 (R15): a state-changing instruction to a lane becomes one
  # scrubbed line on its issue (kind task only), DETACHED and fail-open
  # (SPOOL_SEND_ISSUE_LINE=0: off). Its own script, launched only for a task:
  # a note-only sender (the cpu-guard cron) never reaches the lane/desk code.
  if [ "$PEERS" -ne 1 ] && [ "$CROSS" -eq 0 ] && [ "$KIND" = task ]; then
    bash "$_here/spool-send-issue-line.sh" "$FROM" "${TO}${TO_BOX:+@$TO_BOX}" "$MSGID" "$BODY" "$KIND" "$TASK" \
      </dev/null >/dev/null 2>&1 || true
  fi

  # ---- the ask record (CLE-77929) -------------------------------------------
  # Journaled HERE, synchronously, so the ask exists on disk before this
  # script returns; the hub leg runs in the background and never delays or
  # fails the send. A missed hub leg is pushed by the next lease tick.
  # Peers (spec 068 L4): a blocker or task to the peers is an ask too; the
  # book keeps its fields, the lock is the message's (asks.sh ack|done).
  _af="$ASK_KIND"
  [ "$PEERS" -eq 1 ] && [ -z "$_af" ] && case "$KIND" in blocker|task) _af="$KIND" ;; esac
  _ak="$(spool_ask_wanted "$TO" "$KIND" "$_af" "$NO_ASK")"
  if [ -n "$_ak" ] && [ -n "$MSGID" ] && [ "$FROM" != "$TO" ]; then
    _ato="$TO"; [ -n "$TO_BOX" ] && _ato="$TO@$TO_BOX"
    if spool_ask_journal_open "$MSGID" "$_ak" "$FROM@$(spool_fleet_box)" "$_ato" "$TASK" \
         "$(spool_ask_summary "$BODY")" "$ASK_DEADLINE"; then
      echo "ask: open ${MSGID:0:8} ($_ak) - tracked until the orchestrator closes it" >&2
      if [ -n "${SPOOL_ASKS_SYNC_CMD:-}" ]; then
        # shellcheck disable=SC2086 # a command line, split on purpose
        $SPOOL_ASKS_SYNC_CMD "$MSGID" >/dev/null 2>&1 || true
      elif [ "${SPOOL_TEST:-0}" != 1 ]; then
        ( timeout 90 bash "$_here/asks.sh" sync >>"$(spool_asks_dir)/sync.log" 2>&1 & ) 2>/dev/null
      fi
    else
      echo "ask: WARN ${MSGID:0:8} was delivered but not journaled as an ask" >&2
    fi
  fi
fi

if [ "$PEERS" -eq 1 ]; then
  echo "poke: peers (the seat that claims it is rung by its poll loop)"
  exit 0
fi
if [ "$POKE_ONLY" -eq 0 ] && [ "$RELAY" -eq 2 ]; then
  echo "poke: hub (the acceptance went through the hub; this machine's sidecar delivers it and rings ${TO})"
  exit 0
fi
if [ "$POKE_ONLY" -eq 0 ] && [ "$RELAY" -eq 1 ]; then
  echo "poke: remote (${TO} is on another machine; its sidecar rings the pane there)"
  exit 0
fi
[ "$POKE" -eq 1 ] || { echo "poke: skipped (--no-poke); ${TO} finds it on its next 'spool recv'"; exit 0; }

# ---- the pane leg (lib/spool-notify.inc.sh, contracts/poke-line.md) --------
# A probe line (specs/017 FR-SEC-030) is never typed, on this leg either; it
# waits in the inbox like any other message (SPL-1575).
if spool_notify_is_probe "$BODY"; then
  echo "poke: probe line (${SPOOL_PROBE_MARK}) - ${TO}'s prompt was not touched; it waits in ${SPOOL_ROOT}/${TO}/inbox/"
  exit 0
fi
SPOOL_POKE_VIA=send SPOOL_POKE_SENT0="${SPOOL_SEND_T0:0:${#SPOOL_SEND_T0}-3}" spool_notify "$TO" "$KIND" "$FROM" "$TASK" "$MSGID" "$BODY"
rc=$?
# spec 102 8.1 (S9): a keystroke that reached <to>'s pane is "<ts> <kind>" in
# <to>/lifetime/input.log; S9 asks whether a UserPromptSubmit followed it. A
# poke REFUSED for "unsent text" (6) is "<ts> refused-<kind>": a select dialog's
# cursor row ("❯ 1. Yes, ...") reads as typed text, so on the 2026-10-06 frozen
# pane every poke was refused and none reached the model either.
if { [ "$rc" -eq 0 ] || [ "$rc" -eq 6 ]; } && [ -d "$SPOOL_ROOT/$TO" ]; then
  _il="$SPOOL_ROOT/$TO/lifetime/input.log" _ik="${KIND:-poke}"
  [ "$rc" -eq 6 ] && _ik="refused-$_ik"
  { mkdir -p "${_il%/*}" && echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $_ik" >>"$_il"; } 2>/dev/null || true
  if [ "$(stat -c %s "$_il" 2>/dev/null || echo 0)" -gt 16384 ]; then
    tail -n 200 "$_il" >"$_il.tmp.$$" 2>/dev/null && mv -f "$_il.tmp.$$" "$_il" 2>/dev/null || rm -f "$_il.tmp.$$"
  fi
fi
# A refused ring is a delay, not a loss (SPL-9410): it goes on the retry queue
# the sidecar uses, under its message id. --poke-only names no message, and a
# prompt that is off limits (SPOOL_POKE=0, .no-poke) is not offered one later.
if [ "$rc" -eq 6 ] && [ -n "${MSGID:-}" ] && [ "${SPOOL_POKE:-1}" != 0 ] && ! spool_poke_muted "$TO"; then
  if spool_poke_queue_add "$TO" "$SPOOL_POKE_LINE" "$MSGID" >/dev/null && spool_poke_retry_ensure "$TO"; then
    echo "poke: queued for ${TO}; a retry daemon offers it again when the prompt is clear"
  else
    echo "poke: could NOT queue the refused line for ${TO}; it waits in ${SPOOL_ROOT}/${TO}/inbox/"
  fi
fi
exit "$rc"
