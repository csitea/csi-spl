#!/usr/bin/env bash
# p14-02 (SPL-5819): the store and hub Postgres groups of hub-pg.tst.sh share
# ONE pool of HUB_PG_GROUP_JOBS slots (hub-pg-pool.inc.sh). No Postgres: the
# real store_group(s) / hub_group(s) functions are read out of hub-pg.tst.sh
# and launched by its own package loop, with
# group_db and pg_go_test stubbed. Each stub records its start and end, then
# waits until the pool is full (the cap running) or every group has started,
# so the peak number running at once is the pool's, not the stubs' timing.
# Asserts: peak == the cap (3 and 1; 8 for a cap above the group count),
# every group of both lists runs exactly once, one red group fails the gate
# by its name while the others still run, and a cap that is not a whole
# number >= 1 is refused. SPL-7270: a group whose go test panicked "test
# timed out" says TIMED OUT and names SPOOL_TEST_GO_TIMEOUT in its FAIL line
# (the pre-push gate reads that line); a plain red group (hub b) does not.
# SPL-9770: a package is compiled once, before its first group, with the
# flags its groups use (else every group compiles it again, side by side), and
# a hub package that does not build is red without starting a group.
# SPL-10028: the side suites (wsdoc, auth, ...) and the hub compile count in
# the peak too: the package loop of hub-pg.tst.sh itself is run, and on a box
# the cap follows the cores (pool x GOMAXPROCS <= half of them), at nice 19.
# CONTROL (the commit body): run against the
# pre-pool hub-pg.tst.sh (HUB_PG_TST=<its path>) it reads peak 2 at cap 3.
# Usage: bash csi-spl-api/src/bash/tests/hub-pg-pool.tst.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HUB_PG_TST="${HUB_PG_TST:-$HERE/hub-pg.tst.sh}"
STUB_WAIT="${STUB_WAIT:-10}" # s a stub waits for a full pool before it ends anyway (a broken pool)
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fails=0
fail() { echo "FAIL - $*"; fails=$((fails + 1)); }

# shellcheck source=store-pg-groups.inc.sh
source "$HERE/store-pg-groups.inc.sh"
# shellcheck source=hub-pg-groups.inc.sh
source "$HERE/hub-pg-groups.inc.sh"
# shellcheck source=hub-pg-pool.inc.sh
source "$HERE/hub-pg-pool.inc.sh"
GROUPS_N=$((${#STORE_PG_GROUPS[@]} + ${#HUB_PG_GROUPS[@]}))
SIDES=(wsdoc auth repodocs channelmove workspacedel)
TOTAL=$((GROUPS_N + ${#SIDES[@]}))
# shellcheck disable=SC2034 # read by the functions eval-ed below
GO_TEST_TIMEOUT=20m
# The functions under test, verbatim from hub-pg.tst.sh (it refuses to be sourced).
fns="$(awk '/^((store|hub)_groups?|group_fail|side_(suite|chain))\(\) \{/ { on = 1 } on { print } on && /^\}/ { on = 0 }' "$HUB_PG_TST")"
if ! grep -q '^store_groups() {' <<<"$fns" || ! grep -q '^hub_groups() {' <<<"$fns" || ! grep -q '^group_fail() {' <<<"$fns"; then
  echo "FAIL - no store_groups/hub_groups/group_fail in $HUB_PG_TST"; exit 1
fi
eval "$fns"
loop="$(awk '/^for pkg in store wsdoc / { on = 1 } on { print } on && /^done/ { exit }' "$HUB_PG_TST")"
[ -n "$loop" ] || { echo "FAIL - no package loop in $HUB_PG_TST"; exit 1; }

group_db() { :; }
db_lock() { :; }
pg_compile() { stub_log "C $1"; sleep 0.3; stub_log "D $1"; [ "$1" != "${STUB_NOBUILD:-}" ]; } # <dir>; a fixture: a compile takes a while
stub_log() { # <line>: append under the lock, so the log order is the event order
  ( flock 8; echo "$1" >>"$T/run/log" ) 8>"$T/run/lock"
}
stub_running() { awk '$1 ~ /[SC]/ { r++ } $1 ~ /[ED]/ { r-- } END { print r + 0 }' "$T/run/log"; }
stub_started() { grep -c '^S ' "$T/run/log"; }
WORK="$T/run" # group_fail reads the go test output pg_go_test tees to $WORK/go-<tag>.out
pg_go_test() { # <db> <dir> <tag> ...: start, wait for a full pool, end; red for STUB_FAIL, timed out for STUB_TIMEOUT
  local tag="$3" i
  stub_log "S $tag"
  for ((i = 0; i < STUB_WAIT * 20; i++)); do
    [ "$(stub_running)" -ge "$CAP" ] || [ "$(stub_started)" -ge "$TOTAL" ] && break
    sleep 0.05 # a fixture: the stub plays a group that is still running
  done
  stub_log "E $tag"
  if [ "$tag" = "${STUB_TIMEOUT:-}" ]; then printf 'panic: test timed out after 20m0s\n\trunning tests:\n' >"$WORK/go-$tag.out"; return 1; fi
  echo "--- FAIL: TestStub" >"$WORK/go-$tag.out"
  [ "$tag" != "${STUB_FAIL:-}" ]
}

launch() { # <cap>: every chain, by hub-pg.tst.sh's own package loop; prints their output, returns 1 if one is red
  local rc=0 p pids=()
  CAP="$1"
  rm -rf "$T/run" && mkdir -p "$T/run" && : >"$T/run/log"
  pg_pool_open "$T/run" "$CAP" || return 2
  eval "$loop"
  for p in "${pids[@]}"; do wait "$p" || rc=1; done
  return "$rc"
}
peak() { awk '$1 ~ /[SC]/ { r++; if (r > p) p = r } $1 ~ /[ED]/ { r-- } END { print p + 0 }' "$T/run/log"; }
each_once() { # every group of both lists and every side suite started exactly once
  local g want=("${SIDES[@]}") got
  for g in "${STORE_PG_GROUPS[@]}"; do want+=("store-$g"); done
  for g in "${HUB_PG_GROUPS[@]}"; do want+=("hub-$g"); done
  got="$(grep '^S ' "$T/run/log" | cut -d' ' -f2 | sort)"
  [ "$got" = "$(printf '%s\n' "${want[@]}" | sort)" ] || { echo "ran: $(tr '\n' ' ' <<<"$got")"; return 1; }
}

for c in 3:3 1:1 "16:$TOTAL"; do
  cap="${c%%:*}" peak_want="${c#*:}"
  out="$(launch "$cap")"; rc=$?
  p="$(peak)"
  [ "$rc" -eq 0 ] || fail "cap $cap: the gate went red: $out"
  if [ "$p" -eq "$peak_want" ]; then echo "ok   - HUB_PG_GROUP_JOBS=$cap: peak $p groups at once"
  else fail "HUB_PG_GROUP_JOBS=$cap: peak $p groups at once, want $peak_want"; fi
  if e="$(each_once)"; then echo "ok   - HUB_PG_GROUP_JOBS=$cap: each of the $TOTAL groups and side suites ran exactly once"
  else fail "HUB_PG_GROUP_JOBS=$cap: not every group exactly once: $e"; fi
  [ "$(grep -c '^ok   - \(store\|hub\) group ' <<<"$out")" -eq "$GROUPS_N" ] || fail "cap $cap: not $GROUPS_N ok lines: $out"
done

out="$(STUB_FAIL=hub-b launch 3)"; rc=$?
if [ "$rc" -ne 0 ] && grep -q '^FAIL - hub group b after [0-9]* s$' <<<"$out"; then
  echo "ok   - a red group (hub b) fails the gate and names its group"
else fail "red hub b: rc=$rc $out"; fi
if each_once >/dev/null && [ "$(grep -c '^ok   - ' <<<"$out")" -eq $((GROUPS_N - 1)) ]; then
  echo "ok   - a red group does not stop the others: the other $((GROUPS_N - 1)) ran green"
else fail "red hub b stopped others: $out"; fi

out="$(STUB_FAIL=auth launch 1)"; rc=$?
if [ "$rc" -ne 0 ] && grep -q '^FAIL - side group auth after [0-9]* s$' <<<"$out" && each_once >/dev/null; then
  echo "ok   - a red side suite (auth) fails the gate by its name, the others still run"
else fail "red auth: rc=$rc $out"; fi

# SPL-10028: the numbers of a box, by its cores: "cores:pool:GOMAXPROCS".
limits() { # <cores> [VAR=value]...: "<jobs> <GOMAXPROCS> <nice>" as pg_box_limits sets them
  ( unset GITHUB_ACTIONS HUB_PG_GROUP_JOBS GOMAXPROCS; cores="$1"; nproc() { echo "$cores"; }
    shift
    # shellcheck disable=SC2163 # each argument is a NAME=value to export
    [ $# -eq 0 ] || export "$@"
    pg_box_limits; echo "$HUB_PG_GROUP_JOBS ${GOMAXPROCS:-unset} $(nice)" )
}
for c in 1:1:1 2:1:1 16:4:2 25:4:3; do
  IFS=: read -r cores jobs procs <<<"$c"
  got="$(limits "$cores")"
  if [ "$got" = "$jobs $procs 19" ]; then echo "ok   - $cores cores: $jobs at once x GOMAXPROCS $procs, nice 19"
  else fail "$cores cores: jobs, GOMAXPROCS, nice = $got, want $jobs $procs 19"; fi
  out="$(launch "${got%% *}")" || fail "$cores cores: the gate went red: $out"
  if [ "$(peak)" -le "$jobs" ] && e="$(each_once)"; then echo "ok   - $cores cores: peak $(peak), every suite once"
  else fail "$cores cores: peak $(peak), cap $jobs; $e"; fi
done
[ "$(limits 16 HUB_PG_GROUP_JOBS=2)" = "2 4 19" ] || fail "HUB_PG_GROUP_JOBS=2 on 16 cores: $(limits 16 HUB_PG_GROUP_JOBS=2)"
[ "$(limits 4 GITHUB_ACTIONS=true)" = "4 unset $(nice)" ] || fail "in CI: $(limits 4 GITHUB_ACTIONS=true), want 4, no GOMAXPROCS, no nice"

out="$(STUB_TIMEOUT=store-a launch 3)"; rc=$?
if [ "$rc" -ne 0 ] && grep -q '^FAIL - store group a after [0-9]* s: go test TIMED OUT (-timeout 20m; raise it with SPOOL_TEST_GO_TIMEOUT)$' <<<"$out"; then
  echo "ok   - a group whose go test timed out (store a) says TIMED OUT and names SPOOL_TEST_GO_TIMEOUT"
else fail "timed-out store a: rc=$rc $out"; fi
grep -q 'TIMED OUT' <<<"$(STUB_FAIL=hub-b launch 3)" && fail "a plain red group (hub b) read TIMED OUT"

# SPL-9770: one compile per package, before its groups.
out="$(launch 3)"
if [ "$(grep -c '^C hub$' "$T/run/log")" -eq 1 ] && [ "$(grep -m1 -E '^(C|S) hub' "$T/run/log")" = "C hub" ]; then
  echo "ok   - the hub package is compiled once, before its first group"
else fail "hub compile: $(grep hub "$T/run/log" | tr '\n' ' ')"; fi
out="$(STUB_NOBUILD=hub launch 3)"; rc=$?
if [ "$rc" -ne 0 ] && ! grep -q '^S hub' "$T/run/log"; then echo "ok   - a hub package that does not build is red and starts no hub group"
else fail "hub does not build: rc=$rc $(tr '\n' ' ' <"$T/run/log")"; fi
c_at="$(grep -nE '^pg_compile store( |$)' "$HUB_PG_TST" | cut -d: -f1)" l_at="$(grep -nE '^for pkg in store wsdoc ' "$HUB_PG_TST" | cut -d: -f1)"
if [ -n "$c_at" ] && [ -n "$l_at" ] && [ "$c_at" -lt "$l_at" ]; then echo "ok   - the store package is compiled before the package loop starts its groups"
else fail "pg_compile store (line '$c_at') is not before the package loop (line '$l_at')"; fi
build_flags() { # <cover dir or ''> <function> <arg...>: its go test flags that name a compile, by a stub go
  ( eval "$(awk '/^pg_(compile|go_test)\(\) \{/ { on = 1 } on { print } on && /^\}/ { on = 0 }' "$HUB_PG_TST")"
    app_dsn() { :; }; rt_dsn() { :; }; login_dsn() { :; }
    go() { echo "cgo=$CGO_ENABLED $*" >"$T/go.args"; }
    export MOD="$T" SQL_DIR="$T" SPL_COVER_DIR="$1"; shift; "$@" >/dev/null
    sed -E 's/ -(count|timeout)[= ][^ ]+| -(run|skip) [^ ]+//g; s/(-coverprofile) [^ ]+/\1/' "$T/go.args" )
}
for cov in '' "$T"; do
  a="$(build_flags "$cov" pg_compile hub)" b="$(build_flags "$cov" pg_go_test db hub hub-a -run '^TestA')"
  if [ -n "$a" ] && [ "$a" = "$b" ]; then echo "ok   - the compile and a group build alike${cov:+, with coverage}: $a"
  else fail "the compile builds '$a', a group '$b': the group compiles again"; fi
done

for bad in 0 x 03 ''; do
  rm -rf "$T/run" && mkdir -p "$T/run"
  if err="$(pg_pool_open "$T/run" "$bad" 2>&1)"; then fail "HUB_PG_GROUP_JOBS='$bad' accepted"
  elif grep -q "HUB_PG_GROUP_JOBS must be a whole number >= 1 (got '$bad')" <<<"$err"; then
    echo "ok   - HUB_PG_GROUP_JOBS='$bad' refused"
  else fail "HUB_PG_GROUP_JOBS='$bad': $err"; fi
done

[ "$fails" -eq 0 ] || { echo "FAIL - hub-pg-pool: $fails failure(s)"; exit 1; }
echo "ALL hub-pg-pool CHECKS PASSED"
