#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Test suite for do_sweep_seat_scratch (SPL-6812): the <agent-id>-* scratch
# and Go cache dirs under the scratch root of agents live on no box, idle
# 24 h, unheld, on the root's filesystem, are removed; nothing else.
# Runs in a mktemp root with a fake live list, a fake lsof and a fake stat;
# SEAT_SCRATCH_SUDO=0 with the test flag SEAT_SCRATCH_OWN_PROCS=1, so nothing
# outside $T is read as root or touched. Each run sets ./run's "set -u -o
# pipefail" (run.sh do_set_vars) in its child bash: case 9 is red without it.
#   1. DRY_RUN=1 (the default) plans the two removable dirs (g-453-gocache,
#      the dashless g388-s76-cache-base) with size and idle age, the summary
#      line counts them, nothing is removed, exit 0
#   2. KEEP reasons, one each: no-agent-id (node-v22.23.5-linux-x64, never
#      even named), live-id (c-168 live as "box1: c-168", the dir c168-r7),
#      recent (an old dir holding a file touched now), open-file (fake lsof),
#      symlink (to an old dir outside the root, target untouched), not-a-dir
#      (a plain file), other-fs (fake stat device)
#   3. DRY_RUN=0 removes exactly the two, keeps every other child, exit 0
#   4. SEAT_SCRATCH_AGE_H=1 removes an idle-2 h dir the 24 h default keeps
#   5. live sources (no SEAT_SCRATCH_LIVE_IDS): an unreadable registry, a
#      tmux that fails, a lane map whose hub did not answer -> exit 2 and
#      nothing removed; all answering: the registry, tmux and lane-map ids
#      are each kept live, the rest removed
#   6. settings: bad DRY_RUN / age / no root / root a symlink / no lsof /
#      no findmnt / SEAT_SCRATCH_SUDO=0 as non-root without
#      SEAT_SCRATCH_OWN_PROCS=1 -> 2
#   7. a failed rm (a 0555 subdir, non-root only) -> WARN, exit 1
#   8. ./run -a do_sweep_seat_scratch runs it, exit 0, plan only
#   9. SEAT_SCRATCH_LSOF=proc (no lsof on the box): a real process with its
#      cwd in one dir and an open fd in another keeps both as open-file; once
#      it has exited, both are planned; under pipefail, with find exiting 1
#      on the /proc dirs it cannot read (the 8531779e fail-open)
#  10. mounts (fake findmnt): a mount whose target IS the child keeps it as
#      mount-on, a mount under it (a \x20 escaped space in the target) as
#      mount-under, a findmnt that fails as mount-unknown, all under
#      DRY_RUN=0; a mount that appears after the judge, before the rm, keeps
#      the dir "(at the rm)"; no findmnt at all -> exit 2
# CONTROL: SEAT_SCRATCH_TST_FUNC_SH=<copy without the open-file check> makes
# case 2 open-file and case 3 fail; a copy without the live check makes
# case 2 live-id fail; a copy whose mount check matches only "<dir>/" (the
# 31cee2bd needle) makes case 10 mount-on fail; a copy without "|| true" on
# the /proc find (8531779e) makes case 9 held fail.
#------------------------------------------------------------------------------
set -uo pipefail

fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }

TEST_DIR=$(cd "$(dirname "$0")" && pwd)
UTL_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
FUNC_SH="${SEAT_SCRATCH_TST_FUNC_SH:-$UTL_ROOT/src/bash/run/sweep-seat-scratch.func.sh}"

T=$(mktemp -d "${TMPDIR:-/tmp}/sss-tst.XXXXXX")
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
R="$T/root" BIN="$T/bin" OUT="$T/out"
mkdir -p "$BIN"
cd "$T" || exit 1

# fake lsof: "-w +D <dir>" prints a header and one row when <dir> is listed in $T/open
# a dir listed in $T/arm also creates $T/late, so the fake findmnt adds $T/mounts-late from then on
cat >"$BIN/lsof" <<EOF
#!/bin/bash
d="\${3:-}"
grep -qxF -- "\$d" "$T/arm" 2>/dev/null && touch "$T/late"
grep -qxF -- "\$d" "$T/open" 2>/dev/null && printf 'COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\ngo 4242 u 3r REG 8,1 10 99 %s/x\n' "\$d"
exit 0
EOF
# fake stat: a path listed in $T/otherfs reads device 999
cat >"$BIN/stat" <<EOF
#!/bin/bash
for a in "\$@"; do grep -qxF -- "\$a" "$T/otherfs" 2>/dev/null && { echo 999; exit 0; }; done
exec stat "\$@"
EOF
# fake findmnt: the targets in $T/mounts (+ $T/mounts-late once $T/late exists); fails when $T/fm-fail exists
cat >"$BIN/findmnt" <<EOF
#!/bin/bash
[[ -e "$T/fm-fail" ]] && exit 1
cat "$T/mounts" 2>/dev/null
[[ -e "$T/late" ]] && cat "$T/mounts-late" 2>/dev/null
exit 0
EOF
chmod +x "$BIN/lsof" "$BIN/stat" "$BIN/findmnt"

old() { touch -h -d '3 days ago' "$@"; }
# setup: a fresh root with one child per case, all 3 days idle unless said
setup() {
  chmod -R u+w "$R" 2>/dev/null; rm -rf "$R" "$T/outside"; mkdir -p "$R" "$T/outside/old"
  local d
  for d in g-453-gocache g388-s76-cache-base c168-r7 c-200-recent g-655-rev-abc a-300-open c-400-otherfs node-v22.23.5-linux-x64; do
    mkdir -p "$R/$d/sub"; head -c 2000000 /dev/zero >"$R/$d/sub/blob"
  done
  ln -s "$T/outside/old" "$R/c-111-link"
  echo log >"$R/c-112-log"
  find "$R" "$T/outside" -exec touch -h -d '3 days ago' {} +
  touch "$R/c-200-recent/sub/blob"
  printf '%s\n' "$R/a-300-open" >"$T/open"
  printf '%s\n' "$R/c-400-otherfs" >"$T/otherfs"
  rm -f "$T/mounts" "$T/mounts-late" "$T/late" "$T/arm" "$T/fm-fail"
}
# g-655-rev-abc stays live through every case below except 5: it is kept as live-id too
LIVE='box1: c-168 g-655@box2'
# run_fn [NAME=VALUE...]: the action on the fixture; NOLIVE=1 unsets the live list
run_fn() {
  local pre=() lv=(SEAT_SCRATCH_LIVE_IDS="$LIVE")
  [[ "${NOLIVE:-0}" == 1 ]] && pre=(-u SEAT_SCRATCH_LIVE_IDS) lv=()
  env "${pre[@]}" SEAT_SCRATCH_ROOT="$R" SEAT_SCRATCH_SUDO=0 SEAT_SCRATCH_OWN_PROCS=1 SEAT_SCRATCH_LSOF="$BIN/lsof" SEAT_SCRATCH_STAT="$BIN/stat" SEAT_SCRATCH_FINDMNT="$BIN/findmnt" \
    "${lv[@]}" "$@" bash -c 'set -u -o pipefail; . "$1"; do_sweep_seat_scratch' _ "$FUNC_SH" >"$OUT" 2>&1
}
has() { grep -qF -- "$1" "$OUT"; }
kept_all() { local d; for d in c168-r7 c-200-recent g-655-rev-abc a-300-open c-400-otherfs node-v22.23.5-linux-x64 c-112-log; do [[ -e "$R/$d" ]] || return 1; done; [[ -L "$R/c-111-link" && -d "$T/outside/old" ]]; }

# 1. dry run
setup; run_fn; r=$?
if [[ "$r" == 0 ]] && has "PLAN remove $R/g-453-gocache (" && has "PLAN remove $R/g388-s76-cache-base (" \
  && grep -qE "PLAN remove $R/g-453-gocache \([0-9.]+ MB, idle (7[1-3]) h\)" "$OUT" \
  && has "would remove 2 dir(s)" && [[ -d "$R/g-453-gocache" && -d "$R/g388-s76-cache-base" ]] && kept_all; then
  pass "1. DRY_RUN=1 plans the two dead, idle dirs with size and idle age, removes nothing"
else fail "1. dry run rc=$r: $(cat "$OUT")"; fi

# 2. each KEEP reason
for want in "c168-r7: live-id c-168" "g-655-rev-abc: live-id g-655" "c-200-recent: recent" "a-300-open: open-file" \
    "c-111-link: symlink" "c-112-log: not-a-dir" "c-400-otherfs: other-fs"; do
  if has "KEEP $R/$want"; then pass "2. KEEP $want"; else fail "2. no 'KEEP $R/$want': $(grep KEEP "$OUT")"; fi
done
if ! has node-v22 && has "1 with no agent id"; then pass "2. a child with no agent id is never named, only counted"
else fail "2. no-agent-id: $(cat "$OUT")"; fi

# 3. live run
setup; run_fn DRY_RUN=0; r=$?
if [[ "$r" == 0 && ! -e "$R/g-453-gocache" && ! -e "$R/g388-s76-cache-base" ]] && kept_all \
  && has "DO remove $R/g-453-gocache (" && has "removed 2 dir(s)" && has "failed 0"; then
  pass "3. DRY_RUN=0 removes exactly the two, every other child kept"
else fail "3. live rc=$r: $(cat "$OUT"); left: $(ls "$R" | tr '\n' ' ')"; fi

# 4. age override
setup; find "$R/g-453-gocache" -exec touch -d '2 hours ago' {} +
run_fn; a=$(grep -c "PLAN remove $R/g-453-gocache" "$OUT"); run_fn SEAT_SCRATCH_AGE_H=1; b=$(grep -c "PLAN remove $R/g-453-gocache" "$OUT")
if [[ "$a" == 0 && "$b" == 1 ]]; then pass "4. an idle-2 h dir: kept at 24 h, planned with SEAT_SCRATCH_AGE_H=1"
else fail "4. age override a=$a b=$b"; fi

# 5. live sources
S="$T/spool"; mkdir -p "$S"
printf 'c-168\tx\n' >"$S/registry.tsv"
printf '#!/bin/sh\necho "box2: g-655 notes"\n' >"$BIN/tmux-ok"; printf '#!/bin/sh\nexit 1\n' >"$BIN/tmux-bad"
printf '#!/bin/sh\necho '"'"'{"hub":"ok","lanes":[{"agent_id":"a-300@box2","state":"live"},{"agent_id":"g-453","state":"closed"}],"load":[{"busy_ids":["c-400"],"seat_ids":[]}]}'"'"'\n' >"$BIN/lm-ok"
printf '#!/bin/sh\necho '"'"'{"hub":"down","lanes":[]}'"'"'\n' >"$BIN/lm-down"
chmod +x "$BIN"/tmux-* "$BIN"/lm-*
src() { NOLIVE=1 run_fn SPOOL_ROOT="$S" SPOOL_TMUX_SOCKET="$T/sock" DRY_RUN=0 "$@"; }
for c in "SPOOL_ROOT=$T/nospool:registry" "SEAT_SCRATCH_TMUX=$BIN/tmux-bad:tmux" "SEAT_SCRATCH_LANE_MAP=$BIN/lm-down:lane map"; do
  setup; src SEAT_SCRATCH_TMUX="$BIN/tmux-ok" SEAT_SCRATCH_LANE_MAP="$BIN/lm-ok" "${c%%:*}"; r=$?
  if [[ "$r" == 2 && -d "$R/g-453-gocache" ]] && has FATAL && ! has "DO remove"; then pass "5. ${c##*:} does not answer -> exit 2, nothing removed"
  else fail "5. ${c##*:}: rc=$r $(cat "$OUT")"; fi
done
setup; src SEAT_SCRATCH_TMUX="$BIN/tmux-ok" SEAT_SCRATCH_LANE_MAP="$BIN/lm-ok"; r=$?
if [[ "$r" == 0 ]] && has "KEEP $R/c168-r7: live-id c-168" && has "KEEP $R/g-655-rev-abc: live-id g-655" \
  && has "KEEP $R/a-300-open: live-id a-300" && has "KEEP $R/c-400-otherfs: other-fs" && [[ ! -e "$R/g-453-gocache" ]]; then
  pass "5. registry, tmux and lane-map ids are live; a closed lane's dir is removed"
else fail "5. all sources: rc=$r $(cat "$OUT")"; fi

# 6. settings
setup; ln -s "$R" "$T/rootlink"
for c in "DRY_RUN=2" "SEAT_SCRATCH_AGE_H=0" "SEAT_SCRATCH_AGE_H=x" "SEAT_SCRATCH_ROOT=$T/none" "SEAT_SCRATCH_ROOT=$T/rootlink" "SEAT_SCRATCH_LSOF=$T/no-lsof" "SEAT_SCRATCH_FINDMNT=$T/no-findmnt" $([[ "$(id -u)" != 0 ]] && echo SEAT_SCRATCH_OWN_PROCS=0); do
  run_fn "$c"; r=$?
  if [[ "$r" == 2 ]] && has FATAL && [[ -d "$R/g-453-gocache" ]]; then pass "6. $c -> exit 2"; else fail "6. $c rc=$r $(cat "$OUT")"; fi
done

# 7. a failed rm
if [[ "$(id -u)" != 0 ]]; then
  setup; chmod 0555 "$R/g-453-gocache/sub"; run_fn DRY_RUN=0; r=$?
  if [[ "$r" == 1 ]] && has "WARN cannot remove $R/g-453-gocache" && has "failed 1" && [[ ! -e "$R/g388-s76-cache-base" ]]; then
    pass "7. a failed rm is a WARN, counted, exit 1; the next dir still goes"
  else fail "7. failed rm rc=$r $(cat "$OUT")"; fi
else echo "SKIP: 7. running as root, a 0555 dir cannot stop rm"; fi

# 8. ./run
if [[ -z "${SEAT_SCRATCH_TST_FUNC_SH:-}" ]]; then
  setup
  (cd "$UTL_ROOT" && SEAT_SCRATCH_ROOT="$R" SEAT_SCRATCH_SUDO=0 SEAT_SCRATCH_OWN_PROCS=1 SEAT_SCRATCH_LSOF="$BIN/lsof" SEAT_SCRATCH_STAT="$BIN/stat" SEAT_SCRATCH_FINDMNT="$BIN/findmnt" \
    SEAT_SCRATCH_LIVE_IDS="$LIVE" ./run -a do_sweep_seat_scratch) >"$OUT" 2>&1; r=$?
  if [[ "$r" == 0 ]] && has "PLAN remove $R/g-453-gocache" && ! has FATAL && [[ -d "$R/g-453-gocache" ]]; then
    pass "8. ./run -a do_sweep_seat_scratch runs it (exit 0, plan only)"
  else fail "8. ./run rc=$r $(tail -5 "$OUT")"; fi
fi

# 9. the /proc open-file check
setup; : >"$T/open"
mkdir -p "$R/c-501-cwd" "$R/c-502-fd"; echo x >"$R/c-502-fd/f"; find "$R/c-501-cwd" "$R/c-502-fd" -exec touch -d '3 days ago' {} +
(cd "$R/c-501-cwd" && exec 3<"$R/c-502-fd/f" && exec sleep 300) & hold=$!
for _ in $(seq 100); do [[ "$(readlink "/proc/$hold/fd/3" 2>/dev/null)" == "$R/c-502-fd/f" ]] && break; sleep 0.1; done
run_fn SEAT_SCRATCH_LSOF=proc; r=$?
if [[ "$r" == 0 ]] && has "KEEP $R/c-501-cwd: open-file" && has "KEEP $R/c-502-fd: open-file" && has "open_check=proc"; then
  pass "9. /proc check: a process's cwd and its open fd keep their dirs"
else fail "9. /proc held rc=$r: $(cat "$OUT")"; fi
kill "$hold" 2>/dev/null; wait "$hold" 2>/dev/null
run_fn SEAT_SCRATCH_LSOF=proc; r=$?
if [[ "$r" == 0 ]] && has "PLAN remove $R/c-501-cwd (" && has "PLAN remove $R/c-502-fd ("; then
  pass "9. /proc check: once the process is gone both are planned"
else fail "9. /proc released rc=$r: $(cat "$OUT")"; fi

# 10. mounts
setup; mkdir -p "$R/c-600 sp/sub"; find "$R/c-600 sp" -exec touch -d '3 days ago' {} +
printf '%s\n' /proc "$R/g-453-gocache" "$R/c-600\\x20sp/sub" >"$T/mounts"
printf '%s\n' "$R/g388-s76-cache-base" >"$T/mounts-late"; printf '%s\n' "$R/g388-s76-cache-base" >"$T/arm"
run_fn DRY_RUN=0; r=$?
for want in "g-453-gocache: mount-on" "c-600 sp: mount-under" "g388-s76-cache-base: mount-on (at the rm)"; do
  if [[ "$r" == 0 ]] && has "KEEP $R/$want"; then pass "10. KEEP $want"; else fail "10. no 'KEEP $R/$want' rc=$r: $(cat "$OUT")"; fi
done
if [[ -f "$R/g-453-gocache/sub/blob" && -d "$R/c-600 sp/sub" && -f "$R/g388-s76-cache-base/sub/blob" ]] && has "removed 0 dir(s)"; then
  pass "10. nothing under a mounted dir is removed"
else fail "10. mounted dirs touched: $(cat "$OUT")"; fi
setup; touch "$T/fm-fail"; run_fn DRY_RUN=0; r=$?
if [[ "$r" == 0 && -d "$R/g-453-gocache" ]] && has "KEEP $R/g-453-gocache: mount-unknown, findmnt failed" && has "removed 0 dir(s)"; then
  pass "10. a findmnt that fails keeps every dir (mount-unknown)"
else fail "10. findmnt failed rc=$r: $(cat "$OUT")"; fi

echo "fails=$fails"
((fails == 0))
