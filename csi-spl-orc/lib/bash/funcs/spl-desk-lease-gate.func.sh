#!/bin/bash
#------------------------------------------------------------------------------
# The new-topic lease gate of do_spl_desk_reply (SPL-3520, grade fix C; owner
# HUM-10, t1 99ffa592 answer msg ce2045be; grounds:
# csi-spl-doc/doc/md/grok-dispatch-grade-2026-10-25.md section 5: g-001,
# outside the lease, wrote 14 first replies, and three graded cases had two
# seats answering the same post).
#
# SPEC-spool-fleet-roles.md section 3: a new topic is the dispatch lease
# holder's, and the first agent reply in a topic makes its author the owner.
# So the FIRST agent reply in a topic is refused, for every vendor, unless the
# replying seat:
#   0. in a SOLE-SEAT channel (channel-rules map column 6, cr_sole_seat,
#      SPL-3542; e.g. a channel only one named seat posts in): is that seat.
#      Nobody else passes there, the lease holders included. Unknown (a map
#      column 6 that is not "<id>@<box>", a topic that cannot be read): refused

#   1. holds the dispatch lease right now (<lease dir>/lease, "<ID>[@<box>]",
#      the box compared with LEASE_MACHINE, else lease.conf, else this
#      machine's desk box id), or the orchestrator lease (lease.orch): the
#      3-minute backstop that then owns the topic
#   2. is a workspace seat in its own workspace: this box is claimed by the
#      reply's workspace (spec 108 3.5, spl_box_ws_claim)
#   3. is a channel seat of the topic's channel: its brief
#      (<spool root>/<id>/lifetime/brief.md) has `Channel: <tenant> #<ch>`
#      (SPL-3500) and the topic was posted in <ch> (hub-tail --with-channel);
#      a spool binary without --with-channel: <tenant> alone is matched
#   4. was addressed by the human: a HUM-* post in the topic is a DM to it
#      or names it (@<id>)
# A reply that is not the first (an agent already answered in the topic; the
# topic's owner answering again) is never refused here. The topic is read
# from this desk box (hub-tail), which holds only what this box sent or was
# sent: a reply made from another machine's box is not in it (topic
# 63674838, 2026-10-30: the routed seat refused twice). So when this box's
# tail reads "first", the hub counts the topic's agent posts from EVERY box
# (hub-tail --agent-count, SPL-4444); one or more = not first. A count that
# cannot be read (hub down, an older binary or hub): first, refused, a WARN.
# The topic is read with hub-tail --with-channel (its envelope channel, "" = a
# DM), and with plain --json by a spool binary that lacks the flag: then the
# sole-seat rule cannot be checked (a WARN) and rule 3 matches the tenant.
# A topic of a hub these lease files are not for (ENV is not lease.conf
# LEASE_ENV) that the notifier picked a seat for: that seat is the holder in
# both gates here, and no lease holder is (SPL-5029, nolease-seat.inc.sh).
# No lease file (a box without dispatchers): no gate. A hub-tail that fails:
# refused, the seat is not the holder and the holder can answer. Under
# SPOOL_TEST=1 there is no gate, whatever SPOOL_ROOT an agent shell exports,
# so no test reads the live lease; the gate's own test opts in with
# SPL_DESK_LEASE_GATE_TEST=1 and a SPOOL_ROOT of its own.
#------------------------------------------------------------------------------

declare -F spl_desk_box_default >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/spl-desk-box.func.sh"
declare -F spl_box_ws_claim >/dev/null ||
  source "${BASH_SOURCE[0]%/*}/spl-box-workspace.func.sh"
# channel-rules.inc.sh is sourced on first use, never at load: a tree that
# copies lib/bash/funcs alone (the ./run framework tests) has no features dir.
SPL_DESK_LEASE_CR_LIB="${BASH_SOURCE[0]%/*}/../../../src/bash/features/spawn-agents/lib/channel-rules.inc.sh"
# spool-env.inc.sh (spl_is_role_seat) is sourced by spl_role_holder_gate on
# first use, for the same reason (SPL-10395).
SPL_DESK_LEASE_ENV_LIB="${SPL_DESK_LEASE_CR_LIB%/*}/spool-env.inc.sh"

# spl_desk_nolease_holder <lease dir> <task>: the seat picked for a topic of a
# hub with no lease here; 1 when the lease files decide.
spl_desk_nolease_holder() {
  local lib="${SPL_DESK_LEASE_CR_LIB%/*}/nolease-seat.inc.sh"
  # shellcheck source=../../../src/bash/features/spawn-agents/lib/nolease-seat.inc.sh
  declare -F spool_nolease_holder >/dev/null || { [[ -r "$lib" ]] && source "$lib"; } || return 1
  spool_nolease_holder "$1" "${ENV:-}" "$2"
}

# spl_desk_lease_gate <state dir> <box> <tenant> <hub> <agent> <task>: 0 when
# <agent> may post in topic <task>, else 8 with the FATAL that names the lease
# holder and where the answer goes instead.
spl_desk_lease_gate() {
  local d="$1" box="$2" tenant="$3" hub="$4" agent="$5" task="$6"
  local dir="${SPOOL_ROOT:-/var/spool-hub}/dispatch" holder="" orch="" claim seat_ch
  local tail="" tail_read=0 tail_err="" ch_known=0 topic_ch="" pick
  [[ "${SPOOL_TEST:-}" == 1 && "${SPL_DESK_LEASE_GATE_TEST:-}" != 1 ]] && return 0
  [[ -s "$dir/lease" ]] || return 0
  read -r holder _ < "$dir/lease"
  [[ -s "$dir/lease.orch" ]] && read -r orch _ < "$dir/lease.orch"
  if [[ -z "$holder" || "$holder" == none* ]]; then
    do_log "WARN the dispatch lease names no holder ($dir/lease: '${holder:-}'): the new-topic lease gate is off for this reply"
    return 0
  fi
  pick="$(spl_desk_nolease_holder "$dir" "$task")" && holder="$pick" orch=""
  # shellcheck source=../../../src/bash/features/spawn-agents/lib/channel-rules.inc.sh
  declare -F cr_channel_of >/dev/null || { [[ -r "$SPL_DESK_LEASE_CR_LIB" ]] && source "$SPL_DESK_LEASE_CR_LIB"; }
  # 0. a sole-seat channel: read the topic first, the holders do not pass there
  if declare -F cr_sole_seat >/dev/null && [[ -s "$(cr_map)" ]]; then
    _spl_desk_lease_tail || { _spl_desk_lease_unreadable; return 8; }
    _spl_desk_lease_sole
    case $? in 0) return 0 ;; 8) return 8 ;; esac
  fi
  spl_desk_lease_is "$agent" "$holder" "$dir" && return 0
  spl_desk_lease_is "$agent" "$orch" "$dir" && return 0
  claim="$(spl_box_ws_claim)"
  [[ -n "$claim" && "$claim" == "$tenant" ]] && return 0
  [[ "$tail_read" == 1 ]] || _spl_desk_lease_tail || { _spl_desk_lease_unreadable; return 8; }
  seat_ch="$(declare -F cr_channel_of >/dev/null && cr_channel_of "${SPOOL_ROOT:-/var/spool-hub}/$agent/lifetime/brief.md")"
  if [[ "$seat_ch" == "$tenant "* ]]; then
    [[ "$ch_known" == 1 ]] || return 0
    [[ "$seat_ch" == "$tenant $topic_ch" ]] && return 0
  fi
  _spl_desk_lease_first || return 0
  do_log "FATAL nothing was sent: this would be the first agent reply in topic $task, and a new topic is the dispatch lease holder's ($holder), not $agent's (SPEC-spool-fleet-roles.md 3, SPL-3520). Leave it to $holder, or send it your answer: spool-send.sh --to $holder"
  return 8
}

# spl_desk_second_seat_gate <state dir> <box> <tenant> <hub> <agent> <task>:
# SPL-5932, the dedupe the first-reply gate above cannot do. t1 topic
# 035cb09e, 2026-11-18: one owner post got two contradicting answers 47 s
# apart (c-002 12:16:08Z, c-003 12:16:55Z); both seats had answered in the
# topic before, so neither reply was a first one. So a reply is refused
# (exit 10, nothing sent) when, since the topic's newest human (HUM-*) post,
# another seat has already posted, unless <agent> holds the dispatch lease
# right now (<lease dir>/lease, read as rule 1 above) or that human post is
# a DM to <agent> or names @<agent>. Its own earlier post, a responder's
# (RSP-*) and a guest's (GST-*) are no other seat's. No lease file, or a
# lease naming no holder: no gate, as above. SPL-7544 (c-001 finding
# 5cb9010c, a customer channel topic with two seats placed on it, 4 refusals): a seat
# placed on the topic (its brief's `Topic:` / `Discussion:` line names it,
# spl_desk_seat_on_topic) is never a second seat there, and for a seat that
# is not a role seat a role seat's take line (SPL_ROLE_SEAT_RX, the
# orchestrator's "Taken by ...") is no seat's answer, its real answer is;
# between the role seats themselves the SPL-5932 rule stands. A topic this box cannot read:
# a WARN and the reply goes (the hub is then unlikely to take the send).
# The tail holds only what this desk box sent or was sent: a seat's answer
# made from another machine's box is not seen. Under SPOOL_TEST=1 there is no
# gate unless SPL_DESK_LEASE_GATE_TEST=1, as above.
spl_desk_second_seat_gate() {
  local d="$1" box="$2" tenant="$3" hub="$4" agent="$5" task="$6"
  local dir="${SPOOL_ROOT:-/var/spool-hub}/dispatch" holder="" out hit hmsg seat smsg pick
  [[ "${SPOOL_TEST:-}" == 1 && "${SPL_DESK_LEASE_GATE_TEST:-}" != 1 ]] && return 0
  [[ -s "$dir/lease" ]] || return 0
  read -r holder _ < "$dir/lease"
  [[ -z "$holder" || "$holder" == none* ]] && return 0
  pick="$(spl_desk_nolease_holder "$dir" "$task")" && holder="$pick"
  spl_desk_lease_is "$agent" "$holder" "$dir" && return 0
  spl_desk_seat_on_topic "${SPOOL_ROOT:-/var/spool-hub}/$agent/lifetime/brief.md" "$task" && return 0
  if ! out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- hub-tail --task "$task" --json 2>&1)"; then
    do_log "WARN the second-seat gate cannot read topic $task, not checked (SPL-5932): $(head -c 200 <<<"$out")"
    return 0
  fi
  hit="$(spl_desk_second_seat_verdict "$agent" <<<"$out")" || return 0
  IFS=$'\t' read -r hmsg seat smsg <<<"$hit"
  do_log "FATAL nothing was sent: $seat already answered human post $hmsg in topic $task (msg $smsg), and $agent neither holds the dispatch lease ($holder) nor was addressed by that post; two seats answering one post contradict each other (SPL-5932). Send your answer to the holder: spool-send.sh --to $holder"
  return 10
}

# spl_desk_seat_on_topic <brief> <task>: 0 when a top-level `Topic:` or
# `Discussion:` line of the seat's brief (markdown bold allowed, as the spawn
# writes it) starts its value with topic <task> (a full uuid), or with its
# first 8 hex as a whole word. A quoted (`> `) or bulleted (`- `) line, a
# `none` / `n/a` value and an id further on the line name no topic of the
# seat (SPL-7544 R7: `Topic: none live (was <id>)` is prose, SPL-5266).
spl_desk_seat_on_topic() {
  local brief="$1" task="$2"
  [[ -r "$brief" && "$task" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || return 1
  sed -nE 's/^[*_]{0,2}([Tt]opic|[Dd]iscussion)[*_]{0,2}:[*_`[:blank:]]*([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|[0-9a-f]{8})([^0-9A-Za-z_-].*)?\r?$/\2/p' "$brief" |
    awk -v t="$task" -v h="${task:0:8}" '$0 == t || $0 == h { f = 1 } END { exit !f }'
}

# spl_desk_second_seat_verdict <agent>, the topic's hub-tail NDJSON on stdin:
# "<human msg_id>\t<seat>\t<seat msg_id>" when another seat posted after the
# newest HUM-* post and that post neither is a DM to <agent> nor names
# @<agent>; exit 1 (nothing printed) otherwise. Order: ts, then tail order.
# When <agent> is no role seat, a role seat's take line ("Taken by ...: ...
# I post the result here.", the TAKE of spl_take_post / the rotation) is not
# counted (SPL-7544); a role seat's real answer is.
spl_desk_second_seat_verdict() {
  python3 -c '
import json, re, sys
agent = sys.argv[1]
role = re.compile(r"^(" + sys.argv[2] + r"|(CLE|GRK|AGY|QWN)-00[1-3])(@.*)?$")
skip_roles = not role.match(agent)
take = re.compile(r"^Taken by .*: .* I post the result here\.$", re.S)
named = re.compile(r"(^|[^A-Za-z0-9_-])@" + re.escape(agent) + r"([^A-Za-z0-9_-]|$)")
rows = []
for i, line in enumerate(sys.stdin):
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if isinstance(m, dict) and m.get("from"):
        rows.append((str(m.get("ts", "")), i, m))
rows.sort(key=lambda r: (r[0], r[1]))
last = max((k for k, r in enumerate(rows) if str(r[2]["from"]).startswith("HUM-")), default=-1)
if last < 0:
    sys.exit(1)
hum = rows[last][2]
if str(hum.get("to", "")).split("@")[0] == agent or named.search(str(hum.get("body", ""))):
    sys.exit(1)
for _, _, m in rows[last + 1:]:
    frm = str(m["from"])
    if frm.startswith(("HUM-", "RSP-", "GST-")) or frm.split("@")[0] == agent:
        continue
    if skip_roles and role.match(frm) and take.match(str(m.get("body", ""))):
        continue
    print("\t".join([str(hum.get("msg_id", "")), frm, str(m.get("msg_id", ""))]))
    sys.exit(0)
sys.exit(1)' "$1" "${SPL_ROLE_SEAT_RX:-[acgmoqu]-00[1-3]}"
}

# _spl_desk_lease_tail: the topic into the caller's tail, ch_known and
# topic_ch (dynamic scope). --with-channel first; a binary that lacks it is
# asked with plain --json (ch_known=0). 1 when the topic cannot be read.
_spl_desk_lease_tail() {
  local out rc=0
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- hub-tail --task "$task" --with-channel 2>&1)" || rc=$?
  if (( rc != 0 )) && grep -q 'flag provided but not defined: -with-channel' <<<"$out"; then
    rc=0
    out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- hub-tail --task "$task" --json 2>&1)" || rc=$?
    (( rc == 0 )) && ch_known=0
  elif (( rc == 0 )); then
    topic_ch="$(spl_desk_lease_topic_channel <<<"$out")" && ch_known=1
  fi
  if (( rc != 0 )); then tail_err="$out"; return 1; fi
  tail="$out" tail_read=1
}

# _spl_desk_lease_unreadable: the FATAL for a topic the gate cannot read.
_spl_desk_lease_unreadable() {
  do_log "FATAL nothing was sent: $agent does not hold the dispatch lease ($holder) and cannot read topic $task to prove this is not its first reply there: $(head -c 300 <<<"$tail_err"). Send the answer to the lease holder: spool-send.sh --to $holder (SPEC-spool-fleet-roles.md 3, SPL-3520)"
}

# _spl_desk_lease_sole: rule 0, on the caller's tail and topic_ch. 0 = the
# reply may go (the sole seat, or not a first reply); 8 = refused; 1 = no
# sole seat here (or not checkable): the other rules decide.
_spl_desk_lease_sole() {
  local sole rc=0
  if [[ "$ch_known" != 1 ]]; then
    do_log "WARN the sole-seat rule is not checked for topic $task: this spool binary has no hub-tail --with-channel (SPL-3542); rebuild it"
    return 1
  fi
  [[ -n "$topic_ch" ]] || return 1
  sole="$(cr_sole_seat "$tenant" "$topic_ch" 2>&1)" || rc=$?
  (( rc == 1 )) && return 1
  if (( rc != 0 )); then
    do_log "FATAL nothing was sent: cannot tell the sole seat of $tenant #$topic_ch, so no first reply goes there: $(head -c 300 <<<"$sole") (SPL-3542, SPL-3520)"
    return 8
  fi
  spl_desk_lease_is "$agent" "$sole" "$dir" && return 0
  _spl_desk_lease_first || return 0
  do_log "FATAL nothing was sent: $tenant #$topic_ch has a sole seat, $sole, and this would be the first agent reply in topic $task; only $sole answers there, the lease holders included (SPL-3542, SPL-3520). Send it your answer: spool-send.sh --to $sole"
  return 8
}

# _spl_desk_lease_first: 0 when <agent>'s reply would be the topic's first
# agent reply. The caller's tail decides when it holds an agent post or a
# person addressing <agent>; when it reads "first", the hub's count of the
# topic's agent posts from any box does (SPL-4444): 0 = first. A count that
# cannot be read is a first reply (fail closed), with a WARN saying why.
_spl_desk_lease_first() {
  local out n=""
  [[ "$(spl_desk_lease_topic_verdict "$agent" <<<"$tail")" == first ]] || return 1
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$hub" -- hub-tail --task "$task" --agent-count 2>&1)" &&
    n="$(python3 -c '
import json, sys
v = json.load(sys.stdin).get("agents")
if type(v) is not int or v < 0:
    sys.exit(1)
print(v)' <<<"$out" 2>/dev/null)"
  if [[ -z "$n" ]]; then
    do_log "WARN topic $task holds no agent post on this box, and the hub's count of agent posts from every box cannot be read, so this is a first reply: $(head -c 200 <<<"$out") (SPL-4444)"
    return 0
  fi
  (( n == 0 ))
}

# spl_desk_lease_topic_channel, hub-tail --with-channel NDJSON on stdin: the
# topic's channel ("" = a DM), from its first message; 1 when no line has one.
spl_desk_lease_topic_channel() {
  python3 -c '
import json, sys
for line in sys.stdin:
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if isinstance(m, dict) and isinstance(m.get("channel"), str):
        print(m["channel"])
        sys.exit(0)
sys.exit(1)'
}

# spl_desk_lease_is <agent> <lease holder "<ID>[@<box>]"> <lease dir>: 0 when
# the holder is <agent> on this machine (a bare id is any machine).
spl_desk_lease_is() {
  local agent="$1" h="$2" me
  [[ -n "$h" && "${h%@*}" == "$agent" ]] || return 1
  [[ "$h" == *@* ]] || return 0
  me="${LEASE_MACHINE:-}"
  [[ -z "$me" && -r "$3/lease.conf" ]] && me="$(sed -n 's/^LEASE_MACHINE=\([a-z0-9][a-z0-9-]*\)$/\1/p' "$3/lease.conf" | tail -n 1)"
  [[ "${h##*@}" == "${me:-$(spl_desk_box_default)}" ]]
}

# spl_role_holder_gate <action> [own] [topic]: SPL-9992 (owner HUM-10, t1 75e345ae
# answer 2e63ead1): 0 when the caller may start jobs with <action>, else 1 and
# one FATAL line that names the holder. Only a role seat (001-003, any vendor)
# is asked, by its PROVEN id (spl_asks_proven_id, its tmux window): a lane, a
# human or a cron job proves none. It passes while a lease (dispatch or orch)
# names it on this box and is at most LEASE_STALE (180) s old; with "own" (the
# job is for this box) an orchestrator (001) passes without one: it runs its
# own box all the time (runbook-orchestrator.md 4). Read once, at the start: a
# role that moves during the call does not stop it. No lease file: not asked.
# The seat picked for [topic] on a hub with no lease here passes (SPL-5029).
# The switch is cnf env.box.role_holder_gate, on or off.
spl_role_holder_gate() {
  local dir="${SPOOL_ROOT:-/var/spool-hub}/dispatch" stale="${LEASE_STALE:-180}" seat mode f h at age own=lease say=""
  declare -F spl_asks_proven_id >/dev/null || # the action loads it (spl-asks-open)
    { do_log "FATAL $1 refused: spl_asks_proven_id is not loaded, the caller is unknown (SPL-9992)" >&2; return 1; }
  # Loaded here, never assumed: a missing spl_is_role_seat answers 127, which
  # the `||` below would read as "no role seat" and pass (SPL-10395).
  # shellcheck source=../../../src/bash/features/spawn-agents/lib/spool-env.inc.sh
  declare -F spl_is_role_seat >/dev/null || { [[ -r "$SPL_DESK_LEASE_ENV_LIB" ]] && source "$SPL_DESK_LEASE_ENV_LIB"; }
  declare -F spl_is_role_seat >/dev/null ||
    { do_log "FATAL $1 refused: spl_is_role_seat is not loaded ($SPL_DESK_LEASE_ENV_LIB), the caller's role is unknown (SPL-10395)" >&2; return 1; }
  seat="$(spl_asks_proven_id)"
  spl_is_role_seat "$seat" || return 0
  [[ -z "${3:-}" || "$(spl_desk_nolease_holder "$dir" "$3")" != "$seat" ]] || return 0
  mode="$(spl_box_ws_cnf role_holder_gate)"
  case "$mode" in
    on) ;;
    off) do_log "INFO role holder gate: off (cnf env.box.role_holder_gate), $seat not checked for $1" >&2; return 0 ;;
    *) do_log "WARN role holder gate: cnf env.box.role_holder_gate is '$mode', not on or off: $seat not checked for $1" >&2; return 0 ;;
  esac
  [[ "$seat" != *-001 ]] || own=lease.orch
  [[ -s "$dir/$own" ]] || { do_log "INFO role holder gate: no lease file $dir/$own, $seat not checked for $1" >&2; return 0; }
  for f in lease lease.orch; do
    h="" at=""; [[ ! -s "$dir/$f" ]] || read -r h at _ <"$dir/$f"
    [[ "$at" =~ ^[0-9]+$ ]] && age=$(( ${LEASE_NOW:-$(date +%s)} - at )) || age=""
    [[ -n "$age" ]] && (( age <= stale )) && spl_desk_lease_is "$seat" "$h" "$dir" && return 0
    [[ "$f" != "$own" ]] || say="${h:-nobody}, written ${age:-?} s old (at most $stale s counts)"
  done
  [[ "$own" == lease.orch && "${2:-}" == own ]] && return 0
  do_log "FATAL $1 refused, nothing was done: $seat does not hold its role on this box; $dir/$own names $say. Leave it to the holder, or send it your request with spool-send.sh (SPL-9992)" >&2
  return 1
}

# spl_desk_lease_topic_verdict <agent>, the topic's hub-tail NDJSON on stdin:
# "replied" when an agent already posted in it (not a HUM-* person, not an
# RSP-* responder), "addressed" when a person's post is a DM to <agent> or
# names @<agent>, else "first".
spl_desk_lease_topic_verdict() {
  python3 -c '
import json, re, sys
agent = sys.argv[1]
named = re.compile(r"(^|[^A-Za-z0-9_-])@" + re.escape(agent) + r"([^A-Za-z0-9_-]|$)")
addressed = False
for line in sys.stdin:
    try:
        m = json.loads(line)
    except ValueError:
        continue
    if not isinstance(m, dict):
        continue
    frm = str(m.get("from", ""))
    if not frm or frm.startswith("RSP-"):
        continue
    if not frm.startswith("HUM-"):
        print("replied")
        sys.exit(0)
    if str(m.get("to", "")).split("@")[0] == agent or named.search(str(m.get("body", ""))):
        addressed = True
print("addressed" if addressed else "first")' "$1"
}
