#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spl_box_env_apply (SPL-7870): a fleet box's SPL_WS_BASE,
#          SPOOL_TMUX_SOCKET, SPOOL_FLEET_ROOT and SPL_GO_BIN come from its
#          box config, not from a hand-typed env.
#   1. a box config with the four keys: each is exported, ~/ is $HOME,
#      SPL_GO_BIN goes first on PATH, one INFO line per key
#   2. a value set in the environment wins and is not logged
#   3. no box config: nothing is set, rc 0
#   4. a relative path, or an SPL_GO_BIN with no go, is a FATAL
#   5. box-config.sh accepts the four keys
#   6. wiring: do_spl_desk_fleet_seat reads the claim under the box config's
#      SPL_WS_BASE. RED CONTROL: the same run with the key absent does not
#      see that claim
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

mkdir -p "$T/hm/go/bin" "$T/hm/ws" "$T/nogo"
printf '#!/bin/sh\necho go1.99\n' >"$T/hm/go/bin/go"; chmod +x "$T/hm/go/bin/go"
cat >"$T/box.env" <<'BOX'
SPL_WS_BASE=~/ws
export SPOOL_TMUX_SOCKET="~/tmux.sock"
SPOOL_FLEET_ROOT=~/root  # the harness root
SPL_GO_BIN=~/go/bin
BOX

# sc <box env file> <bash snippet>: the snippet after the orc funcs, SPOOL_TEST=1
sc() {
  local f="$1"; shift
  env -u SPL_WS_BASE -u SPOOL_TMUX_SOCKET -u SPOOL_FLEET_ROOT -u SPL_GO_BIN \
    HOME="$T/hm" SPOOL_TEST=1 SPOOL_BOX_ENV="$f" PROJ_PATH="$PROJ_ROOT" "$@"
}
run_apply() {
  local f="$1"; shift
  sc "$f" "$@" bash -c '
    do_log() { echo "$*"; }
    for x in "$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "$x"; done
    spl_box_env_apply; rc=$?
    echo "rc=$rc"
    echo "ws=${SPL_WS_BASE:-} sock=${SPOOL_TMUX_SOCKET:-} fleet=${SPOOL_FLEET_ROOT:-} go=${SPL_GO_BIN:-}"
    echo "path1=${PATH%%:*} gov=$(go version 2>/dev/null)"
    bash -c "echo child=\${SPL_WS_BASE:-}"' >"$T/o" 2>&1
}

# --- 1. the four keys ------------------------------------------------------------
H="$T/hm"
run_apply "$T/box.env"
grep -qx 'rc=0' "$T/o" && grep -qx "ws=$H/ws sock=$H/tmux.sock fleet=$H/root go=$H/go/bin" "$T/o" \
  && grep -qx "path1=$H/go/bin gov=go1.99" "$T/o" && grep -qx "child=$H/ws" "$T/o" \
  && [[ "$(grep -c '^INFO .*(box config ' "$T/o")" == 4 ]] \
  && pass "1. the four keys are exported from the box config, go first on PATH" || fail "1. $(cat "$T/o")"

# --- 2. the environment wins -------------------------------------------------------
run_apply "$T/box.env" SPL_WS_BASE=/srv/own-ws
grep -q '^ws=/srv/own-ws ' "$T/o" && ! grep -q '^INFO SPL_WS_BASE' "$T/o" \
  && pass "2. SPL_WS_BASE set in the env wins, not logged" || fail "2. $(cat "$T/o")"

# --- 3. no box config ----------------------------------------------------------------
run_apply ""
grep -qx 'rc=0' "$T/o" && grep -qx 'ws= sock= fleet= go=' "$T/o" && ! grep -q '^INFO' "$T/o" \
  && pass "3. no box config: nothing set, rc 0" || fail "3. $(cat "$T/o")"

# --- 4. bad values -----------------------------------------------------------------------
printf 'SPL_WS_BASE=ws\n' >"$T/rel.env"
run_apply "$T/rel.env"
grep -qx 'rc=1' "$T/o" && grep -q "FATAL box config SPL_WS_BASE must be an absolute path, got: 'ws'" "$T/o" \
  && pass "4. a relative SPL_WS_BASE is a FATAL" || fail "4. relative: $(cat "$T/o")"
printf 'SPL_GO_BIN=%s\n' "$T/nogo" >"$T/nogo.env"
run_apply "$T/nogo.env"
grep -qx 'rc=1' "$T/o" && grep -q "holds no executable go" "$T/o" \
  && pass "4. an SPL_GO_BIN with no go is a FATAL" || fail "4. nogo: $(cat "$T/o")"

# --- 5. box-config.sh writes them ----------------------------------------------------------
BC="$PROJ_ROOT/src/bash/features/spawn-agents/scripts/box-config.sh"
: >"$T/w.env"
if SPOOL_TEST=1 SPOOL_ROOT="$T" SPOOL_BOX_ENV="$T/w.env" bash "$BC" SPL_WS_BASE=~/ws SPOOL_TMUX_SOCKET=/x/t.sock \
     SPOOL_FLEET_ROOT=/x/root SPL_GO_BIN=/x/go/bin >"$T/o" 2>&1 \
   && [[ "$(grep -cE '^(SPL_WS_BASE|SPOOL_TMUX_SOCKET|SPOOL_FLEET_ROOT|SPL_GO_BIN)=' "$T/w.env")" == 4 ]]; then
  pass "5. box-config.sh accepts and writes the four keys"
else fail "5. box-config: $(cat "$T/o" "$T/w.env")"; fi

# --- 6. wiring through do_spl_desk_fleet_seat ------------------------------------------------
printf 't9\n' >"$T/hm/ws/claim"
seat() {
  sc "$1" bash -c '
    do_log() { echo "$*"; }
    for x in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/*.func.sh; do source "$x"; done
    do_spl_desk_cnf() { echo "CNF-REACHED"; return 1; }
    do_spl_desk_fleet_seat' >"$T/o" 2>&1
}
seat "$T/box.env"
grep -q "this box belongs to workspace 't9' alone" "$T/o" && ! grep -q CNF-REACHED "$T/o" \
  && pass "6. the fleet seat reads the claim under the box config's SPL_WS_BASE" || fail "6. wiring: $(cat "$T/o")"
grep -v '^SPL_WS_BASE=' "$T/box.env" >"$T/nobase.env"
seat "$T/nobase.env"
grep -q CNF-REACHED "$T/o" && ! grep -q "'t9'" "$T/o" \
  && pass "6. RED CONTROL: without the key the claim there is not seen" || fail "6. control: $(cat "$T/o")"

[[ "$fails" -eq 0 ]] && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
