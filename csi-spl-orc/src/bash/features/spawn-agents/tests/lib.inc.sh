#!/usr/bin/env bash
# lib.inc.sh — shared fixtures for the spawn-agents tests.
#
# Every test runs against a throwaway SPOOL_ROOT and, where it needs tmux, a
# PRIVATE tmux server on a socket under that tmp dir, owned by the user running
# the test. Nothing here touches the real spool root or the box user's tmux.

T_HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
T_FEAT="$(cd "$T_HERE/.." && pwd)"
T_SCRIPTS="$T_FEAT/scripts"
T_REPO="$(cd "$T_FEAT/../../../../.." && pwd)"

# specs/061 FR-004: the legacy-id cutoff reads SPOOL_NOW. Pinned before it,
# so these fixtures' CLE-07 ids do not turn the suite red at the cutoff.
export SPOOL_NOW="${SPOOL_NOW:-2026-10-02T12:00:00Z}"

T_PASS=0; T_FAIL=0
ok()   { T_PASS=$((T_PASS + 1)); echo "ok   - $*"; }
nok()  { T_FAIL=$((T_FAIL + 1)); echo "FAIL - $*"; }
check() {  # DESC CMD...
  local d="$1"; shift
  if "$@"; then ok "$d"; else nok "$d"; fi
}
eq() {  # DESC WANT GOT
  if [ "$2" = "$3" ]; then ok "$1"; else nok "$1 (want '$2', got '$3')"; fi
}
has() {  # DESC NEEDLE HAYSTACK
  case "$3" in *"$2"*) ok "$1" ;; *) nok "$1 (missing '$2')" ;; esac
}
hasnt() {  # DESC NEEDLE HAYSTACK
  case "$3" in *"$2"*) nok "$1 (unexpected '$2')" ;; *) ok "$1" ;; esac
}
t_done() {
  echo "-- $(basename "$0"): ${T_PASS} passed, ${T_FAIL} failed"
  [ "$T_FAIL" -eq 0 ]
}

# A fresh sandbox: SPOOL_ROOT, a socket path, and this user as both the box
# and the agent user (no sudo hop).
t_sandbox() {
  # A test run from inside a live agent's pane inherits that agent's pane,
  # socket and id; scripts that honour them would reach the REAL box tmux
  # (CLE-77907: 4 tests red only when run from an agent pane).
  unset TMUX TMUX_PANE MCP_BOT_AGENT_ID SPOOL_AGENT_ID SPOOL_NOTIFY_CMD SPOOL_BOX_ENV SPOOL_SEAT_BOX_USER SPOOL_SEAT_TMUX_SOCKET
  local k
  for k in CLE GRK AGY QWN; do unset "${k}_TMUX_PANE" "${k}_TMUX_SOCK"; done
  T_TMP="$(mktemp -d)"
  export SPOOL_ROOT="$T_TMP/spool"
  export SPOOL_TMUX_SOCKET="$T_TMP/tmux.sock"
  SPOOL_BOX_USER="$(id -un)" SPOOL_AGENT_USER="$(id -un)"
  export SPOOL_BOX_USER SPOOL_AGENT_USER
  # no detached first-call watcher outlives a test (SPL-7759); a test that
  # checks it runs model-call-watch.sh itself
  export SPAWN_MODEL_WATCH=0
  # SPL-8044: no lane memory scope in a launch line under test, so a test
  # never depends on the box's cnf or box.env; test-lane-mem.sh sets its own.
  export SPOOL_LANE_MEM=off
  unset SPOOL_LANE_MEM_HIGH SPOOL_LANE_MEM_MAX SPOOL_LANE_MEM_SWAP_MAX SPOOL_LANE_MEM_FLEET_MAX
  export SPOOL_BOX_TAG=""
  export SPAWN_TEST_SANDBOX=1
  # CLE-77923: the send/notify path refuses the live spool root under this.
  export SPOOL_TEST=1
  # SPL-1649 vendor CLI check: without this the spawn asks the REAL box which
  # CLIs its test user can start. On a box where that user lacks claude every
  # claude spawn was refused with exit 13 (spec 133 r21: 2 reds on one box
  # only, green on the others and in CI). A test of the measurement sets its own.
  export SPOOL_VENDOR_CLIS_CMD="echo claude,grok,agy,qwen,mistral"
  # SPL-6757: the agy model fallback is on in the cnf; an agy spawn or restore
  # under test would read the REAL agy quota and print its decision first.
  # An absent cnf keeps it off; test-agy-fallback.sh sets its own.
  export SPOOL_AGY_FALLBACK_CNF="$T_TMP/no-agy-fallback.yaml"
  # SPL-7593: the cnf reserves pre-numbered ids (env.box.fixed_agent_ids,
  # next-agent-id.sh rule 7); a walk under test must not skip the real list.
  # test-spawn-fixed-id.sh sets its own.
  export SPOOL_FIXED_ID_CNF="$T_TMP/no-fixed-ids.yaml"
  # SPL-9013: a restore checks and puts each lane's hub row; a restore test's
  # fixture lanes have no brief, issue or hub. test-agent-identity-restore-lane-row.sh sets its own.
  export IDENTITY_RESTORE_LANE_ROW=0
  # SPL-9316: a new lane of a fleet needs a live discussion and an issue at the
  # hub; a fixture lane has neither. test-spawn-lane-links.sh sets its own.
  export SPAWN_LANE_LINKS=0
  unset SPOOL_FIXED_AGENT_IDS SPAWN_ID_FIXED SPAWN_ID_REUSE
  mkdir -p "$SPOOL_ROOT"
  # t_cleanup on EXIT, after an EXIT trap this same shell set before the call.
  # Only this shell's: a ( subshell )'s `trap -p` still prints its parent's
  # trap, which must never run in the subshell (it removed the parent's files).
  local prev=""
  [ "${T_EXIT_PID:-}" = "$BASHPID" ] && prev="${T_EXIT_H:-}"
  T_CLEANED=0 T_SANDBOX_PID="$BASHPID"
  # shellcheck disable=SC2064  # the handler text is set as recorded
  trap "${prev:--}" EXIT
}
# SPL-8466: in the shell that ran t_sandbox, an EXIT trap the test sets
# (`trap finish EXIT`, `trap 'kill $SIDECAR' EXIT`, `trap - EXIT`) never
# replaces t_cleanup: this wrapper of the builtin chains it after the test's
# handler, once. Before it, a test that set its own EXIT trap after t_tmux
# dropped t_cleanup, and its server, `sleep 600` panes and their children
# lived on until the home pane's poll (one box, 2026-12-18: the orphan
# advisory and the runtime-tree check counted them as live work). In any
# other shell (a subshell, a job, a command substitution: $BASHPID differs)
# the trap is the builtin's as given, so a subshell's exit never removes the
# sandbox it shares. TERM, INT and HUP end the test through the EXIT trap
# (bash runs it on a fatal signal), so they need none of their own. The
# wrapper remembers the last EXIT handler and the shell that set it, so
# t_sandbox keeps one set before it. -p, -l and every other signal are the
# builtin's.
# shellcheck disable=SC2064  # the handler is the caller's text, set as given
trap() {
  case "${1:-}" in -l|-p|-lp|-pl|'') builtin trap "$@"; return ;; --) shift ;; esac
  local h s rc=0 cur
  if [ "$#" -eq 1 ]; then h=-; else h="$1"; shift; fi
  [ -n "$h" ] || h=-
  for s in "$@"; do
    case "$s" in
      EXIT|exit|SIGEXIT|0)
        T_EXIT_PID="$BASHPID" T_EXIT_H="$h"
        [ "$h" = - ] && T_EXIT_H=""
        cur="$h"
        if [ "${T_SANDBOX_PID:-}" = "$BASHPID" ]; then
          case "$h" in
            -) cur='t_cleanup' ;;
            *t_cleanup*) ;;
            *) cur="$h"$'\n''t_cleanup' ;;
          esac
        fi
        builtin trap "$cur" EXIT || rc=$? ;;
      *) builtin trap "$h" "$s" || rc=$? ;;
    esac
  done
  return "$rc"
}
# Write (or, with no lines, remove) the sandbox's box.env. Refuses unless
# SPOOL_ROOT is inside this run's mktemp dir: a test line pasted or mis-parsed
# into a live shell (SPOOL_ROOT=/var/spool-hub) then fails with "command not
# found" instead of overwriting the box's real config (c-023, 2026-10-02).
t_box_env() {  # [LINE ...]
  local tmp="${TMPDIR:-/tmp}"
  case "${T_TMP:-}" in "$tmp"/tmp.*) ;; *) echo "t_box_env: REFUSED: T_TMP '${T_TMP:-}' is not a mktemp dir under $tmp" >&2; return 96 ;; esac
  case "${SPOOL_ROOT:-}" in "$T_TMP"/*) ;; *) echo "t_box_env: REFUSED: SPOOL_ROOT '${SPOOL_ROOT:-}' is not inside $T_TMP" >&2; return 96 ;; esac
  [ -d "$T_TMP" ] || { echo "t_box_env: REFUSED: $T_TMP does not exist" >&2; return 96; }
  if [ "$#" -eq 0 ]; then rm -f "$SPOOL_ROOT/box.env"; else printf '%s\n' "$@" > "$SPOOL_ROOT/box.env"; fi
}
# The private server and every process its panes started, by pid: kill-server
# alone leaves a pane that ignores SIGHUP (SPL-7947, lib/tmux-server-reap.inc.sh).
t_cleanup() {
  [ "${T_CLEANED:-0}" = 1 ] && return 0
  T_CLEANED=1
  # shellcheck source=../lib/tmux-server-reap.inc.sh
  . "$T_FEAT/lib/tmux-server-reap.inc.sh" && tmux_server_reap "$SPOOL_TMUX_SOCKET" >/dev/null
  tmux -S "$SPOOL_TMUX_SOCKET" kill-server 2>/dev/null || true
  rm -rf "$T_TMP"
}

# A stub `agy` first on PATH whose `agy models` lists IDS (default the cnf
# default, the fallback and Hydrogen): a test that names AGY_BIN=agy never
# reaches the box's real agy, whose list is the signed-in account's
# (SPL-7759: a live read made these suites fail once that account changed).
t_agy_stub() {  # [ID ...]
  local d="$T_TMP/agy-stub-bin" ids=("$@") i
  [ "${#ids[@]}" -gt 0 ] || ids=(gemini-4-neon-high gemini-4-neon-medium gemini-4-hydrogen-high claude-sonnet-5-5-high claude-opus-5-5-high)
  mkdir -p "$d"
  { printf '#!/usr/bin/env bash\ncase "${1:-}" in\n  --version) echo 1.5.29 ;;\n  models) cat <<'"'"'IDS'"'"'\n'
    for i in "${ids[@]}"; do printf '%s\t%s\n' "$i" "$i"; done
    printf 'IDS\n  ;;\nesac\n'; } >"$d/agy"
  chmod +x "$d/agy"
  export PATH="$d:$PATH"
}

# A private tmux server whose first window is a placeholder that stays active.
# SPL-8400: the server keeps none of the test's open files (fd 3 and up: a
# gate's lock fd stayed held by a server that outlived its test), and its home
# pane (fixtures/t-home-pane.sh) reaps the server once the test is gone
# without its EXIT trap (a SIGKILL from the gate's timeout).
t_tmux() {  # [ENV=VAL ...] — extra env for the server (panes inherit it)
  local home
  printf -v home 'exec bash %q %q %q' "$T_HERE/fixtures/t-home-pane.sh" "$$" "$SPOOL_TMUX_SOCKET"
  ( t_close_fds
    exec env "$@" tmux -S "$SPOOL_TMUX_SOCKET" -f /dev/null new-session -d -s t -n home -x 200 -y 50 "$home" )
  tmux -S "$SPOOL_TMUX_SOCKET" set-option -g remain-on-exit on >/dev/null
}
# Close every fd above 2 of the calling (sub)shell, so what it execs next
# inherits none of them.
t_close_fds() {
  local f n
  for f in /proc/"$BASHPID"/fd/*; do
    n="${f##*/}"
    [[ "$n" =~ ^[0-9]+$ ]] && (( n > 2 )) && eval "exec $n>&-" 2>/dev/null
  done
  return 0
}
# A window named NAME running CMD; prints its pane id.
t_window() {  # NAME CMD
  tmux -S "$SPOOL_TMUX_SOCKET" new-window -d -t t: -n "$1" -P -F '#{pane_id}' "$2"
}
# An ACCEPTED from the orchestrator seat in ID's spool archive: a lane's own
# close (tmux-close-window.sh, the self-close gate, SPL-2095) needs one.
t_accepted() {  # ID
  mkdir -p "$SPOOL_ROOT/$1/archive"
  printf '{"v":1,"msg_id":"acc-%s","ts":"2026-10-16T00:00:00Z","from":"c-001","to":"%s","kind":"result","task_id":"dispatch-t","body":"ACCEPTED: on master"}\n' "$1" "$1" >"$SPOOL_ROOT/$1/archive/acc-$1.json"
}

# The spool binary: the tree's own build (csi-spl-api/src/go/spool-hub-api/
# bin/spool) when it is there and executable. Else one built OUTSIDE the
# tree, once per api source, into this user's cache:
# ${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/spool-<hash>/spool, where <hash>
# is a sha256 of the api module's files (bin/ left out), so an uncommitted
# edit builds anew. A test never writes the checkout (developer guide
# 2.12.2): a user who may read the tree but not write it runs these tests
# too (b24-02, SPL-6002). A hit touches its dir, so the prune ranks by last
# use: the newest 5 are kept, older ones go after a day unused.
t_spool_bin() {
  local mod="$T_REPO/csi-spl-api/src/go/spool-hub-api" b key dir
  b="$mod/bin/spool"
  if [ ! -x "$b" ]; then
    key="$(cd "$mod" && find . -path ./bin -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum)" || return 1
    dir="${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl/spool-${key:0:16}"
    b="$dir/spool"
    if [ ! -x "$b" ]; then
      mkdir -p "$dir" || return 1
      # Built under a per-process name, then renamed: two tests building at
      # once never run a half-written binary.
      if ! bash "$T_REPO/csi-spl-api/src/bash/build.sh" "$b.$BASHPID" >/dev/null; then
        rm -f "$b.$BASHPID"; return 1
      fi
      mv -f "$b.$BASHPID" "$b" || return 1
      t_spool_bin_prune "${dir%/*}"
    else
      touch "$dir" 2>/dev/null || true
    fi
  fi
  export SPOOL_BIN="$b"
}
t_spool_bin_prune() {  # CACHE_DIR
  local d
  find "$1" -mindepth 1 -maxdepth 1 -type d -name 'spool-*' -printf '%T@ %p\n' 2>/dev/null |
    sort -rn | tail -n +6 | cut -d' ' -f2- | while IFS= read -r d; do
      [ -n "$(find "$d" -maxdepth 0 -mmin +1440)" ] && rm -rf -- "$d"
    done
  return 0
}
