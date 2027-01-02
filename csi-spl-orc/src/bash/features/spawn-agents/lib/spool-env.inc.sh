#!/usr/bin/env bash
# spool-env.inc.sh — the ONE resolver behind every spawn-agents script.
#
# Forked from the box engine's resolver and cut down to what the spool needs.
# Every value comes from the environment first; the defaults are derived from
# the running system (users, the tmux socket's owner), never baked in. Nothing
# here names a user, a host or a box.
#
#   SPOOL_ROOT          message root (spec 002, local-folder-layout.md)
#                                                   default /var/spool-hub
#   SPOOL_BOX_USER      OS user that owns the tmux server the windows go into
#                       default: the owner of $SPOOL_FLEET_ROOT when that is a
#                       directory (a desk sidecar, SPL-5609), else the owner
#                       of $SPOOL_ROOT, else the current user
#   SPOOL_AGENT_USER    OS user the agent CLIs run as
#                       default: the box config (below), else $SPOOL_BOX_USER (no hop)
#   SPOOL_RUN_AS_AGENT  su-dash | sudo-i            how to hop to the agent user
#   SPOOL_TMUX_SOCKET   the box user's tmux socket  default /tmp/tmux-<uid>/default
#   SPOOL_TMUX_SIZE     WxH for a window nobody is looking at   default 200x50
#   SPOOL_BOX_TAG       display tag on window names ("<tag>: CLE-07") default none
#   SPOOL_ORCHESTRATOR_ID  who spawned agents report to   default role seat 001
#                       in its live letter (spl_role_seat 1, SPL-1695)
#   SPOOL_BIN           the spool binary            default: SPOOL_SHARED_BIN of
#                       the box config (the box's one copy), else this repo's
#                       build output, else `spool` on PATH. The seed names the
#                       agent user's one instead: spool_agent_spool_bin
#   SPOOL_NOTIFY_CMD    the terminal leg (specs/028): the command the spool
#                       binary runs after a message lands in a local agent's
#                       inbox, so the agent's pane SHOWS it. Default: this
#                       feature's scripts/spool-notify.sh. `off` disables it.
#                       Resolved here, EXPORTED by spool-harness.sh
#   CLAUDE_BIN GROK_BIN AGY_BIN QWEN_BIN   default <agent home>/.local/bin/<cli> when it
#                       exists, else the bare name
#   MISTRAL_BIN         the same, for the binary vibe (spec 110)
#   CODEX_BIN           the same, for the binary codex (spec 161 2.2)
#
# The box config, $SPOOL_BOX_ENV (default $SPOOL_ROOT/box.env), is where a box
# says once what every spawn on it should default to, so a bare
# `spawn-window.sh claude auto ...` needs no env (CLE-77907: the owner's rule is
# that agents run as a dedicated agent user, not as the box user). Plain
# KEY=VALUE lines, never sourced; only the keys in SPOOL_BOX_ENV_KEYS are read,
# and the environment always wins over the file. Write it with
# scripts/box-config.sh.
#
# Agent ids follow specs/061 §2: c-004 (^[acgmoqu]-[0-9]{3}$, m = mistral since
# spec 110), and until
# SPOOL_LEGACY_ID_UNTIL the legacy CLE-07 form too. Unique per box, and BOX is
# never an agent prefix. The helpers below are the ONE place that grammar lives.

# 0 when the tree's build output is OLDER than the last commit to the sources
# it is built from: it may not speak today's protocol. Measured 2026-10-02:
# the box user's checkout held a 2026-09-18 bin/spool (0.1.0-dev) that refused
# kind blocker, and every spool-send.sh run from that tree failed with it.
# Not a git checkout = not judged. SPOOL_BIN_STALE_WARN=0 (the orc test lib
# sets it) keeps the skip but drops the WARN: a lane worktree's git-ignored
# bin/spool is stale after any api commit, and a test that captures 2>&1 read
# the line as its own output (SPL-2911).
# An older mtime alone is not proof (SPL-3749): a commit's time is when it was
# committed, not when its sources changed, so a build made before its sources
# were committed (or before a rebase re-stamped them) read stale, and c-168's
# gate run failed on a fresh binary until `touch bin/spool`. So the binary's
# own build stamp decides: build.sh embeds -X main.commit=<sha>, and when this
# tree's sources at HEAD equal that commit's, the build is current.
_spool_bin_stale() {  # REPO BUILT
  local api=csi-spl-api/src/go/spool-hub-api src built
  src="$(git -C "$1" log -1 --format=%ct -- "$api/cmd" "$api/internal" "$api/go.mod" 2>/dev/null)"
  [ -n "$src" ] || return 1
  built="$(stat -c %Y "$2" 2>/dev/null)" || return 1
  if [ "$built" -lt "$src" ] && ! _spool_bin_built_from_head "$1" "$2"; then
    [ "${SPOOL_BIN_STALE_WARN:-1}" = 0 ] ||
    echo "spool-env: WARN $2 is older than its sources (built $(date -u -d "@$built" +%FT%TZ), last source commit $(date -u -d "@$src" +%FT%TZ)); not using it. Rebuild: bash $1/csi-spl-api/src/bash/build.sh $2" >&2
    return 0
  fi
  return 1
}

# 0 when BUILT carries a main.commit this tree knows and the spool sources
# did not change from it to HEAD. Read with grep, not `go version -m`: no Go
# toolchain is needed to resolve SPOOL_BIN (~40 ms on a 62 MB binary, only on
# the older-mtime path).
_spool_bin_built_from_head() {  # REPO BUILT
  local api=csi-spl-api/src/go/spool-hub-api c
  c="$(grep -a -o -m1 'main\.commit=[0-9a-f]\{40\}' "$2" 2>/dev/null | head -n1)"
  c="${c#main.commit=}"
  [ -n "$c" ] && git -C "$1" cat-file -e "$c^{commit}" 2>/dev/null &&
    git -C "$1" diff --quiet "$c" HEAD -- "$api/cmd" "$api/internal" "$api/go.mod" 2>/dev/null
}

# The spool on PATH, else the box user's ~/.local/bin/spool (not on a
# non-login PATH), else the stale build with a loud warning, else bare spool.
_spool_bin_fallback() {  # BUILT
  local b
  b="$(command -v spool 2>/dev/null || true)"
  [ -z "$b" ] && [ -x "$HOME/.local/bin/spool" ] && b="$HOME/.local/bin/spool"
  if [ -z "$b" ] && [ -x "$1" ]; then
    [ "${SPOOL_BIN_STALE_WARN:-1}" = 0 ] ||
    echo "spool-env: WARN no other spool found; using the stale $1 anyway" >&2
    b="$1"
  fi
  printf '%s' "${b:-spool}"
}

# This file's own directory: its sibling libs (agent-identity.inc.sh) load from it.
_SPOOL_ENV_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" && pwd)"

# spool_truth_rule: the truth rule, the FIRST sentence of every agent's seed
# (owner HUM-10, t1 04d9c246 msg 3e1eb819: "a special mention at the very
# beginning of the instruction to the agents"). Its master is a Qto doc (spec
# 200 section 6.3, SPL-8819): spawn-core, spawn-chain-core, both rotations and
# the role seat restore read it here, from the box's cache of that doc, which
# do_spl_seed_cache_refresh writes from cron; no hub call. No good cache: the
# git file, assets/seed-truth-rule.txt. Prints it with no trailing newline.
spool_truth_rule() {
  local r=""
  _spool_seed_cache_read r "$(spool_truth_rule_cache)" ||
    r="$(cat "${_SPOOL_ENV_LIB_DIR}/../assets/seed-truth-rule.txt" 2>/dev/null)" || true
  printf '%s' "$r"
}

# The oldest a cached seed text may be, in seconds: the one place it is set.
# The cron refreshes hourly, so an older file means the refresh is broken.
SPOOL_SEED_CACHE_STALE_S=86400
# The longest seed text, in bytes: it is in every seed (test-seed-truth-first.sh).
SPOOL_TRUTH_RULE_MAX=500

# The cache file's path; empty with no SPOOL_ROOT (then the git file is read).
spool_truth_rule_cache() { printf '%s' "${SPOOL_ROOT:+$SPOOL_ROOT/dispatch/prompt-cache/seed-truth-rule.txt}"; }

# spool_truth_rule_ok FILE: 0 when FILE holds a usable truth rule: exactly one
# line WITH its newline (a half-written file has none), at most
# SPOOL_TRUTH_RULE_MAX bytes, opening with TRUTH FIRST, and only characters
# that mean nothing to a shell (no quote ", $, backtick, \, <, >, |, &): more
# people may edit the doc than the git file, and seeds reach command lines.
spool_truth_rule_ok() {
  local LC_ALL=C t="" n rx="^TRUTH FIRST[][A-Za-z0-9 .,:;()%/'!?_+-]+\$"
  n="$(stat -c %s -- "$1" 2>/dev/null)" || return 1
  [ "$n" -le $((SPOOL_TRUTH_RULE_MAX + 1)) ] || return 1
  { IFS= read -r t <"$1"; } 2>/dev/null || return 1
  [ "$((${#t} + 1))" -eq "$n" ] && [[ "$t" =~ $rx ]]
}

# _spool_seed_cache_read VAR FILE: FILE's text into VAR, else 1 with VAR as it
# was. Nothing on stdout or stderr. No file: 1, no log line. A file that is
# there but refused (a symlink, unreadable, stale, not a truth rule) logs one
# line, once per state of the file, in $SPOOL_ROOT/dispatch/prompt-cache.log.
_spool_seed_cache_read() {
  local _sc_f="$2" _sc_m _sc_now _sc_t="" _sc_why=""
  [ -n "$_sc_f" ] || return 1
  [ -e "$_sc_f" ] || [ -L "$_sc_f" ] || return 1
  _sc_m="$(stat -c %Y -- "$_sc_f" 2>/dev/null)" || _sc_m=0
  printf -v _sc_now '%(%s)T' -1
  if [ -L "$_sc_f" ] || [ -L "${_sc_f%/*}" ] || [ ! -f "$_sc_f" ]; then _sc_why="not a regular file"
  elif [ ! -r "$_sc_f" ]; then _sc_why="not readable by $(id -un)"
  elif [ "$_sc_m" -gt "$_sc_now" ] || [ $((_sc_now - _sc_m)) -gt "$SPOOL_SEED_CACHE_STALE_S" ]; then _sc_why="stale (limit ${SPOOL_SEED_CACHE_STALE_S}s)"
  elif ! spool_truth_rule_ok "$_sc_f"; then _sc_why="not a valid text"
  else IFS= read -r _sc_t <"$_sc_f" 2>/dev/null || _sc_why="changed while read"
  fi
  [ -n "$_sc_why" ] || { printf -v "$1" '%s' "$_sc_t"; return 0; }
  _spool_seed_cache_log "${_sc_f%/*}.log" "${_sc_f##*/} written $(date -u -d "@$_sc_m" +%FT%TZ 2>/dev/null): $_sc_why, the git file is used"
  return 1
}

# _spool_seed_cache_log LOG TEXT: append "<utc> TEXT" unless the last line
# already says TEXT. Best effort: a log that cannot be written is no error.
_spool_seed_cache_log() {
  local last=""
  last="$(tail -n 1 -- "$1" 2>/dev/null)" || true
  [ "${last#* }" = "$2" ] || { printf '%s %s\n' "$(date -u +%FT%TZ)" "$2" >>"$1"; } 2>/dev/null || true
}

# specs/061 §0: the instant the legacy agent ids (CLE-/AGY-/GRK-/QWN-) stop
# being accepted on a write path (owner, 2026-10-02 ~06:52Z: moved one day, to
# 2026-10-03). A copy of the Go agentid.LegacyUntil, the source;
# tests/test-agent-id.sh fails when the two differ (FR-005).
SPOOL_LEGACY_ID_UNTIL='2026-10-03T20:59:59Z'
# Unanchored ERE fragments, for parsing window names and pane text. Readers
# take both forms whatever the clock: history keeps legacy ids for good
# (FR-006). SPOOL_AGENT_ID_RX and SPOOL_PARTICIPANT_RX each open exactly ONE
# capture group (the id), so BASH_REMATCH / sed \N indices stay countable.
SPOOL_AGENT_ID_NEW_RX='[acgmoqu]-[0-9]{3}'
# shellcheck disable=SC2034  # read by the scripts that source this file
SPOOL_AGENT_ID_RX="(${SPOOL_AGENT_ID_NEW_RX}|CLE-[0-9]+|GRK-[0-9]+|AGY-[0-9]+|QWN-[0-9]+)"
# The legacy half is the pre-061 participant grammar, so HUM-17 and test ids
# (ORC-1) still parse.
SPOOL_PARTICIPANT_RX="(${SPOOL_AGENT_ID_NEW_RX}|[A-Z]{2,4}-[0-9]+)"
SPOOL_ID_RE="^${SPOOL_PARTICIPANT_RX}\$"

# The message kinds (spec 033 section K.3, SPL-5884): SPOOL_KINDS is every
# kind a send may carry, a copy of the Go msg.KindList (tests/test-spool-kinds.sh
# fails when the two differ); SPOOL_NOTE_KINDS is note plus the seven that
# route as a note. Both are |-joined and exported, so a child script (a
# watchdog situation) reads them without sourcing this file.
export SPOOL_KINDS='task|result|note|reject|blocker|msg|feature|bug|alert|question|idea|decision|docs'
export SPOOL_NOTE_KINDS='note|feature|bug|alert|question|idea|decision|docs'
# spool_kind_in LIST KIND: 0 when KIND is one of the |-joined LIST.
spool_kind_in() { [[ -n "${2:-}" && "|$1|" == *"|$2|"* ]]; }

# The clock the legacy cutoff reads (FR-004), as ISO-8601 UTC. SPOOL_NOW pins
# it (tests set it, so CI never turns red at the cutoff on its own); it takes
# 2026-10-02T12:00:00Z or epoch seconds. Fork-free.
spl_now_var() {  # VAR
  local _n="${SPOOL_NOW:-}"
  if [ -z "$_n" ]; then
    TZ=UTC printf -v _n '%(%Y-%m-%dT%H:%M:%SZ)T' -1
  elif [[ "$_n" =~ ^[0-9]+$ ]]; then
    TZ=UTC printf -v _n '%(%Y-%m-%dT%H:%M:%SZ)T' "$_n"
  fi
  printf -v "$1" '%s' "$_n"
}

# 0 while the legacy form is still accepted on a write path (now <= cutoff).
spl_legacy_id_ok() {
  local _now
  spl_now_var _now
  ! [[ "$_now" > "$SPOOL_LEGACY_ID_UNTIL" ]]
}

# 0 when ID has the legacy shape (CLE-07, HUM-17, ORC-1), else 1.
spl_is_legacy_id() {  # ID
  [[ "${1:-}" =~ ^[A-Z]{2,4}-[0-9]+$ ]]
}

# The new id a legacy id was renamed to (specs/061 §5: the alias table
# $SPOOL_ROOT/agent-id-aliases.tsv, old<TAB>new<TAB>kind<TAB>box<TAB>mapped-utc,
# keyed (old, box) as the Go cmd/spool reader). ID@<box> picks that box's row;
# a bare ID resolves only when exactly one row names it. Else ID itself.
spl_agent_id_resolve() {  # ID[@BOX]
  local id="${1:-}" box="" old new _k b _r hit="" n=0 f="${SPOOL_ROOT:-/var/spool-hub}/agent-id-aliases.tsv"
  case "$id" in *@*) box="${id#*@}"; id="${id%%@*}" ;; esac
  if spl_is_legacy_id "$id" && [ -r "$f" ]; then
    while IFS=$'\t' read -r old new _k b _r; do
      [ "$old" = "$id" ] && [[ "$new" =~ ^${SPOOL_AGENT_ID_NEW_RX}$ ]] || continue
      [ -z "$box" ] || [ "$b" = "$box" ] || continue
      hit="$new"; n=$((n + 1))
    done < "$f"
    [ "$n" = 1 ] && { printf '%s' "$hit"; return 0; }
  fi
  printf '%s' "$id"
}

# 0 when agent id ID may be used on a write path, else 1 with the FR-003
# reason on stderr: the new form always, the legacy form until the cutoff.
_spl_id_write_ok() {  # ID
  spl_is_legacy_id "$1" || return 0
  spl_legacy_id_ok && return 0
  local to
  to="$(spl_agent_id_resolve "$1")"
  [ "$to" = "$1" ] && to="c-0NN"
  echo "spool-env: $1 is retired as an id; use ${to} (legacy ids ended ${SPOOL_LEGACY_ID_UNTIL}, specs/061)" >&2
  return 1
}

# 0 when ID is an agent id: c-004, or (until the cutoff) a legacy agent id.
# HUM-/GST-/BOX- are participants, never agents.
spl_is_agent_id() {  # ID
  local id="${1:-}"
  [[ "$id" =~ ^${SPOOL_AGENT_ID_NEW_RX}$ ]] && { [ "${id#?-}" != 000 ]; return; }
  spl_is_legacy_id "$id" || return 1
  case "${id%%-*}" in HUM|GST|BOX) return 1 ;; esac
  _spl_id_write_ok "$id"
}

# 0 when ID is any participant: an agent id (as spl_is_agent_id), or
# HUM-/GST-/BOX-NN, which 061 leaves unchanged.
spl_is_participant_id() {  # ID
  local id="${1:-}"
  [[ "$id" =~ $SPOOL_ID_RE ]] || return 1
  case "${id%%-*}" in HUM|GST|BOX) return 0 ;; esac
  _spl_id_write_ok "$id"
}

# The kind an agent id belongs to, by its letter (new) or prefix (legacy).
spl_kind_of_agent_id() {  # ID -> KIND
  case "${1:-}" in
    c-*|CLE-*) printf 'claude' ;;
    g-*|GRK-*) printf 'grok' ;;
    a-*|AGY-*) printf 'agy' ;;
    q-*|QWN-*) printf 'qwen' ;;
    m-*)       printf 'mistral' ;;
    o-*)       printf 'codex' ;;
    *) return 1 ;;
  esac
}

# The role seats (spec 058 3.0: 001 the orchestrator, 002 / 003 the master and
# failover dispatchers) in the letter of the vendor that runs them (SPL-1685,
# owner t1 ee1e58d5: c-001 run by Grok is g-001). The ONE list: awk, jq and
# grep callers take SPL_ROLE_SEAT_RX, bash callers spl_is_role_seat.
SPL_ROLE_SEAT_RX='[acgmoqu]-00[1-3]'

# 0 when ID (an "@<box>" allowed) is a role seat in any vendor letter, or its
# legacy form (CLE-001, specs/061) that queued mail and old journals still carry.
spl_is_role_seat() {  # ID
  local id="${1:-}"
  [[ "$id" =~ ^${SPL_ROLE_SEAT_RX}(@[A-Za-z0-9._-]+)?$ ]] && return 0
  [[ "$id" =~ ^(CLE|GRK|AGY|QWN)-00[1-3](@[A-Za-z0-9._-]+)?$ ]]
}

# The record of the work window that closed lane ID (spec 166 B10, written by
# do_spl_work_window_lanes), under <ID> or <ID>@<box>; rc 1 = none. Its pane
# stays open and runs a sleep, so a pane with this record proves no agent.
spool_window_held() {  # ID -> the record's path
  local f
  for f in "$SPOOL_ROOT/$1/lifetime/work-window-held" "$SPOOL_ROOT/$1"@*/lifetime/work-window-held; do
    [ ! -f "$f" ] || { printf '%s' "$f"; return 0; }
  done
  return 1
}

# The seat number of a role seat id (c-001@box-a -> 001); rc 1 for any other id.
spl_role_seat_num() {  # ID -> NNN
  spl_is_role_seat "${1:-}" || return 1
  local id="${1%%@*}"
  printf '%s' "${id#*-}"
}

# The role seat id KIND runs seat N as: claude 1 -> c-001, grok 2 -> g-002.
spl_role_seat_id() {  # KIND N -> ID
  local l n="${2:-}"
  case "${1:-}" in
    claude) l=c ;; grok) l=g ;; agy) l=a ;; mistral) l=m ;; qwen) l=q ;; *) return 1 ;;
  esac
  [[ "$n" =~ ^0*[1-3]$ ]] || return 1
  printf '%s-%03d' "$l" "$((10#$n))"
}

# The vendor that runs the role seats (SPL-1695, owner: "Keep the hardcoded
# 001, 002 and 003 numbers. The vendor letter ... is a parameter and can be
# switched"): SPL_ROLE_VENDOR, else ROTATE_ROLE_VENDOR (environment, else
# <spool root>/dispatch/rotate.conf, the switch the rotation reads), else claude.
spl_role_vendor() {  # -> KIND
  local v="${SPL_ROLE_VENDOR:-${ROTATE_ROLE_VENDOR:-}}"
  [[ -n "$v" ]] || v="$(sed -n 's/^ROTATE_ROLE_VENDOR=\([a-z]*\)$/\1/p' \
    "${LEASE_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/rotate.conf" 2>/dev/null | tail -1)"
  case "$v" in claude|grok|agy|mistral|qwen) printf '%s' "$v" ;; *) printf 'claude' ;; esac
}

# The id that runs role seat N (1 the orchestrator, 2 the master, 3 the
# failover dispatcher) on this machine, for every default that used to say
# c-00N: LEASE_ORCH / LEASE_MASTER / LEASE_FAILOVER (environment, else
# lease.conf; a seat switch flips it) when it names seat N, else seat N in
# spl_role_vendor's letter. rc 1 for any N but 1-3.
spl_role_seat() {  # N -> ID
  local n keys=(ORCH MASTER FAILOVER) key v
  [[ "${1:-}" =~ ^0*([1-3])$ ]] || return 1
  n="${BASH_REMATCH[1]}"; key="LEASE_${keys[n-1]}"; v="${!key:-}"
  [[ -n "$v" ]] || v="$(sed -n "s/^$key=//p" \
    "${LEASE_CONF:-${LEASE_DIR:-${SPOOL_ROOT:-/var/spool-hub}/dispatch}/lease.conf}" 2>/dev/null | tail -1)"
  v="${v%%@*}"
  if [[ "$(spl_role_seat_num "$v" 2>/dev/null)" == "00$n" ]]; then printf '%s' "$v"; return 0; fi
  spl_role_seat_id "$(spl_role_vendor)" "$n"
}

# Every id of role seat ID's number, one per vendor letter (c-001 -> a-001
# c-001 g-001 m-001 q-001): the names a vendor switch links to the live seat.
spl_role_seat_ids() {  # ID
  local n l
  n="$(spl_role_seat_num "${1:-}")" || return 1
  for l in a c g m q; do printf '%s-%s\n' "$l" "$n"; done
}

# The kinds this feature can launch, and the legacy id prefix each one owns.
# mistral has none (spec 110 3.1: no MST- is ever minted): nothing, rc 1.
spool_prefix_of_kind() {  # KIND -> PREFIX
  case "${1:-}" in
    claude) printf 'CLE' ;;
    grok)   printf 'GRK' ;;
    agy)    printf 'AGY' ;;
    qwen)   printf 'QWN' ;;
    *) return 1 ;;
  esac
}

# 0 when ID is a valid spool agent id (identity-routing §2), else 1 with the
# reason on stderr.
spool_valid_id() {  # ID
  local id="${1:-}"
  if ! [[ "$id" =~ $SPOOL_ID_RE ]]; then
    echo "spool-env: '${id}' is not a spool agent id (want ${SPOOL_ID_RE})" >&2
    return 1
  fi
  if [ "${id%%-*}" = BOX ]; then
    echo "spool-env: '${id}' uses the forbidden prefix BOX (identity-routing §2)" >&2
    return 1
  fi
  spl_is_participant_id "$id"
}

# SPOOL_FLEET_ENV / SPOOL_FLEET_TENANT (specs/058 N1): the hub env + tenant
# whose desk relays a send to an agent on another machine of the fleet.
# SPOOL_DIR_LAYOUT=qualified (specs/058 6): new mailboxes are <ID>@<box>.
# SPOOL_BOX_TAG: the <ID>@<tag> display tag. A cron job and an @reboot restore
# read no profile, so the tag lives here too, or they name windows bare.
# SPOOL_DESK_USER (spec 069 section 8.3): the OS user whose home holds the
# desks and who runs their sidecars; unset = SPOOL_BOX_USER, as before.
# SPL_WS_BASE, SPOOL_TMUX_SOCKET, SPOOL_FLEET_ROOT, SPL_GO_BIN (SPL-7870): a
# fleet box with its own layout; the desk actions read them with
# spl_box_env_apply (lib/bash/funcs/spl-box-env-apply.func.sh).
# SPOOL_GIT_USER (SPL-8469): the OS user that holds the box's push credential
# and so runs every git and push command of a seed; unset = SPOOL_BOX_USER.
SPOOL_BOX_ENV_KEYS="SPOOL_GIT_USER SPOOL_AGENT_USER SPOOL_RUN_AS_AGENT CLAUDE_BIN GROK_BIN AGY_BIN QWEN_BIN MISTRAL_BIN CODEX_BIN SPOOL_AGENT_ID_RANGE SPOOL_DESK_BOX SPOOL_FLEET_ENV SPOOL_FLEET_TENANT SPOOL_DIR_LAYOUT SPOOL_BOX_TAG SPOOL_LOGIN_PEERS SPOOL_DESK_USER SPL_WS_BASE SPOOL_TMUX_SOCKET SPOOL_FLEET_ROOT SPL_GO_BIN SPOOL_SHARED_BIN"

# Fill each unset SPOOL_BOX_ENV_KEYS variable from the box config.
_spool_box_env_load() {
  local f="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}" k v
  [ -r "$f" ] || return 0
  while IFS='=' read -r k v || [ -n "$k" ]; do
    case " $SPOOL_BOX_ENV_KEYS " in *" $k "*) ;; *) continue ;; esac
    [ -n "${!k:-}" ] && continue
    v="${v%$'\r'}"; v="${v#\"}"; v="${v%\"}"; v="${v#\'}"; v="${v%\'}"
    printf -v "$k" '%s' "$v"
  done <"$f"
}

_spool_home_of() {  # USER
  getent passwd "$1" 2>/dev/null | cut -d: -f6
}

_spool_feature_dir() {
  cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd
}

# spool_desk_user: the OS user that owns the desks (spec 069 section 8.3).
# SPOOL_DESK_USER (environment, else the box config), else SPOOL_BOX_USER,
# so an unset key keeps the desks where they are today. After spool_env_resolve.
spool_desk_user() {
  printf '%s' "${SPOOL_DESK_USER:-$SPOOL_BOX_USER}"
}

# spool_git_user: the OS user a seed's git, push, dev-guide ack and
# review-ready run as (SPL-8469): SPOOL_GIT_USER (environment, else the box
# config), else SPOOL_BOX_USER. The value lands in `sudo -u` lines, so
# anything but a POSIX user name fails non-zero, prints nothing and says why
# on one stderr line (SPL-8515). After spool_env_resolve.
spool_git_user() {
  local u="${SPOOL_GIT_USER:-}"
  [ -n "$u" ] || { printf '%s' "${SPOOL_BOX_USER:-}"; return 0; }
  if ! [[ "$u" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
    printf 'spool-env: SPOOL_GIT_USER=%q is not an OS user name (want ^[a-z_][a-z0-9_-]{0,31}$)\n' "$u" >&2
    return 1
  fi
  printf '%s' "$u"
}

# spool_desk_state ENV: the desk user's cloud state root for ENV,
# <home from getent>/.local/share/<org>-<app>/cloud/<env>; the desks are
# <root>/desk/<workspace>/<desk id>. <org>-<app> is this checkout's orc dir
# name less -orc. Non-zero, nothing printed, when the user has no home.
spool_desk_state() {  # ENV
  local u h oa
  u="$(spool_desk_user)"; h="$(_spool_home_of "$u")"
  [ -n "$h" ] || { echo "spool-env: desk user '$u' has no home (getent passwd)" >&2; return 1; }
  oa="$(basename "$(cd "$(_spool_feature_dir)/../../../.." && pwd)")"
  printf '%s/.local/share/%s/cloud/%s' "$h" "${oa%-orc}" "${1:?spool_desk_state: ENV}"
}

# The test guard (CLE-77923). A test harness sets SPOOL_TEST=1; under it the
# LIVE spool root is refused outright and every leg that leaves the sandbox is
# off by default: no tmux poke unless the test names its own socket, no hub
# relay unless it names SPOOL_FLEET_RELAY_CMD. responder-run.tst.sh isolated
# SPL_STATE_DIR but not the spool root, and every pre-push run filed its
# fixtures (t-aaa, t-bbb, t-ddd) into the orchestrator's real inbox and rang
# its real pane. SPOOL_LIVE_ROOT exists for the guard's own test, which cannot
# aim at the real root to prove the refusal. A refusal is also appended to
# SPOOL_TEST_GUARD_LOG: callers often send 2>/dev/null, and a refusal nobody
# sees cannot fail a sweep.
spool_test_guard() {
  [ "${SPOOL_TEST:-}" = 1 ] || return 0
  local live="${SPOOL_LIVE_ROOT:-/var/spool-hub}" rr lr
  rr="$(readlink -m -- "${SPOOL_ROOT:-$live}")"; lr="$(readlink -m -- "$live")"
  if [ "$rr" = "$lr" ]; then
    local msg="spool-env: REFUSED: SPOOL_TEST=1 and SPOOL_ROOT is the live root (${lr}); a test must give its own SPOOL_ROOT"
    echo "$msg" >&2
    [ -n "${SPOOL_TEST_GUARD_LOG:-}" ] && printf '%s (%s)\n' "$msg" "${0##*/}" >>"$SPOOL_TEST_GUARD_LOG"
    return 96
  fi
  SPOOL_TMUX_SOCKET="${SPOOL_TMUX_SOCKET:-$rr/.spool-test-no-tmux.sock}"
  [ -n "${SPOOL_FLEET_RELAY_CMD:-}" ] || SPOOL_FLEET_RELAY=0
  export SPOOL_TMUX_SOCKET SPOOL_FLEET_RELAY
  return 0
}

# SPL-4566: a loop a test started ends with that test. test-lib.inc.sh exports
# SPL_TEST_OWNER=<pid>:<start time> (field 22 of /proc/<pid>/stat) of the test
# shell; the lease and watchdog loops call this every tick and end when it
# returns 0. On sat on 2026-10-30, 4 loops of two killed tests ran 5 days with
# ppid 1: the EXIT trap that stops them never runs on a SIGKILL. Unset (every
# live loop) -> 1, never gone. A dead pid, a reused pid (another start time)
# or a garbled value -> 0. /proc/<pid>/stat is readable for any user's process.
spl_test_owner_gone() {
  local o="${SPL_TEST_OWNER:-}" pid st
  [ -n "$o" ] || return 1
  pid="${o%%:*}"; st="${o#*:}"
  case "$pid" in ''|*[!0-9]*) return 0 ;; esac
  [ "$st" = "$(awk '{ sub(/^.*\) /, ""); print $20 }' "/proc/$pid/stat" 2>/dev/null)" ] && return 1
  return 0
}

# SPL-1713: the live spool root, reached from a test or a hand-typed shell.
# On 2026-10-13 a lane pasted test lines into `sudo -u <box user> bash -c '.
# <worktree>/.../spool-env.inc.sh; spool_env_resolve; printf ... >
# "$SPOOL_ROOT/dispatch/lease.conf"'`: with no sandbox SPOOL_ROOT became the
# live root, lease.conf was cut to 3 lines and then removed. Refused (96)
# when SPOOL_ROOT is the live root and
#   - a test file is on the call stack, or the test lib (t_sandbox) is loaded:
#     a test outside its sandbox, or
#   - the shell runs no script file ($0 is a bare shell: bash -c / -s / a
#     prompt) and this lib was loaded from a lane worktree (<repo>-wt/<id>).
# A real caller of that second shape says so with SPOOL_LIVE_OK=1.
spool_live_root_guard() {
  [ "${SPOOL_LIVE_OK:-}" = 1 ] && return 0
  local live="${SPOOL_LIVE_ROOT:-/var/spool-hub}" rr lr src why=""
  rr="$(readlink -m -- "${SPOOL_ROOT:-$live}")"; lr="$(readlink -m -- "$live")"
  [ "$rr" = "$lr" ] || return 0
  for src in "${BASH_SOURCE[@]}" "$0"; do
    case "$src" in */tests/*) why="a test file is on the call stack ($src)"; break ;; esac
  done
  [ -z "$why" ] && declare -F t_sandbox >/dev/null && why="the test lib is loaded (t_sandbox), but SPOOL_ROOT is not its sandbox"
  if [ -z "$why" ] && [ ! -f "$0" ]; then
    case "$(readlink -m -- "${BASH_SOURCE[0]}")" in
      *-wt/*) why="a hand-typed shell ($0) loaded this lib from a lane worktree" ;;
    esac
  fi
  [ -n "$why" ] || return 0
  echo "spool-env: REFUSED: SPOOL_ROOT is the live root ($lr) and $why; run the test file whole (its sandbox), or set SPOOL_LIVE_OK=1 if the live root is meant" >&2
  return 96
}

# Spec 027 row 5 (perf p7-05): a short `spool` CLI call runs on one P. Go
# starts a P per core and a 50 ms call pays for them: GOMAXPROCS=1 cut `spool
# send` 41 -> 31 ms CPU and `spool recv` 29 -> 20 ms (median, n=20, 2026-11-13).
# Set on that one exec only, never exported: `go test` and the hub keep every
# core. A caller's own GOMAXPROCS wins. Long-running calls (`hub-run` in
# spool-harness.sh) do not use these.
spool_cli() { GOMAXPROCS="${GOMAXPROCS:-1}" "$SPOOL_BIN" "$@"; }
# The same under timeout(1), which execs its command and so cannot run spool_cli.
spool_cli_timeout() {  # SECS ARGS...
  local secs="$1"; shift
  GOMAXPROCS="${GOMAXPROCS:-1}" timeout "$secs" "$SPOOL_BIN" "$@"
}

# Close every fd above 2 of the calling (sub)shell except the KEEP ones. A
# detached `( ... ) </dev/null >/dev/null 2>&1 &` is a fork, not an exec, so
# it keeps every other fd of its parent: among them the copy of stderr bash
# holds on fd 10+ while it runs `$(fn 2>/dev/null)`. A refresh that keeps it
# holds a caller's `2>&1 | tail -1` pipe open until it ends: spool-send.sh
# returned in ms and its caller waited minutes (SPL-7018, n=3 on 2026-12-01).
# Call it first thing in the detached subshell.
spool_close_fds() {  # [KEEP_FD ...]
  local p fd k
  for p in /proc/"$BASHPID"/fd/*; do
    fd="${p##*/}"
    [[ "$fd" =~ ^[0-9]+$ ]] && [ "$fd" -gt 2 ] || continue
    for k in "$@"; do [ "$fd" = "$k" ] && continue 2; done
    eval "exec $fd>&-"
  done
}

# SPL-8622: a seat's CLI runs behind `su --pty - <agent user>`, and a login
# shell starts with a clean environment: SPOOL_BOX_USER and SPOOL_TMUX_SOCKET
# never reach the seat. The stat of the spool root below then guesses the box
# user; on a box where that root is not the box user's (root-owned, another
# user's) it guessed the caller itself, its own empty tmux, and every send from
# the seat was refused ("tmux, in no pane of its own"). The launch line carries
# both under seat names (SPOOL_SEAT_BOX_USER, SPOOL_SEAT_TMUX_SOCKET; not the
# real names, which would beat a test's sandbox socket in every SPOOL_TEST=1
# suite run from a seat); a seat started before that still has its
# <KIND>_TMUX_SOCK; the box user is the owner of that socket's directory (the
# socket itself sits in a 0700 dir the agent user cannot stat). Fills only what
# is empty, and never under SPOOL_TEST=1.
_spool_seat_tmux_env() {
  [ "${SPOOL_TEST:-}" = 1 ] && return 0
  local sock="${SPOOL_SEAT_TMUX_SOCKET:-}" u="${SPOOL_SEAT_BOX_USER:-}" v
  if [ -z "$sock" ]; then
    for v in $(compgen -v | grep -E '^[A-Z]+_TMUX_SOCK$'); do
      [ -n "${!v:-}" ] && { sock="${!v}"; break; }
    done
  fi
  if [ -z "$u" ] && [ -n "$sock" ]; then
    u="$(stat -c %U "${sock%/*}" 2>/dev/null || true)"
    case "$u" in root|UNKNOWN) u="" ;; esac
  fi
  [ -n "${SPOOL_BOX_USER:-}" ] || SPOOL_BOX_USER="$u"
  [ -n "${SPOOL_TMUX_SOCKET:-}" ] || SPOOL_TMUX_SOCKET="$sock"
  return 0
}

spool_env_resolve() {
  # exit, not return: callers source this and run unchecked, so a refusal that
  # returned would fall through to the send it exists to stop.
  spool_test_guard || exit 96
  spool_live_root_guard || exit 96
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
  _spool_box_env_load
  _spool_seat_tmux_env
  # Not $SUDO_USER: under `sudo -u <box user>` that names the CALLER, and an
  # agent calling spool-send.sh as itself would ring its own (empty) tmux.
  # The desk sidecar (spl-desk-up, spl-desk-rebox) runs with SPOOL_ROOT = the
  # desk spool, owned by the DESK user (spec 069 8.3), and is given the box's
  # fleet root as SPOOL_FLEET_ROOT. The agents' panes are on the box user's
  # tmux, so the box user is the fleet root's owner. Read from the desk spool
  # it was the desk user: on a box whose desks moved to that user, every desk
  # poke looked in the desk user's tmux, found no pane, and a seat never saw
  # a post in its own topic (SPL-5609).
  if [ -z "${SPOOL_BOX_USER:-}" ]; then
    local _bu_root="$SPOOL_ROOT"
    [ -n "${SPOOL_FLEET_ROOT:-}" ] && [ -d "$SPOOL_FLEET_ROOT" ] && _bu_root="$SPOOL_FLEET_ROOT"
    SPOOL_BOX_USER="$(stat -c %U "$_bu_root" 2>/dev/null || true)"
    case "$SPOOL_BOX_USER" in ''|root|UNKNOWN) SPOOL_BOX_USER="$(id -un)" ;; esac
  fi
  SPOOL_AGENT_USER="${SPOOL_AGENT_USER:-$SPOOL_BOX_USER}"
  SPOOL_RUN_AS_AGENT="${SPOOL_RUN_AS_AGENT:-su-dash}"
  if [ -z "${SPOOL_TMUX_SOCKET:-}" ]; then
    SPOOL_TMUX_SOCKET="/tmp/tmux-$(id -u "$SPOOL_BOX_USER" 2>/dev/null || id -u)/default"
  fi
  SPOOL_TMUX_SIZE="${SPOOL_TMUX_SIZE:-200x50}"
  SPOOL_BOX_TAG="${SPOOL_BOX_TAG:-}"
  SPOOL_ORCHESTRATOR_ID="${SPOOL_ORCHESTRATOR_ID:-$(spl_role_seat 1)}"
  SPOOL_FEATURE_DIR="$(_spool_feature_dir)"
  # the box's one spool binary (SPL-9202, spec 058 section 11.7)
  if [ -z "${SPOOL_BIN:-}" ] && [ -n "${SPOOL_SHARED_BIN:-}" ]; then
    if [ -x "$SPOOL_SHARED_BIN" ]; then SPOOL_BIN="$SPOOL_SHARED_BIN"
    else echo "spool-env: WARN SPOOL_SHARED_BIN of the box config is not executable: $SPOOL_SHARED_BIN" >&2; fi
  fi
  if [ -z "${SPOOL_BIN:-}" ]; then
    # <repo>/csi-spl-orc/src/bash/features/spawn-agents -> <repo>
    local repo built
    repo="$(cd "$SPOOL_FEATURE_DIR/../../../../.." && pwd)"
    built="$repo/csi-spl-api/src/go/spool-hub-api/bin/spool"
    if [ -x "$built" ] && ! _spool_bin_stale "$repo" "$built"; then SPOOL_BIN="$built"
    else SPOOL_BIN="$(_spool_bin_fallback "$built")"
    fi
  fi

  # specs/028 FR-005: the box's own renderer, unless the operator names another
  # one or turns the terminal leg off. Not exported here - spool-harness.sh
  # decides which processes get it (the agent session and its hub-run sidecar).
  if [ -z "${SPOOL_NOTIFY_CMD:-}" ] && [ -x "$SPOOL_FEATURE_DIR/scripts/spool-notify.sh" ]; then
    SPOOL_NOTIFY_CMD="$SPOOL_FEATURE_DIR/scripts/spool-notify.sh"
  fi
  SPOOL_NOTIFY_CMD="${SPOOL_NOTIFY_CMD:-}"

  # The CLI paths cost a getent (SPOOL_AGENT_HOME) and, when no build output
  # exists, a `command -v` - and the notifier, the one caller on a latency
  # budget, never launches a CLI. It asks for them to be skipped (CLE-3435).
  # Opt-OUT, not opt-in: a caller that forgets gets the full resolve, which is
  # the safe direction.
  [ "${SPOOL_ENV_NO_BINS:-}" = 1 ] && { export SPOOL_ROOT; return 0; }

  spool_resolve_bins
  export SPOOL_ROOT
}

# CLAUDE_BIN GROK_BIN AGY_BIN QWEN_BIN MISTRAL_BIN CODEX_BIN, each unless already set:
# <agent home>/.local/bin/<cli> when it exists, else the bare name (resolved on
# the agent user's PATH when spool-harness.sh runs it). Needs SPOOL_AGENT_USER.
spool_resolve_bins() {
  SPOOL_AGENT_HOME="$(_spool_home_of "$SPOOL_AGENT_USER")"
  local cli var
  # mistral's binary is vibe (spec 110 2.1); the variable keeps the kind's name.
  for cli in claude grok agy qwen vibe codex; do
    var="$(printf '%s' "$cli" | tr '[:lower:]' '[:upper:]')_BIN"
    [ "$cli" = vibe ] && var=MISTRAL_BIN
    if [ -z "${!var:-}" ]; then
      if [ -n "$SPOOL_AGENT_HOME" ] && [ -x "$SPOOL_AGENT_HOME/.local/bin/$cli" ]; then
        printf -v "$var" '%s' "$SPOOL_AGENT_HOME/.local/bin/$cli"
      else
        printf -v "$var" '%s' "$cli"
      fi
    fi
  done
}

# The Codex login marker, relative to the agent user's home (spec 161 2.2):
# SPOOL_CODEX_AUTH_MARKER, else the cnf env.box.agent_split.auth_marker.codex
# of this checkout, else .codex/auth.json (the subscription login the Codex
# CLI writes with cli_auth_credentials_store = "file"). Codex is off on a box
# until that file exists: no lane is placed there and spawn-codex.sh refuses.
spool_codex_auth_marker() { spool_auth_marker codex "${SPOOL_CODEX_AUTH_MARKER:-}"; }

# The login file of KIND (grok, codex), relative to the agent user's home:
# OVERRIDE, else the cnf's auth_marker.<kind>, else .<kind>/auth.json.
spool_auth_marker() {  # KIND [OVERRIDE]
  local cnf m
  if [ -n "${2:-}" ]; then printf '%s' "$2"; return 0; fi
  cnf="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../../../csi-spl-cnf/csi-spl/all.env.yaml"
  [ -r "$cnf" ] && m="$(awk -v k="$1" '
    /^[[:space:]]*auth_marker:[[:space:]]*$/ { match($0, /^[[:space:]]*/); ind = RLENGTH; on = 1; next }
    on { match($0, /^[[:space:]]*/); if (RLENGTH <= ind && $0 ~ /[^[:space:]]/) exit }
    on && $1 == k ":" { sub(/^[^:]*:[[:space:]]*/, ""); sub(/[[:space:]]*(#.*)?$/, ""); gsub(/["'\'']/, ""); print; exit }
  ' "$cnf")"
  printf '%s' "${m:-.$1/auth.json}"
}

# The kinds a lane is spawned as, one launcher scripts/spawn-<kind>.sh each:
# the ONE list spawn-window.sh and both sides of spawn-remote.sh check, so the
# remote path cannot drift from the local one again (SPL-5343: spawn-remote
# lacked codex, and a codex row placed on another box failed "bad kind codex").
SPOOL_SPAWN_KINDS='claude grok agy qwen mistral codex'
# 0 when $1 is one of SPOOL_SPAWN_KINDS.
spool_spawn_kind_ok() { [[ "${1:-}" =~ ^[a-z]+$ && " $SPOOL_SPAWN_KINDS " == *" $1 "* ]]; }

# The agy login test as one line of sh, from agy-login.inc.sh beside this file.
spool_agy_login_probe() {
  # shellcheck source=agy-login.inc.sh
  . "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/agy-login.inc.sh" && spool_agy_login_sh || echo false
}

# The vendor kinds THIS box can start (SPL-1649): one comma-separated line of
# claude grok agy qwen mistral codex, each whose *_BIN `command -v` finds as the
# agent user in its login shell - the way spool-harness.sh execs it, so a CLI
# only the box user has does not count; codex, agy and grok also need their
# login. "" = measured, none. Exit 1 = the hop
# to the agent user failed: unknown, never "none". Before it, a lane placed on
# a box without agy ended in `agent command 'agy' not found` and three
# watchdog restarts. SPOOL_VENDOR_CLIS_CMD replaces the probe (tests). Read by
# spawn-window.sh (placement), do_spl_box_pick, gc-session.sh (without the
# vendor, its fallback), the placer's agy hold and the lane map's BOX-0 load
# row (cli=), which tells the other boxes.
spool_vendor_clis() {
  if [ -n "${SPOOL_VENDOR_CLIS_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $SPOOL_VENDOR_CLIS_CMD; return
  fi
  (
    [ -n "${SPOOL_AGENT_USER:-}" ] || SPOOL_ENV_NO_BINS=1 spool_env_resolve
    SPOOL_RUN_AS_AGENT="${SPOOL_RUN_AS_AGENT:-su-dash}"
    spool_resolve_bins
    probe=""
    for kind in $SPOOL_SPAWN_KINDS; do
      var="$(printf '%s' "$kind" | tr '[:lower:]' '[:upper:]')_BIN"
      probe+="command -v $(printf '%q' "${!var}") >/dev/null 2>&1 "
      # codex counts only with its subscription login (spool_codex_auth_marker).
      [ "$kind" != codex ] || probe+="&& test -f \"\$HOME\"/$(printf '%q' "$(spool_codex_auth_marker)") "
      # grok too (spool_auth_marker), and an empty file is no login: a review
      # seat was started on a box with the program and no login (SPL-7935).
      [ "$kind" != grok ] || probe+="&& test -s \"\$HOME\"/$(printf '%q' "$(spool_auth_marker grok "${SPOOL_GROK_AUTH_MARKER:-}")") "
      # agy counts only with its login too, either form (agy-login.inc.sh):
      # without one a lane sits at agy's login screen (SPL-5078, SPL-7886).
      [ "$kind" != agy ] || probe+="&& { $(spool_agy_login_probe); } >/dev/null "
      probe+="&& echo $kind; "
    done
    out="$(spool_agent_exec "${probe}echo spool-clis-end" </dev/null 2>/dev/null)" || true
    [[ "$out" == *spool-clis-end* ]] || exit 1
    grep -xE "${SPOOL_SPAWN_KINDS// /|}" <<<"$out" | paste -sd, -
  )
}

# 0 when THIS box can start a codex lane: the agent user finds CODEX_BIN and
# has the login marker (spool_vendor_clis lists codex). Else 1, with the one
# refusal line on stderr: codex stays off until the owner's subscription
# login is on the box (owner HUM-10 msg 9c70e4f7, 2026-11-03; spec 161).
# spawn-window.sh asks it before any claim or window, spawn-codex.sh and
# restore-codex.sh before any launch.
spool_codex_ready() {  # [ID]
  local clis
  clis="$(spool_vendor_clis 2>/dev/null)" && [[ ",${clis}," == *",codex,"* ]] && return 0
  echo "REFUSED ${1:-codex}: codex is off on this box: the agent user ${SPOOL_AGENT_USER:-?} has no codex CLI (${CODEX_BIN:-codex}) or no login (~/$(spool_codex_auth_marker)); it stays off until the owner's subscription login is on the box (spec 161). Nothing was started." >&2
  return 1
}

# The tmux command, hopping to the socket owner when this is someone else.
# -u: without a UTF-8 locale (cron, a sudo hop with no LANG) tmux prints TAB
# and non-ASCII in -F output as "_".
spool_tmux_argv() {
  SPOOL_TM=(tmux -u -S "$SPOOL_TMUX_SOCKET")
  [ "$(id -un)" = "$SPOOL_BOX_USER" ] || SPOOL_TM=(sudo -u "$SPOOL_BOX_USER" tmux -u -S "$SPOOL_TMUX_SOCKET")
}

# The widest attached client, else SPOOL_TMUX_SIZE: a window created with no
# client attached otherwise gets tmux's 80x24 and the CLI wraps there for good.
spool_tmux_default_size() {
  local w h bw=0 best="" dflt="$SPOOL_TMUX_SIZE"
  [[ "$dflt" =~ ^[0-9]+x[0-9]+$ ]] || dflt=200x50
  spool_tmux_argv
  while IFS=x read -r w h; do
    [[ "$w" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ ]] || continue
    if [ "$w" -gt "$bw" ]; then bw="$w"; best="${w}x${h}"; fi
  done < <("${SPOOL_TM[@]}" list-clients -F '#{client_width}x#{client_height}' 2>/dev/null)
  printf '%s' "${best:-$dflt}"
}

# The spool binary the AGENT USER can run, for the seed it reads (c-908 msg
# 22a471ef). SPOOL_BIN is the spawner's: under its home (.local 0700) it is
# rc 126 for an agent user that differs. Resolved AS the agent user, because
# its PATH is what runs the seed's recv line; no answer (no sudo, no such
# user) keeps SPOOL_BIN unless it sits in the spawner's home, then bare
# `spool`. Guard: tests/test-seed-spool-bin.sh.
spool_agent_spool_bin() {
  local me b h
  me="$(id -un)"
  if [ "${SPOOL_AGENT_USER:-$me}" = "$me" ]; then printf '%s' "$SPOOL_BIN"; return 0; fi
  b="$(sudo -n -u "$SPOOL_AGENT_USER" bash -lc 'command -v spool' </dev/null 2>/dev/null | tail -n 1)"
  case "$b" in /*) printf '%s' "$b"; return 0 ;; esac
  for h in "$HOME" "$(_spool_home_of "$me")"; do
    case "$SPOOL_BIN" in "${h:-/nonexistent}"/*) printf 'spool'; return 0 ;; esac
  done
  printf '%s' "$SPOOL_BIN"
}

# ── Running a command as the agent user ─────────────────────────────────────
#   su-dash   sudo su --pty - <agent>  needs sudo to root
#   sudo-i    sudo -u <agent> -i bash  needs only `(<agent>) NOPASSWD`
#   same user: no hop; already root: su --pty - <agent>
#
# --pty, on a terminal only (ported from the frozen box engine, specs/048).
# `su -c` setsid()s its child, so a CLI started by plain `su - <agent> -c` has
# no controlling tty: a tmux split or resize never reaches it as SIGWINCH and it
# keeps drawing at the old width (the notice strip split into a live agent's
# window garbles every line). Off a terminal --pty is harmful: su turns every
# \n into \r\n and echoes piped stdin, so captured output is mangled.
# SPOOL_AGENT_PTY=1|0 overrides the terminal test (default auto); --tty builds
# the terminal form whatever fd 0/1 are (for the "resume with" hints).
# `sudo -u <agent> -i` needs no flag: sudo's own pty makes the CLI its
# foreground job.
spool_agent_argv() {  # [--tty]
  local pty=()
  case "${1:-}:${SPOOL_AGENT_PTY:-auto}" in
    --tty:*|*:1) pty=(--pty) ;;
    *:0) ;;
    *) if [ -t 0 ] && [ -t 1 ]; then pty=(--pty); fi ;;
  esac
  case "$SPOOL_RUN_AS_AGENT" in
    su-dash|sudo-i) ;;
    *) echo "spool-env: unknown SPOOL_RUN_AS_AGENT '${SPOOL_RUN_AS_AGENT}' (want su-dash or sudo-i)" >&2; return 2 ;;
  esac
  if [ "$(id -un)" = "$SPOOL_AGENT_USER" ]; then SPOOL_AGENT_ARGV=(bash -l); return 0; fi
  if [ "$(id -u)" = 0 ]; then SPOOL_AGENT_ARGV=(su "${pty[@]}" - "$SPOOL_AGENT_USER"); return 0; fi
  case "$SPOOL_RUN_AS_AGENT" in
    su-dash) SPOOL_AGENT_ARGV=(sudo su "${pty[@]}" - "$SPOOL_AGENT_USER") ;;
    sudo-i)  SPOOL_AGENT_ARGV=(sudo -u "$SPOOL_AGENT_USER" -i bash) ;;
  esac
}

# Run one command string as the agent user, in its login environment. `sudo
# -i` re-parses its arguments and would expand a literal `$` twice, so that
# form ships the command base64-encoded.
spool_agent_exec() {  # "<command string>"
  spool_agent_argv || return $?
  if [ "${SPOOL_AGENT_ARGV[0]}" = sudo ] && [ "${SPOOL_AGENT_ARGV[3]:-}" = -i ]; then
    local b64
    b64="$(printf '%s' "$1" | base64 | tr -d '\n')"
    "${SPOOL_AGENT_ARGV[@]}" -c "eval \"\`printf %s $b64 | base64 -d\`\""
  else
    "${SPOOL_AGENT_ARGV[@]}" -c "$1"
  fi
}

spool_agent_cmd_text() { spool_agent_argv --tty >/dev/null 2>&1 || return 0; printf '%s' "${SPOOL_AGENT_ARGV[*]}"; }

# The permission / autonomy flags of each harness: the ONE place they live
# (060 FR-061, 102 spec 9.2). Spawn, restore, chain, rotation and the lane
# restart take them from here; no launcher writes its own. claude and agy:
# --dangerously-skip-permissions (bypass, the fleet's only mode); grok: that
# name plus the explicit mode, so a spawn does not depend on its config.toml
# (measured grok 1.0.41: the pair parses); qwen: --yolo; mistral (vibe):
# --auto-approve (spec 110 3.3); codex: --dangerously-bypass-approvals-and-sandbox
# (spec 161 2.2, the Codex CLI reference: "Run every command without approvals
# or sandboxing"; its alias --yolo is not used).
spool_claude_perm_flags() {  # [KIND]   default claude
  case "${1:-claude}" in
    claude|agy) printf '%s' '--dangerously-skip-permissions' ;;
    grok)       printf '%s' '--dangerously-skip-permissions --permission-mode bypassPermissions' ;;
    qwen)       printf '%s' '--yolo' ;;
    mistral)    printf '%s' '--auto-approve' ;;
    codex)      printf '%s' '--dangerously-bypass-approvals-and-sandbox' ;;
    *) echo "spool-env: no permission flags for harness '${1}'" >&2; return 2 ;;
  esac
}

# A claude seat's extra launch flags (SPL-7686), e.g. an owner-Chrome seat's
# --mcp-config <file>: given once at the spawn (SPAWN_CLAUDE_EXTRA_FLAGS),
# recorded in <spool root>/<id>/lifetime/launch/extra-flags, and read back by the
# rotation (a SPAWN_REUSE_ID=1 spawn), restore-claude*.sh and the lane
# restart, so the seat comes back with them. They go after the permission
# flags and are split into words by the launch shell, so only an ALLOW-LIST
# passes, token by token: --mcp-config <absolute file> (or =<file>) and
# --strict-mcp-config. Anything else (--settings, --restricted, --bare, a
# permission flag, a bare --) could change the fleet's one permission mode
# (spool_claude_perm_flags) or skip its hooks: refused (R7 a-824 W2).
SPOOL_EXTRA_FLAGS_RX='^[A-Za-z0-9 ._/=@+-]{0,400}$'
SPOOL_EXTRA_FLAGS_PATH_RX='^/[A-Za-z0-9._/@+-]{1,300}$'

# spool_extra_flags_clean FLAGS: the allowed flags, one space between words
# (blank = nothing); exit 1, the reason on stderr, for anything else.
spool_extra_flags_clean() {  # FLAGS
  local -a w=()
  local i=0 t p
  [[ "$1" =~ $SPOOL_EXTRA_FLAGS_RX ]] || { echo "spool-env: extra flags '${1}' hold a character other than [A-Za-z0-9 ._/=@+-] (or are over 400)" >&2; return 1; }
  read -r -a w <<<"$1"
  while (( i < ${#w[@]} )); do
    t="${w[i]}" p=""
    case "$t" in
      --strict-mcp-config) ;;
      --mcp-config) i=$((i + 1)); p="${w[i]:-}" ;;
      --mcp-config=*) p="${t#--mcp-config=}" ;;
      *) echo "spool-env: extra flag '${t}' is not allowed: only --mcp-config <absolute file> and --strict-mcp-config (SPL-7686)" >&2; return 1 ;;
    esac
    if [ "$t" != --strict-mcp-config ] && [[ ! "$p" =~ $SPOOL_EXTRA_FLAGS_PATH_RX || "/$p/" == */../* ]]; then
      echo "spool-env: --mcp-config needs an absolute file path, got '${p}'" >&2; return 1
    fi
    i=$((i + 1))
  done
  printf '%s' "${w[*]}"
}

# The record lives in its own dir, lifetime/launch (0755, the box user's):
# lifetime/ itself is group-writable for the agents, so a record there could
# be replaced by any agent user.
spool_extra_flags_file() { printf '%s' "${SPOOL_ROOT}/$1/lifetime/launch/extra-flags"; }  # ID

# _spool_extra_flags_path_ok PATH KIND: PATH (file or dir) is no symlink, is
# owned by the box user or root, and is not group- or world-writable.
_spool_extra_flags_path_ok() {  # PATH KIND
  local own mode bu="${SPOOL_BOX_USER:-$(id -un)}"
  [ ! -L "$1" ] || { echo "spool-env: ${1} is a symlink" >&2; return 1; }
  own="$(stat -c %U "$1" 2>/dev/null)" mode="$(stat -c %a "$1" 2>/dev/null)"
  [ "$own" = "$bu" ] || [ "$own" = root ] || { echo "spool-env: ${1} is owned by '${own}', not the box user ${bu}" >&2; return 1; }
  [[ "$mode" =~ ^[0-7]+$ ]] && (( (8#$mode & 8#022) == 0 )) || { echo "spool-env: the ${2} ${1} is group- or world-writable (${mode})" >&2; return 1; }
}

# spool_extra_flags_read ID: the recorded flags, or nothing when there is no
# record. It counts only when the file and its dir pass
# _spool_extra_flags_path_ok and the file is a readable regular file of one
# line; else exit 1, the reason on stderr (R7 a-824 W1, W4): fail closed,
# never a start on a planted or half-read record. In a test the box user is
# the runner (tests/lib.inc.sh t_sandbox), so no carve-out is needed.
spool_extra_flags_read() {  # ID
  local f
  f="$(spool_extra_flags_file "$1")"
  [ -e "$f" ] || [ -L "$f" ] || return 0
  _spool_extra_flags_path_ok "${f%/*}" dir && _spool_extra_flags_path_ok "$f" file || return 1
  { [ -f "$f" ] && [ -r "$f" ]; } || { echo "spool-env: ${f} is not a readable regular file" >&2; return 1; }
  [ "$(wc -l < "$f")" -le 1 ] || { echo "spool-env: ${f} holds more than one line" >&2; return 1; }
  spool_extra_flags_clean "$(cat "$f")"
}

# The model syntax of spec 184 7.1.2: anything else never reaches a command
# line (no quote, no space, so the single quotes of spool_model_args hold).
SPOOL_MODEL_RX='^[A-Za-z0-9._:/-]{1,80}$'

# One map cell as the verb prints it: <vendor>:<kind or *>=<model or empty>.
SPOOL_MODEL_MAP_CELL_RX='[a-z]+:([a-z_]+|[*])=[A-Za-z0-9._:/-]{0,80}'
SPOOL_MODEL_MAP_LINE_RX="^SPAWN_MODEL_MAP=(${SPOOL_MODEL_MAP_CELL_RX}(,${SPOOL_MODEL_MAP_CELL_RX})*)?\$"

# The token burn's push.env path; in $(...) only: spl_run_paths sets SPL_*
# globals the caller must not get.
_spool_agent_model_hub_env() {
  local d="${TOKEN_BURN_STATE_DIR:-}"
  [ -n "$d" ] || [ -z "${SPL_VAR_APP_DIR:-}" ] || d="$SPL_VAR_APP_DIR/token-burn"
  if [ -z "$d" ]; then
    # shellcheck source=../../../../../lib/bash/funcs/spl-run-paths.func.sh
    . "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../../lib/bash/funcs/spl-run-paths.func.sh" &&
      spl_run_paths && d="${SPL_VAR_APP_DIR}/token-burn"
  fi
  printf '%s/push.env' "$d"
}

# spool_lane_foreign OWN [BRIEF] [LANE_DIR]: rc 0 when the lane is NOT of
# workspace OWN (push.env's SPOOL_TENANT), so our settings' models stay out of
# it (SPL-7771 W1): any of these names another workspace, or a `Workspace:`
# line cannot be read (never a guess): BRIEF, LANE_DIR/lifetime/brief.md,
# LANE_DIR/brief.md (the first with such a line), LANE_DIR/lifetime/issue-tenant,
# LANE_TENANT, SPOOL_TENANT. rc 1 = ours, also when none names one. A line
# naming t1 reads t1 (wr_tenant_of_brief answers nothing for it).
# Test: tests/test-spool-agent-model.sh (case 9)
spool_lane_foreign() {  # OWN [BRIEF] [LANE_DIR]
  local own="$1" b t d="${3:-}" head='^[-*_ >]*Workspace[*_ ]*:(.+)$'
  local -a named=("${LANE_TENANT:-}" "${SPOOL_TENANT:-}")
  declare -F wr_tenant_of_brief >/dev/null ||
    . "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/workspace-repo.inc.sh" 2>/dev/null || return 0
  for b in "${2:-}" "${d:+$d/lifetime/brief.md}" "${d:+$d/brief.md}"; do
    [ -n "$b" ] && [ -r "$b" ] || continue
    ! wr_ws_line_unreadable "$b" || return 0
    t="$(wr_tenant_of_brief "$b")" || { wr_first_capture "$b" "$head" >/dev/null && t=t1; }
    [ -z "$t" ] || { named+=("$t"); break; }
  done
  [ -z "$d" ] || named+=("$(cut -f1 "$d/lifetime/issue-tenant" 2>/dev/null | sed -n 1p)")
  for t in "${named[@]}"; do [ -z "$t" ] || [ "$t" = "$own" ] || return 0; done
  return 1
}

# spool_agent_model_map_load: the settings page's cells of this box's
# workspace as SPAWN_MODEL_MAP (spec 184 7.1.2 step 2, SPL-7771), exported,
# ONE hub call per start: run it outside $(...) before the first
# spool_agent_model (spawn-window.sh does); its children inherit the export.
# Only with SPAWN_MODEL and SPAWN_MODEL_MAP both unset. The hub env is the
# token burn's push.env (SPOOL_AGENT_MODEL_HUB_ENV, else
# <TOKEN_BURN_STATE_DIR or SPL_VAR_APP_DIR/token-burn>/push.env; under
# SPOOL_TEST=1 only the first), the verb `timeout 5 <its SPL_SPOOL>
# agent-models map`. A lane of another workspace never asks
# (spool_lane_foreign: BRIEF, the lane's dir LANE_DIR, LANE_TENANT,
# SPOOL_TENANT); each launcher passes its BRIEF and LANE_DIR before its first
# spool_agent_model, which calls it bare (env only). Any answer but exit 0
# with one line of SPOOL_MODEL_MAP_LINE_RX (a timeout, an old binary with no
# `map`, exit 1 or 3) is ONE WARN, and the map is set to the empty
# "SPAWN_MODEL_MAP=": the cnf steps decide, as before. Never eval-ed.
# Test: tests/test-spool-agent-model.sh (cases 8, 9)
spool_agent_model_map_load() {  # [BRIEF] [LANE_DIR]
  local f="${SPOOL_AGENT_MODEL_HUB_ENV:-}" k v line rc=0 bin="" ten=""
  local -a hub=()
  [ -z "${SPAWN_MODEL:-}" ] && [ -z "${SPAWN_MODEL_MAP:-}" ] || return 0
  export SPAWN_MODEL_MAP="SPAWN_MODEL_MAP="
  if [ -z "$f" ]; then
    [ "${SPOOL_TEST:-0}" != 1 ] || return 0
    f="$(_spool_agent_model_hub_env 2>/dev/null)"
  fi
  if [ -r "$f" ]; then
    while IFS='=' read -r k v; do
      case "$k" in
        SPOOL_ROOT|SPOOL_KEYS_DIR|SPOOL_BOX_ID|SPOOL_HUB_URL) hub+=("$k=$v") ;;
        SPOOL_TENANT) hub+=("$k=$v"); ten="$v" ;;
        SPL_SPOOL) bin="$v" ;;
      esac
    done <"$f"
  fi
  if [ -z "$ten" ] || [ -z "$bin" ]; then
    echo "spool-env: WARN the settings' models are unread (no hub env in ${f}): the cnf model decides" >&2; return 0
  fi
  ! spool_lane_foreign "$ten" "${1:-}" "${2:-}" || return 0
  line="$(env "${hub[@]}" timeout -k 1 5 "$bin" agent-models map 2>/dev/null)" || rc=$?
  if [ "$rc" != 0 ] || [[ ! "$line" =~ $SPOOL_MODEL_MAP_LINE_RX ]]; then
    echo "spool-env: WARN the settings' models are unread (spool agent-models map: exit ${rc}${line:+, a line it may not print}): the cnf model decides" >&2; return 0
  fi
  SPAWN_MODEL_MAP="$line"
}

# The model a new, rotated or restarted agent starts with (spec 184 7.1.2).
# Prints one model or nothing (= the CLI's own default), exit 0; exit 2 for an
# unknown vendor; exit 3 when the winning model fails SPOOL_MODEL_RX. First
# non-empty wins: 1 env SPAWN_MODEL; 2 SPAWN_MODEL_MAP (the line of
# do_spl_agent_model_show, "<vendor>:<kind>=<model>,...", a leading
# "SPAWN_MODEL_MAP=" tolerated; unset, the hub's cells of the settings page
# through spool_agent_model_map_load), (vendor, kind) then (vendor, *); 3 cnf
# env.box.agent_model.by_kind.<kind>.<vendor>; 4 cnf
# env.box.agent_model.default.<vendor>; 5 empty. TASK_KIND defaults to
# SPAWN_TASK_KIND. The cnf is SPOOL_AGENT_MODEL_CNF, else this checkout's
# all.env.yaml; an unreadable cnf, or no yq, counts as empty (WARN for no yq).
# Usage: m="$(spool_agent_model claude simple_coding)" || return
# Test: tests/test-spool-agent-model.sh
spool_agent_model() {  # VENDOR [TASK_KIND]
  local v="${1:-}" k m e map cnf
  local -a cell=()
  spool_spawn_kind_ok "$v" || { echo "spool-env: no model for unknown vendor '${v}'" >&2; return 2; }
  k="${2:-${SPAWN_TASK_KIND:-}}"; k="${k,,}"
  m="${SPAWN_MODEL:-}"
  [ -n "$m" ] || spool_agent_model_map_load "" ""  # no brief, no lane dir here: env only
  if [ -z "$m" ] && [ -n "${SPAWN_MODEL_MAP:-}" ]; then
    map=",${SPAWN_MODEL_MAP#SPAWN_MODEL_MAP=},"
    for e in ${k:+"$v:$k="} "$v:*="; do
      [[ "$map" == *",$e"* ]] || continue
      m="${map#*,"$e"}"; m="${m%%,*}"
      [ -z "$m" ] || break
    done
  fi
  if [ -z "$m" ]; then
    # Steps 3 and 4 from ONE yq; the names reach it as strenv, never as query text.
    cnf="${SPOOL_AGENT_MODEL_CNF:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../../../../../csi-spl-cnf/csi-spl/all.env.yaml}"
    if [ -r "$cnf" ] && ! command -v yq >/dev/null 2>&1; then
      echo "spool-env: WARN no yq: cnf agent_model not read, ${v} starts on its CLI default" >&2
    elif [ -r "$cnf" ]; then
      mapfile -t cell < <(V="$v" K="$k" yq -r '(.env.box.agent_model // {}) as $a
        | [((($a.by_kind // {})[strenv(K)] // {})[strenv(V)] // ""),
           ((($a.default // {})[strenv(V)]) // "")] | .[]' "$cnf" 2>/dev/null)
      m="${cell[0]:-}"; [ -n "$m" ] || m="${cell[1]:-}"
    fi
  fi
  [ -n "$m" ] || return 0
  [[ "$m" =~ $SPOOL_MODEL_RX ]] || { echo "spool-env: REFUSED model for ${v}: fails ${SPOOL_MODEL_RX}" >&2; return 3; }
  printf '%s\n' "$m"
}

# The words that start VENDOR on MODEL (spec 184 7.1.3); nothing for an empty
# model, exit 0. claude and grok: --model '<m>' (after the perm flags);
# mistral: VIBE_ACTIVE_MODEL='<m>' (for SPAWN_EXEC_PREFIX). agy: --model '<m>'
# (spec 184 10.1 item 2, measured on 1.5.18; owner HUM-10 t1 da5f58a7, poll
# b523f966 B). codex: --model '<m>' (its -m/--model, a global flag, so it
# also goes before `resume`; codex 0.172.0, SPL-7545). qwen prints nothing
# until row M0 measures its CLI. Exit 2 for an unknown
# vendor, 3 for a model that fails SPOOL_MODEL_RX.
# Usage: w="$(spool_model_args grok grok-4.6)" || return
# Test: tests/test-spool-agent-model.sh
spool_model_args() {  # VENDOR MODEL
  local v="${1:-}" m="${2:-}"
  spool_spawn_kind_ok "$v" || { echo "spool-env: no model words for unknown vendor '${v}'" >&2; return 2; }
  [ -n "$m" ] || return 0
  [[ "$m" =~ $SPOOL_MODEL_RX ]] || { echo "spool-env: REFUSED model for ${v}: fails ${SPOOL_MODEL_RX}" >&2; return 3; }
  case "$v" in
    claude|grok|agy|codex) printf "%s '%s'" --model "$m" ;;
    mistral)     printf "VIBE_ACTIVE_MODEL='%s'" "$m" ;;
    *) ;;
  esac
}

# Self-update is off for every agent CLI (102 spec 9.1): the controlled update
# (do_spl_cli_update) is the only path to a new version. Exported here, so
# spool-harness.sh (which sources this file as the agent user, right before it
# exec-s the CLI) hands it to every launch; SPOOL_CLI_ENV is the same pair for
# the launch lines that cross the user hop, where an export does not survive.
export DISABLE_AUTOUPDATER=1
# shellcheck disable=SC2034  # read by the launchers that source this file
SPOOL_CLI_ENV="DISABLE_AUTOUPDATER='1'"

# STRING escaped for a double-quoted argument that a shell parses again: only
# \ " $ and ` are live inside double quotes. Stored in VAR so trailing
# newlines survive.
spool_dq_escape() {  # VAR STRING
  local _dq="$2"
  _dq="${_dq//\\/\\\\}"
  _dq="${_dq//\"/\\\"}"
  _dq="${_dq//\$/\\\$}"
  _dq="${_dq//\`/\\\`}"
  printf -v "$1" '%s' "$_dq"
}

# The ONE name of an agent (spec 061, owner 07af027a): "<id>@<tag>", e.g.
# c-036@<tag>. It is the `claude --name`, the FIRST token of the tmux window
# (a title may follow after a space), and what every spawn, restore, rotation
# and rename writes. The tag is SPOOL_BOX_TAG, else the box config (box.env),
# so a cron or @reboot launcher that read no profile names alike; no tag
# anywhere = the bare id. The old "<tag>: <id>" shape (SPOOL_NAME_STYLE=colon)
# is gone: parsers still read it, nothing writes it.
# tests/test-agent-name-shape.sh fails when a launcher writes another shape.
spool_decorate() {  # ID
  local t="${SPOOL_BOX_TAG:-}"
  [ -n "$t" ] || t="$(SPOOL_BOX_TAG=''; _spool_box_env_load; printf '%s' "$SPOOL_BOX_TAG")"
  if [ -z "$t" ]; then printf '%s' "$1"; else printf '%s@%s' "$1" "$t"; fi
}

# The agent id a window name carries, or nothing. Accepts an optional
# "<tag>: " in front and anything after the id ("CLE-07 > wip").
#
# Fork-free on purpose (CLE-3435). spool_pane_of calls this once per live pane
# on the terminal-delivery hot path, and the `sed` it used to run cost ~3.5 ms
# a pane: 52 ms of the notifier's budget across the 15 panes live on the box
# when it was measured, and that grows with the fleet. Parameter expansion
# reads the same grammar: the stripped prefix is anchored and its character
# class excludes both ':' and ' ', so it can only ever be the text before the
# FIRST ": " - which is exactly ${n%%: *}.
spool_id_of_window_var() {  # VAR WINDOW_NAME
  local n="${2:-}" pre
  case "$n" in
    *": "*) pre="${n%%: *}"
            [[ "$pre" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] && n="${n#*: }" ;;
  esac
  n="${n%% *}"
  n="${n%%@*}"   # "CLE-07@sat": the box is display (specs/058)
  [[ "$n" =~ $SPOOL_ID_RE ]] || n=""
  printf -v "$1" '%s' "$n"
}

# The printing wrapper, for callers that read it once. On the hot path use the
# _var form: `$(spool_id_of_window ...)` forks a subshell per call, which is
# the very cost the parameter expansion above exists to remove.
spool_id_of_window() {  # WINDOW_NAME
  local _idw
  spool_id_of_window_var _idw "${1:-}"
  printf '%s' "$_idw"
  return 0
}

# 0 when TTY sits at a bare shell prompt: its foreground process group is led
# by a shell with no script and no -c. That is what a launcher leaves when its
# agent exits (`exec ... bash --norc`, restore-core and spawn-core), and a line
# typed there is a shell command. Other processes on the tty do not count: a
# child the CLI left behind made "only shells on the tty" read an exited agent
# as live (SPL-7911). A live agent, a launcher, or a CLI started by hand at that
# prompt leads the group itself, so nothing has to be cleared on a restart.
spool_tty_at_shell() {  # TTY
  [ -n "${1:-}" ] || return 1
  ps -t "${1#/dev/}" -o pid=,tpgid=,args= 2>/dev/null | awk '
    $1 == $2 && $3 ~ /^-?([^ ]*\/)?(ba|da|z)?sh$/ {
      bare = 1
      for (i = 4; i <= NF; i++) if ($i !~ /^(--norc|--login|-i|-l)$/) bare = 0
      if (bare) at = 1
    }
    END { exit !at }'
}

# The live pane of an agent: registry rows newest-first whose pane still
# exists AND whose window still carries the id, else the first live window
# named for the id. Never a window named "<ID>-<hhmm>Z-retiring": a rotation's
# old session, still up while its successor runs (SPL-3266: a pass that read
# only the old process pointed the map there, and an ACCEPTED went to it).
# Puts the pane id (%NN), or '', in VAR, and that pane's tty in
# SPOOL_PANE_TTY and its foreground command in SPOOL_PANE_CMD.
#
# One tmux round trip and one id parse per live pane (CLE-3435). It used to
# re-scan the whole pane list - id-parsing every row again - once per registry
# row of the id, so it paid R x P parses where P is enough; with a `sed` per
# parse that was 110 ms of a 190 ms notifier.
#
# The _var form exists because the caller on the hot path is the notifier, and
# `pane="$(spool_pane_of "$to")"` is a subshell: it forks, and it drops
# SPOOL_PANE_TTY on the floor, so the poke then paid a `display-message` round
# trip to re-learn a tty this function already had.
spool_pane_of_var() {  # VAR ID
  local __pv="$1" id="$2" reg="$SPOOL_ROOT/registry.tsv" p tty cmd w rid i
  local -a order=() regrows=()
  local -A pid=() ptty=() pcmd=() pret=()
  SPOOL_PANE_TTY=""; SPOOL_PANE_CMD=""
  printf -v "$__pv" '%s' ""
  spool_tmux_argv
  while IFS=$'\t' read -r p tty cmd w; do
    [ -n "$p" ] || continue
    order+=("$p")
    spool_id_of_window_var rid "$w"
    pid["$p"]="$rid"
    ptty["$p"]="$tty"
    pcmd["$p"]="$cmd"
    case "$w" in *-retiring) pret["$p"]=1 ;; esac
  done < <("${SPOOL_TM[@]}" list-panes -a -F '#{pane_id}	#{pane_tty}	#{pane_current_command}	#{window_name}' 2>/dev/null || true)
  [ "${#order[@]}" -gt 0 ] || return 0

  # The identity map first (SPEC-agent-identity-map.md): the pane of the
  # process that carries SPOOL_AGENT_ID=<id>, proven live (pid, start time,
  # env) and present on the server. A window NAME cannot mislead it - after a
  # restart or a sort, names and registry rows were what pointed pokes at the
  # wrong agent. No record, or not provably alive: the old lookup below.
  if [ -r "$SPOOL_ROOT/agents/$id.json" ]; then
    type ai_pane_of >/dev/null 2>&1 || . "$_SPOOL_ENV_LIB_DIR/agent-identity.inc.sh" 2>/dev/null
    if p="$(ai_pane_of "$id" "$(printf '%s\n' "${order[@]}")" 2>/dev/null)" && [ -n "$p" ] \
       && [ -z "${pret[$p]:-}" ]; then
      SPOOL_PANE_TTY="${ptty[$p]:-}"; SPOOL_PANE_CMD="${pcmd[$p]:-}"
      printf -v "$__pv" '%s' "$p"; return 0
    fi
  fi

  # The registry appends, so its rows for an id are oldest-first: walk back.
  if [ -r "$reg" ]; then
    while IFS=$'\t' read -r rid _ p _; do
      [ "$rid" = "$id" ] && regrows+=("$p")
    done < "$reg"
    for (( i=${#regrows[@]}-1; i>=0; i-- )); do
      p="${regrows[$i]}"
      if [ -n "$p" ] && [ "${pid[$p]:-}" = "$id" ]; then
        SPOOL_PANE_TTY="${ptty[$p]}"; SPOOL_PANE_CMD="${pcmd[$p]}"
        printf -v "$__pv" '%s' "$p"; return 0
      fi
    done
  fi
  for p in "${order[@]}"; do
    if [ "${pid[$p]}" = "$id" ]; then
      SPOOL_PANE_TTY="${ptty[$p]}"; SPOOL_PANE_CMD="${pcmd[$p]}"
      printf -v "$__pv" '%s' "$p"; return 0
    fi
  done
}

# The printing wrapper, for callers that only want the pane id. A command
# substitution round it cannot carry SPOOL_PANE_TTY back out.
spool_pane_of() {  # ID
  local _pane
  spool_pane_of_var _pane "$1"
  printf '%s' "$_pane"
  return 0
}

# Bare agent id, or "". Drops a "<tag>: " prefix and an "@<box>" suffix the
# way spool_id_of_window does, then keeps a new id (c-004) or a legacy one
# (CLE-07). spl_is_agent_id is the wrong test here: past the legacy cutoff it
# rejects a live CLE- lane, and this question is "who is calling", not "may
# this id be written".
_spool_bare_agent_id() {  # TEXT
  local n="${1:-}"
  n="${n##*: }"
  n="${n%%@*}"
  n="${n%% *}"
  [[ "$n" =~ ^${SPOOL_AGENT_ID_RX}$ ]] || n=""
  printf '%s' "$n"
}

# SPOOL_AGENT_ID, else MCP_BOT_AGENT_ID, from PID's environ. The harness
# exports both (spawn-core.inc.sh LAUNCH, spool-harness.sh, spool-agent.sh).
# spool_proc_environ reads another user's environ (proc-owner.inc.sh).
_spool_pid_agent_id() {  # PID
  local kv spool="" mcp=""
  [ -n "${1:-}" ] || return 0
  # shellcheck source=proc-owner.inc.sh
  declare -F spool_proc_environ >/dev/null 2>&1 || . "${_SPOOL_ENV_LIB_DIR}/proc-owner.inc.sh"
  while IFS= read -r -d '' kv; do
    case "$kv" in
      SPOOL_AGENT_ID=*) spool="$(_spool_bare_agent_id "${kv#*=}")" ;;
      MCP_BOT_AGENT_ID=*) mcp="$(_spool_bare_agent_id "${kv#*=}")" ;;
    esac
  done < <(spool_proc_environ /proc "$1" 2>/dev/null || true)
  printf '%s' "${spool:-$mcp}"
}

# The spool id of the session calling a spawn, or "" when this is a shell
# with no agent id (a human, or a cron tick).
#
#   1. SPOOL_AGENT_ID, else MCP_BOT_AGENT_ID. riname.sh and agent-send.sh
#      read those two first; the harness put them in the session's environ.
#   2. The id in the window name of $TMUX_PANE (riname.sh,
#      kill-your-self-report.sh), via spool_id_of_window.
#   3. The registry.tsv row whose pane column (field 3) equals $TMUX_PANE.
#      Newest row wins; the file is append-only. agent-top.sh registry_row
#      matches the same column.
#   4. The closest ancestor that still carries the id. `sudo -u` strips
#      SPOOL_AGENT_ID and TMUX_PANE from the child (tmux-close-window.sh);
#      the agent process the harness started still has them. Skipped when
#      SPAWN_TEST_SANDBOX=1, so a suite running inside a lane is not that lane.
#   5. SPAWN_REQUESTER, only when nothing above named an id. spawn-remote.sh
#      --serve sets it from the verified request `from` (the cron tick that
#      runs spawn-window on the target machine has no agent id of its own).
spool_spawn_requester() {
  local id="" w raw pid hops
  id="$(_spool_bare_agent_id "${SPOOL_AGENT_ID:-}")"
  [ -n "$id" ] || id="$(_spool_bare_agent_id "${MCP_BOT_AGENT_ID:-}")"
  if [ -z "$id" ] && [ -n "${TMUX_PANE:-}" ]; then
    spool_tmux_argv
    w="$("${SPOOL_TM[@]}" display-message -p -t "$TMUX_PANE" '#{window_name}' 2>/dev/null || true)"
    id="$(spool_id_of_window "$w")"
    if [ -z "$id" ] && [ -r "${SPOOL_ROOT:-/var/spool-hub}/registry.tsv" ]; then
      raw="$(awk -F'\t' -v p="$TMUX_PANE" '$3 == p { id = $1 } END { print id }' "${SPOOL_ROOT}/registry.tsv")"
      id="$(_spool_bare_agent_id "$raw")"
    fi
  fi
  if [ -z "$id" ] && [ "${SPAWN_TEST_SANDBOX:-0}" != 1 ]; then
    pid="${PPID:-}"
    hops=0
    while [ -n "$pid" ] && [ "$pid" != 0 ] && [ "$pid" != 1 ] && [ "$hops" -lt 16 ]; do
      id="$(_spool_pid_agent_id "$pid")"
      [ -n "$id" ] && break
      pid="$(awk '/^PPid:/ { print $2; exit }' "/proc/$pid/status" 2>/dev/null || true)"
      hops=$((hops + 1))
    done
  fi
  if [ -z "$id" ]; then
    raw="${SPAWN_REQUESTER:-}"
    if [ "$raw" = "-" ]; then id="-"
    else id="$(_spool_bare_agent_id "$raw")"; fi
  fi
  printf '%s' "$id"
}

# 0 for a role seat: 001-003 in any vendor letter (spl_is_role_seat), on any
# box. A lease.conf id that is not one of them is still a lane.
spool_spawn_is_seat() {  # ID
  spl_is_role_seat "$1"
}

# Allow a seat or a shell with no agent id. A lane, and any caller with a
# watcher in its chain (spl_watcher_refuse, spec 165 3.3), is exit 9 and one
# line on stderr naming it. SPAWN_ALLOW_LANE=1 with a non-empty SPAWN_ALLOW_REASON
# allows the lane and appends one line to $SPOOL_ROOT/spawn-allow.log.
# Prints the requester token ("-" when there is no agent id).
spool_spawn_gate() {
  local req reason root
  spl_watcher_refuse spawn || return 9
  req="$(spool_spawn_requester)"
  [ -n "$req" ] || req="-"
  if [ "$req" = "-" ] || spool_spawn_is_seat "$req"; then
    printf '%s' "$req"
    return 0
  fi
  reason="$(printf '%s' "${SPAWN_ALLOW_REASON:-}" | tr '\t\n\r' ' ' | sed 's/^ *//; s/ *$//' | cut -c1-200)"
  if [ "${SPAWN_ALLOW_LANE:-}" = 1 ] && [ -n "$reason" ]; then
    echo "spawn: ALLOW requester ${req} (SPAWN_ALLOW_LANE=1): ${reason}" >&2
    root="${SPOOL_ROOT:-/var/spool-hub}"
    printf '%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$req" "$reason" >>"$root/spawn-allow.log" 2>/dev/null || true
    chmod 0664 "$root/spawn-allow.log" 2>/dev/null || true
    printf '%s' "$req"
    return 0
  fi
  if [ "${SPAWN_ALLOW_LANE:-}" = 1 ]; then
    echo "spawn: refused: requester ${req} is a lane; SPAWN_ALLOW_LANE=1 needs a reason in SPAWN_ALLOW_REASON" >&2
  else
    echo "spawn: refused: requester ${req} is a lane; only a role seat (001-003, any vendor letter), or a shell with no agent id, may spawn" >&2
  fi
  return 9
}

# ---- a watcher seat is read-only (spec 165 3.3, SPL-4344) -------------------
# A watcher seat (spec 165 section 3) only reads. What makes an id a watcher
# is the ROOT-OWNED marker <spool root>/<ID>/.watcher-role; its `user=<name>`
# lines name the OS user the watcher runs as. The OS user is the boundary
# (no sudo, no keys); these gates are the second layer, for a watcher that
# runs a fleet action from the shared tree.
# The caller is read from what it cannot set, never from AGENT_ID,
# DESK_AGENT or --from:
#   - its real uid (`id -ru`), checked before any walk, and the real uid of
#     every process of its chain up to pid 1, against the markers' users;
#   - the environ SPOOL_AGENT_ID / MCP_BOT_AGENT_ID of every process of the
#     chain (a child cannot rewrite its ancestors' environ) and the window
#     of a pane the chain runs in, against the markers' ids.
# The walk stops at pid 1 only: a process names itself (comm), so a name is
# never where it stops (R7 c-700 W1).
# Markers are read from /var/spool-hub and from $SPOOL_ROOT, and count only
# when root owns them: the spool root is group-writable, and one marker
# planted by any member would stop every push of its user= on the box (W3).
# Only a test's own root (SPOOL_TEST=1, not /var/spool-hub) skips that. No
# marker = no watcher, and nothing else is read.
# Panes come from the box user's socket (the owner of /var/spool-hub),
# always; $SPOOL_TMUX_SOCKET and, under SPOOL_TEST=1, SPL_WATCHER_PANES_CMD
# only ADD to it (W2). Under SPOOL_TEST=1 a fake /proc (SPL_WATCHER_PROC, from
# SPL_WATCHER_PID) is walked too. A caller can add a refusal, never remove one.
# A marker with no user= line is matched by environ and pane only, which a
# detached `env -i` process walks around: spl_watcher_why warns on it.

# 0 when MARKER counts: root-owned, or in a test's own root.
_spl_watcher_marker_ok() {  # MARKER ROOT
  [ "$(stat -c %u "$1" 2>/dev/null)" = 0 ] && return 0
  [ "${SPOOL_TEST:-}" = 1 ] && [ "$2" != "$(readlink -m -- /var/spool-hub)" ]
}

# "<id> <user>" per marker that counts (user "-" when it names none).
spl_watcher_markers() {
  local r m u seen=" " found
  for r in /var/spool-hub "${SPOOL_ROOT:-}"; do
    [ -n "$r" ] && [ -d "$r" ] || continue
    r="$(readlink -m -- "$r")"
    case "$seen" in *" $r "*) continue ;; esac
    seen+="$r "
    for m in "$r"/*/.watcher-role; do
      [ -f "$m" ] && _spl_watcher_marker_ok "$m" "$r" || continue
      m="${m%/.watcher-role}"; m="${m##*/}"
      found=0
      while IFS= read -r u; do
        [[ "$u" =~ ^user=([a-z_][a-z0-9_-]*)$ ]] || continue
        echo "$m ${BASH_REMATCH[1]}"; found=1
      done <"$r/$m/.watcher-role"
      [ "$found" = 1 ] || echo "$m -"
    done
  done
}

# The pids of ROOT's chain from PID, itself first, up to (not into) pid 1.
spl_watcher_chain() {  # ROOT PID
  local root="$1" pid="$2" n=0
  while [[ "$pid" =~ ^[0-9]+$ ]] && [ "$pid" -gt 1 ] && [ "$n" -lt 128 ] && [ -e "$root/$pid/status" ]; do
    echo "$pid"
    pid="$(awk '/^PPid:/ { print $2; exit }' "$root/$pid/status" 2>/dev/null)"
    n=$((n + 1))
  done
}

# The box user's tmux socket: the owner of /var/spool-hub, never an env var.
_spl_watcher_box_socket() {
  local owner
  owner="$(stat -c %u /var/spool-hub 2>/dev/null)" || return 0
  printf '/tmp/tmux-%s/default' "$owner"
}

# "<pid>\t<window name>" per live pane of tmux socket SOCK, through the
# socket's owner (from /tmp/tmux-<uid>/) when this user cannot reach it:
# sudo -n, never a prompt; a user with no sudo rule lists nothing.
_spl_watcher_list_panes() {  # SOCK
  local sock="$1" owner f='#{pane_pid}	#{window_name}'
  if [ -S "$sock" ]; then
    timeout 5 tmux -u -S "$sock" list-panes -a -F "$f" 2>/dev/null
    return 0
  fi
  owner="${sock#/tmp/tmux-}"; owner="${owner%%/*}"
  [[ "$owner" =~ ^[0-9]+$ ]] && [ "$owner" != "$(id -u)" ] || return 0
  timeout 5 sudo -n -u "#$owner" tmux -u -S "$sock" list-panes -a -F "$f" </dev/null 2>/dev/null
  return 0
}

# The panes of the box socket, always; plus $SPOOL_TMUX_SOCKET, plus
# SPL_WATCHER_PANES_CMD under SPOOL_TEST=1. Each only adds (W2).
_spl_watcher_panes() {
  local box
  box="$(_spl_watcher_box_socket)"
  [ -z "$box" ] || _spl_watcher_list_panes "$box"
  [ -z "${SPOOL_TMUX_SOCKET:-}" ] || [ "$SPOOL_TMUX_SOCKET" = "$box" ] || _spl_watcher_list_panes "$SPOOL_TMUX_SOCKET"
  if [ "${SPOOL_TEST:-}" = 1 ] && [ -n "${SPL_WATCHER_PANES_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $SPL_WATCHER_PANES_CMD
  fi
  return 0
}

# "<user> uid" when UID is a marker's user. UIDS = " <uid> ... ".
_spl_watcher_uid_hit() {  # UID UIDS
  [ -n "$1" ] && [[ "$2" == *" $1 "* ]] || return 1
  echo "$(getent passwd "$1" | cut -d: -f1 | grep . || echo "$1") uid"
}

# "<who> <how>" of the first hop of ROOT's chain from PID that is a watcher's,
# or nothing. IDS = " <id> ... " of the markers, UIDS = " <uid> ... ".
_spl_watcher_hit() {  # ROOT PID IDS UIDS
  local root="$1" chain p u v pid w
  local -a own=()
  chain="$(spl_watcher_chain "$root" "$2")"
  [ -n "$chain" ] || return 0
  for p in $chain; do
    u="$(awk '/^Uid:/ { print $2; exit }' "$root/$p/status" 2>/dev/null)"
    _spl_watcher_uid_hit "$u" "$4" && return 0
    [ "$(stat -c %u "$root/$p" 2>/dev/null)" = 0 ] || own+=("$p")
  done
  if [ "${#own[@]}" -gt 0 ]; then
    # shellcheck source=proc-owner.inc.sh
    declare -F spool_proc_env_get >/dev/null || . "${_SPOOL_ENV_LIB_DIR}/proc-owner.inc.sh"
    while read -r p v; do
      v="$(_spool_bare_agent_id "$v")"
      [ -n "$v" ] && [[ "$3" == *" $v "* ]] && { echo "$v environ"; return 0; }
    done < <(spool_proc_env_get "$root" SPOOL_AGENT_ID "${own[@]}" 2>/dev/null
             spool_proc_env_get "$root" MCP_BOT_AGENT_ID "${own[@]}" 2>/dev/null)
  fi
  while IFS=$'\t' read -r pid w; do
    [ -n "$pid" ] && [[ $'\n'"$chain"$'\n' == *$'\n'"$pid"$'\n'* ]] || continue
    v="$(spool_id_of_window "$w")"
    [ -n "$v" ] && [[ "$3" == *" $v "* ]] && { echo "$v pane"; return 0; }
  done < <(_spl_watcher_panes)
  return 0
}

# "<who> <how>" when the caller is a watcher (how: uid, environ or pane),
# else nothing. Always rc 0; a WARN on stderr per marker with no user=.
spl_watcher_why() {
  local marks id user ids=" " uids=" " uid hit
  marks="$(spl_watcher_markers)"
  [ -n "$marks" ] || return 0
  while read -r id user; do
    ids+="$id "
    if [ "$user" = - ]; then
      echo "WARN: watcher marker ${id} names no user= line: only its environ and pane are matched, and a detached env -i process walks around them (spec 165 3.1)" >&2
      continue
    fi
    uid="$(id -u "$user" 2>/dev/null)" && uids+="$uid "
  done <<<"$marks"
  hit="$(_spl_watcher_uid_hit "$(id -ru)" "$uids")"
  [ -n "$hit" ] || hit="$(_spl_watcher_hit /proc "$$" "$ids" "$uids")"
  if [ -z "$hit" ] && [ "${SPOOL_TEST:-}" = 1 ] && [ -n "${SPL_WATCHER_PROC:-}" ]; then
    hit="$(_spl_watcher_hit "$SPL_WATCHER_PROC" "${SPL_WATCHER_PID:-$$}" "$ids" "$uids")"
  fi
  [ -z "$hit" ] || echo "$hit"
  return 0
}

# 0 = the caller is no watcher. 1 = refused: one line on stderr naming ACTION.
spl_watcher_refuse() {  # ACTION
  local who="" how=""
  read -r who how < <(spl_watcher_why)
  [ -n "$who" ] || return 0
  echo "ERROR: ${1:-this action} refused: the caller is watcher ${who} (by its ${how}); a watcher seat is read-only (spec 165 3.3, SPL-4344). Nothing was done." >&2
  return 1
}
