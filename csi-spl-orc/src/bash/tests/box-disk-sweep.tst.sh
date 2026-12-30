#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box disk sweep's steps and its cron line, on fixtures in a
# mktemp dir (the session step has its own test, spl-session-prune.tst.sh).
#   1. do_tmp_stale_sweep: the dry run removes nothing; DRY_RUN=0 removes ONLY
#      the idle go-build / tmp.X (read-only Go module cache inside too) /
#      Test* / *-gocache entries, never a recent
#      one, one a process works in, a symlink (or its target) or a name of
#      another shape
#   1b. dead-lane dirs /tmp/<agent-id>-*: planned only when no process holds
#      it, the agent is not live and it is older than TMP_STALE_LANE_AGE_H
#      (24); kept when held, live or young; c256-tmp is no agent id; with no
#      live-lane guard (no registry, or tmux unlistable) a lane dir is kept
#   1c. a lane dir is kept when the age scan cannot read all of it (a 000
#      subdir holding a fresh file: `unreadable`) or when it is a linked git
#      worktree (a top-level .git file: `worktree`, do_wt_dead_sweep's)
#   2. do_wt_dead_sweep: DRY_RUN=0 removes ONLY the dead, clean, landed, idle
#      worktree (and its merged branch); keeps a role seat, an alive record, a
#      dirty one, one off the trunk, a recent one and one a process works in
#   2b. WT_SWEEP_TMP_ROOT (SPL-6128): a dead lane's <agent-id>-<rest> worktree
#      directly under it is planned, then removed with its branch (RED CONTROL:
#      without the knob nothing under it is named); an alive record and a role
#      seat keep theirs; a dashless (c913-x) or non-id (x-review) name is never
#      named; WT_ROOT's trees are judged as before; a WT_ROOT whose parent is
#      missing names only the tmp root's tree (R7 W1)
#   3. do_box_disk_sweep: runs the steps in order with DRY_RUN and the docker
#      age passed on, the workdirs step as csi-spl-utl's ./run -a
#      do_sweep_workdirs with the measured free % (its own test:
#      workdir-sweep.tst.sh), a failing step does not stop the next (rc 1), an
#      unknown step is refused, a held lock skips
#   3b. the free-space trigger, on a planted free %: 50 runs the normal
#      limits (72h / 1440 min / go cap 8 GB), 10 the low ones (12h / 360 /
#      3 GB), 3 the crit ones (2h / 60 / 1 GB) and, still under 7% after, ONE note to the orchestrator
#      (CONTROLS: 15 and 7, the boundaries, are not low / crit; the dry run
#      only plans the note); the gate skips a normal tick younger than 4 h
#      but never a low one
#   3d. /var/tmp (and each other root that exists, /var/tmp/claude): the /tmp name shapes never touch a lane leftover (RED
#      CONTROL); TMP_STALE_ANY=1 removes a planted idle 1 MB one and reports
#      it, keeps a live lane's, a recent one and a dot entry; the vartmp and
#      logs steps never run at the normal level (CONTROL), run at low (72 h)
#      and crit (24 h)
#   3f. a lane dir holding another user's subdirs (planted via sudo -n as
#      nobody) is removed as each owner, in ONE line; RED CONTROL: a root-owned
#      child it cannot remove gives ONE `SKIP not-owner` line, no "Permission
#      denied" line per file; a plain idle dir is still removed, a fresh one kept
#   3e. the logs step on a stubbed logrotate: the dry run touches nothing; a
#      planted 2 MB log over 1M is rotated once and the DONE line reports the
#      measured delta; RED CONTROL: under the limit nothing is rotated, 0 B
#   3c. the build cache cap, through the REAL docker step on a stubbed docker
#      (sat buildx: --keep-storage only): a planted 25 GB cache, all under
#      12 h old, on a 100 GB disk at the LOW level is cut to 10 GB (10%);
#      RED CONTROL: the old rule (BOX_SWEEP_BUILDER_CAP_PCT=0, until=12h
#      only) leaves all 25 GB
#   3g. the fast drop (SPL-5837): disk-top-writers.sh on a planted cgroup
#      tree prints nothing on its first call, then the deepest cgroups that
#      wrote over 1 GB since, docker scopes by name (RED CONTROL: the parent
#      slice that grew too is not a writer); the sweep at a planted 35 -> 27%
#      runs low, not normal, under the gate, names the TOP-WRITER, sends ONE
#      note and runs the sessions step last; 27 -> 18 -> 12 goes crit;
#      CONTROLS: a 4% fall, BOX_SWEEP_DROP_PCT=0 and a record older than the
#      window stay normal with sessions first
#   3h. the homescratch step (SPL-10161), on a stubbed utl ./run, sudo and getent:
#      off by default; once per user, as that user, in a clean environment: no
#      variable of the caller arrives; root (name or uid 0) and a user with no
#      home are skipped; one failing user stops no other; once a day; a dry run
#      stays dry and does not use up the live day; a system account or an unknown
#      name in the spool group is left out of both home steps and named once, a
#      home of "/" is never swept (SPL-10233)
#   4. do_box_disk_sweep_install_cron: the dry run prints the 15-min gated line
#      and changes nothing; DRY_RUN=0 adds ONE tagged line, every other kept;
#      a second install is a no-op; remove restores the crontab byte for byte
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
old() { find "$@" -exec touch -h -d '3 days ago' {} +; }

# ---- 1. /tmp leftovers -------------------------------------------------------
M="$T/tmp" OUT="$T/outside"
mkdir -p "$OUT/precious" "$M/go-build123/b001" "$M/tmp.AbCdEf1234" "$M/TestFoo123/001" "$M/c999-gocache/aa" \
  "$M/go-build456" "$M/go-build789" "$M/tmp.short" "$M/claude-1234/x" "$M/other"
for d in go-build123/b001 tmp.AbCdEf1234 TestFoo123/001 c999-gocache/aa go-build456 go-build789 tmp.short claude-1234/x other; do echo x >"$M/$d/f"; done
echo x >"$OUT/precious/f"; ln -s "$OUT/precious" "$M/go-build321"
mkdir -p "$M/tmp.AbCdEf1234/go/pkg/mod/m@v1"; echo x >"$M/tmp.AbCdEf1234/go/pkg/mod/m@v1/f"; chmod -R a-w "$M/tmp.AbCdEf1234/go"
old "$M" "$OUT"; touch "$M/go-build456/f"
# busy_in <dir>: a process works in <dir> until killed (busy_pid); waited for
# by its cwd, not a fixed sleep: on a starved runner (gate 10 run 37793965167,
# c-551) a 0.3 s wait and a 30 s holder both lost the race
busy_in() {
  local want; want="$(cd "$1" && pwd -P)"
  ( cd "$1" && exec sleep 600 ) >/dev/null 2>&1 & busy_pid=$!
  for _ in $(seq 300); do [ "$(readlink "/proc/$busy_pid/cwd")" = "$want" ] && return 0; sleep 0.1; done
}
busy_in "$M/go-build789"
tsw() { SNIPPET='do_tmp_stale_sweep' in_orc TMP_STALE_ROOT="$M" TMP_STALE_SUDO=0 "$@" 2>&1; }
n0="$(find "$M" "$OUT" | wc -l)"
out="$(tsw)"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c 'PLAN remove' <<<"$out")" = 4 ] && [ "$(find "$M" "$OUT" | wc -l)" = "$n0" ] \
  && pass "1. the dry run (default) plans the four idle leftovers and removes nothing" || fail "1. dry run (rc $rc: $out)"
out="$(tsw DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && for d in go-build123 tmp.AbCdEf1234 TestFoo123 c999-gocache; do [ ! -e "$M/$d" ] || rc=9; done
[ "$rc" = 0 ] && pass "1. DRY_RUN=0 removes go-build / tmp.X (a read-only Go module cache too) / Test* / *-gocache when idle" || fail "1. live run (rc $rc: $out)"
grep -q "KEEP recent $M/go-build456\$" <<<"$out" && pass "1. a recent leftover is kept" || fail "1. recent ($out)"
grep -q "KEEP in-use $M/go-build789\$" <<<"$out" && [ -f "$M/go-build789/f" ] && pass "1. a dir a process works in is kept" || fail "1. in-use ($out)"
grep -q "KEEP symlink $M/go-build321\$" <<<"$out" && [ -f "$OUT/precious/f" ] && pass "1. a symlink and its target are kept" || fail "1. symlink ($out)"
[ -f "$M/tmp.short/f" ] && [ -f "$M/claude-1234/x/f" ] && [ -f "$M/other/f" ] && pass "1. names of another shape are untouched" || fail "1. touched another shape"
kill "$busy_pid" 2>/dev/null; wait "$busy_pid" 2>/dev/null

# ---- 1b. dead-lane dirs /tmp/<agent-id>-* (SPL-4761) ---------------------------
# sat, 2026-11: /tmp/g-598-s162-master and /tmp/c-441-wui-land held ~45k
# inodes each, idle, their lanes gone. Never by name alone: dead AND unheld AND
# old. TMP_STALE_AGE_H=2 (a crit tick) does not shorten the lane age (24 h).
N="$T/tmp-lanes"
mkdir -p "$N/c-801-wt-dead/x" "$N/c-802-held" "$N/c-803-live" "$N/c-804-young" "$N/c256-tmp" "$N/c-805"
for d in c-801-wt-dead/x c-802-held c-803-live c-804-young c256-tmp c-805; do echo x >"$N/$d/f"; done
echo x >"$N/c-806-body.md"
old "$N"; find "$N/c-804-young" -exec touch -h -d '5 hours ago' {} +
busy_in "$N/c-802-held"
lsw() { TMP_STALE_ROOT="$N" TMP_STALE_SUDO=0 TMP_STALE_AGE_H=2 TMP_STALE_LIVE_IDS="c-803@sat c-001" bash "$PROJ_ROOT/src/bash/scripts/tmp-stale-sweep.sh" 2>&1; }
out="$(lsw)"; rc=$?
[ "$rc" = 0 ] && grep -qE "PLAN remove [0-9]+KB owner=[^ ]+ $N/c-801-wt-dead\$" <<<"$out" && [ "$(grep -c 'PLAN remove' <<<"$out")" = 1 ] \
  && pass "1b. a dead, unheld, old lane dir is planned (and only it)" || fail "1b. dead lane (rc $rc: $out)"
grep -q "KEEP in-use $N/c-802-held\$" <<<"$out" && pass "1b. kept when a process holds it" || fail "1b. held ($out)"
grep -q "KEEP live-lane $N/c-803-live\$" <<<"$out" && pass "1b. kept when the agent is live" || fail "1b. live ($out)"
grep -q "KEEP recent $N/c-804-young\$" <<<"$out" && pass "1b. kept when younger than the lane age, whatever TMP_STALE_AGE_H" || fail "1b. young ($out)"
! grep -qE "$N/(c256-tmp|c-805|c-806-body.md)\$" <<<"$out" && pass "1b. c256-tmp (no agent id), a bare id and a lane FILE are not lane dirs" || fail "1b. other names ($out)"
out="$(TMP_STALE_LANE_AGE_H=4 lsw)"
grep -q "PLAN remove .* $N/c-804-young\$" <<<"$out" && pass "1b. TMP_STALE_LANE_AGE_H sets the lane age" || fail "1b. lane age knob ($out)"
out="$(TMP_STALE_LANE_AGE_H=0 lsw)"; rc=$?
[ "$rc" = 2 ] && grep -q 'TMP_STALE_LANE_AGE_H must be' <<<"$out" && pass "1b. the lane age knob is checked" || fail "1b. bad knob (rc $rc: $out)"
# No live-lane guard (no registry, no ids; or a tmux server it cannot list):
# a lane dir is kept, the rest of the sweep runs (the go-build one goes).
mkdir -p "$N/go-build42" "$T/spool-nl"; echo x >"$N/go-build42/f"; old "$N/go-build42"
printf 'c-001\tx\n' >"$T/spool-nl/registry.tsv"
for case in "SPOOL_ROOT=$T/nope" "SPOOL_ROOT=$T/spool-nl SPOOL_TMUX_SOCKET=$T/no-tmux.sock"; do
  read -ra kv <<<"$case"
  out="$(env -u TMP_STALE_LIVE_IDS "${kv[@]}" TMP_STALE_ROOT="$N" TMP_STALE_SUDO=0 bash "$PROJ_ROOT/src/bash/scripts/tmp-stale-sweep.sh" 2>&1)"; rc=$?
  [ "$rc" = 0 ] && grep -q "KEEP no-live-guard $N/c-801-wt-dead\$" <<<"$out" && grep -q "PLAN remove .* $N/go-build42\$" <<<"$out" \
    && pass "1b. no live-lane guard ($case): the lane dir is kept, the sweep goes on" || fail "1b. no guard $case (rc $rc: $out)"
done
out="$(DRY_RUN=0 lsw)"
[ ! -e "$N/c-801-wt-dead" ] && grep -q "REMOVE [0-9]*KB owner=.* $N/c-801-wt-dead\$" <<<"$out" && [ -f "$N/c-802-held/f" ] && [ -f "$N/c-803-live/f" ] \
  && [ -f "$N/c-804-young/f" ] && [ -f "$N/c256-tmp/f" ] && pass "1b. DRY_RUN=0 removes only the dead lane dir (and the idle go-build)" || fail "1b. live run ($out)"
kill "$busy_pid" 2>/dev/null; wait "$busy_pid" 2>/dev/null

# ---- 1c. unreadable or worktree lane dirs are kept (SPL-4761 review N1, N3) ----
# A find that cannot read a subtree misses a fresh file there; a lane dir that
# is a linked worktree belongs to do_wt_dead_sweep (clean + landed checks).
U="$T/tmp-lanes-c"
mkdir -p "$U/c-807-unreadable/locked" "$U/c-808-wt" "$U/c-809-dead"
echo x >"$U/c-807-unreadable/locked/fresh"; echo x >"$U/c-809-dead/f"
printf 'gitdir: /nowhere/.git/worktrees/c-808-wt\n' >"$U/c-808-wt/.git"
old "$U"; touch "$U/c-807-unreadable/locked/fresh"; touch -d '3 days ago' "$U/c-807-unreadable/locked"
chmod 000 "$U/c-807-unreadable/locked"
out="$(TMP_STALE_ROOT="$U" TMP_STALE_SUDO=0 TMP_STALE_LIVE_IDS="c-001" bash "$PROJ_ROOT/src/bash/scripts/tmp-stale-sweep.sh" 2>&1)"; rc=$?
if [ "$(id -u)" = 0 ]; then pass "1c. unreadable: skipped as root (root reads every subdir)"
else grep -q "KEEP unreadable $U/c-807-unreadable\$" <<<"$out" && pass "1c. a lane dir the age scan cannot read in full is kept" || fail "1c. unreadable (rc $rc: $out)"; fi
grep -q "KEEP worktree $U/c-808-wt\$" <<<"$out" && pass "1c. a lane dir that is a linked worktree is kept" || fail "1c. worktree (rc $rc: $out)"
[ "$rc" = 0 ] && grep -q "PLAN remove .* $U/c-809-dead\$" <<<"$out" && pass "1c. CONTROL: a readable, non-worktree dead lane dir is still planned" || fail "1c. control (rc $rc: $out)"
chmod 700 "$U/c-807-unreadable/locked"

# ---- 2. dead worktrees -------------------------------------------------------
G="$T/repo" W="$T/repo-wt" SP="$T/spool"
gq() { git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master "$@" >/dev/null 2>&1; }
mkdir -p "$G" "$SP/agents"; gq -C "$G" init; echo a >"$G/a"; gq -C "$G" add a; gq -C "$G" commit -m a
for id in c-901 c-902 c-903 c-904 c-001 c-905 c-906; do gq -C "$G" worktree add -b "$id-x" "$W/$id"; done
echo dirt >"$W/c-902/untracked"
echo b >"$W/c-903/b"; gq -C "$W/c-903" add b; gq -C "$W/c-903" commit -m b
printf '{"id":"c-904","alive":true}\n' >"$SP/agents/c-904.json"
printf '{"id":"c-901","alive":false}\n' >"$SP/agents/c-901.json"
old "$W"; touch "$W/c-905/a"
busy_in "$W/c-906"
wsw() { SNIPPET='do_wt_dead_sweep' in_orc WT_REPO="$G" WT_TRUNK=master SPOOL_ROOT="$SP" "$@" 2>&1; }
out="$(wsw)"; rc=$?
[ "$rc" = 0 ] && [ "$(grep -c 'PLAN remove' <<<"$out")" = 1 ] && [ -d "$W/c-901" ] && pass "2. the dry run plans one worktree and removes nothing" || fail "2. dry run (rc $rc: $out)"
out="$(wsw DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && [ ! -e "$W/c-901" ] && ! git -C "$G" rev-parse -q --verify c-901-x >/dev/null \
  && pass "2. DRY_RUN=0 removes the dead landed worktree and its branch" || fail "2. live run (rc $rc: $out)"
for k in "role-seat c-001" "alive c-904" "dirty c-902" "not-on-trunk c-903" "recent c-905" "in-use c-906"; do
  grep -q "KEEP ${k% *} $W/${k#* }\$" <<<"$out" && [ -d "$W/${k#* }" ] && pass "2. kept: ${k% *}" || fail "2. ${k% *} ($out)"
done
kill "$busy_pid" 2>/dev/null; wait "$busy_pid" 2>/dev/null

# ---- 2b. a dead lane's /tmp worktree, WT_SWEEP_TMP_ROOT (SPL-6128) ----------
X="$T/tmp-wt"; mkdir -p "$X"
for d in c-911-review c-912-review c913-review x-review c-001-review; do gq -C "$G" worktree add -b "tmp-$d" "$X/$d"; done
printf '{"id":"c-912","alive":true}\n' >"$SP/agents/c-912.json"
old "$X"
out="$(wsw)"; rc=$?
[ "$rc" = 0 ] && ! grep -q " $X/" <<<"$out" && pass "2b. RED CONTROL: without WT_SWEEP_TMP_ROOT no tree under it is named" || fail "2b. default off (rc $rc: $out)"
out="$(wsw WT_SWEEP_TMP_ROOT="$X")"; rc=$?
[ "$rc" = 0 ] && grep -q "PLAN remove [0-9]*KB $X/c-911-review branch tmp-c-911-review\$" <<<"$out" && [ -d "$X/c-911-review" ] \
  && pass "2b. the dry run plans the dead lane's tmp worktree and removes nothing" || fail "2b. dry run (rc $rc: $out)"
grep -q "KEEP alive $X/c-912-review\$" <<<"$out" && grep -q "KEEP role-seat $X/c-001-review\$" <<<"$out" \
  && pass "2b. kept: an alive record and a role seat under the tmp root" || fail "2b. kept ($out)"
! grep -qE " $X/(c913-review|x-review)( |\$)" <<<"$out" && pass "2b. a dashless or non-id name is never named" || fail "2b. untouched ($out)"
grep -q "KEEP dirty $W/c-902\$" <<<"$out" && pass "2b. WT_ROOT's trees are judged as before" || fail "2b. wt root ($out)"
out="$(wsw WT_SWEEP_TMP_ROOT="$X" WT_ROOT="$T/no-such/wt")"; rc=$?
[ "$rc" = 0 ] && grep -q "INFO no worktree root $T/no-such/wt: only $X is swept\$" <<<"$out" \
  && [ "$(grep -cE ' (PLAN|KEEP|SALVAGE)' <<<"$out")" = 3 ] && [ -z "$(grep -E ' (PLAN|KEEP|SALVAGE)' <<<"$out" | grep -v " $X/")" ] \
  && pass "2b. a WT_ROOT with a missing parent names only the tmp root's trees" || fail "2b. missing wt root (rc $rc: $out)"
out="$(wsw WT_SWEEP_TMP_ROOT="$X" DRY_RUN=0)"; rc=$?
[ "$rc" = 0 ] && [ ! -e "$X/c-911-review" ] && ! git -C "$G" rev-parse -q --verify tmp-c-911-review >/dev/null \
  && [ -d "$X/c-912-review" ] && [ -d "$X/c913-review" ] && [ -d "$X/x-review" ] && [ -d "$X/c-001-review" ] \
  && pass "2b. DRY_RUN=0 removes only the dead lane's tmp worktree and its branch" || fail "2b. live run (rc $rc: $out)"

# ---- 3. the sweep runs the steps --------------------------------------------
F="$T/fake" O="$T/fake-orc" U="$T/fake-utl" L="$T/steps.log"
mkdir -p "$F" "$O" "$U"
for s in spl-session-prune tmp-stale-sweep wt-dead-sweep prune-docker-images journal-sweep runner-sweep run-log-sweep; do
  printf '#!/bin/sh\necho "%s DRY_RUN=$DRY_RUN UNTIL=${PRUNE_UNTIL:-}" >>%q\n[ %s != tmp-stale-sweep ]\n' "$s" "$L" "$s" >"$F/$s.sh"
done
printf '#!/bin/sh\necho "go $* DRY_RUN=$DRY_RUN AGE=${GO_CACHE_MAX_AGE_MIN:-} CAP=${GO_CACHE_CAP_GB:-}" >>%q\n' "$L" >"$O/run"; chmod +x "$O/run"
printf '#!/bin/sh\necho "workdirs $* DRY_RUN=$DRY_RUN FREE=$WORKDIR_SWEEP_FREE_PCT${WORKDIR_SWEEP_PRESS_ONLY:+ PRESS_ONLY=$WORKDIR_SWEEP_PRESS_ONLY}" >>%q\n' "$L" >"$U/run"; chmod +x "$U/run"
printf '#!/bin/sh\necho "send $*" >>%q\n' "$T/sent" >"$T/send"
bsw() { SNIPPET='do_box_disk_sweep' in_orc BOX_SWEEP_SCRIPTS="$F" BOX_SWEEP_ORC="$O" BOX_SWEEP_UTL="$U" BOX_SWEEP_LOCK="$T/sweep.lock" BOX_SWEEP_MOUNTS="$T" \
  BOX_SWEEP_SEND="$T/send" BOX_SWEEP_FREE_PCT="${FREE:-50}" "$@" 2>&1; }
out="$(bsw DRY_RUN=0)"; rc=$?
want="spl-session-prune DRY_RUN=0 UNTIL=
tmp-stale-sweep DRY_RUN=0 UNTIL=
wt-dead-sweep DRY_RUN=0 UNTIL=
workdirs -a do_sweep_workdirs DRY_RUN=0 FREE=50
go -a do_prune_go_build_cache DRY_RUN=0 AGE=1440 CAP=8
prune-docker-images DRY_RUN=0 UNTIL=72h
journal-sweep DRY_RUN=0 UNTIL=
runner-sweep DRY_RUN=0 UNTIL=
run-log-sweep DRY_RUN=0 UNTIL="
[ "$(cat "$L")" = "$want" ] && pass "3. the steps run in order, DRY_RUN, the docker age and (to the utl workdirs action) the free % passed on" || fail "3. steps: $(cat "$L")"
[ "$rc" = 1 ] && grep -q 'FAIL step tmp rc=1' <<<"$out" && grep -q 'DONE rc=1' <<<"$out" && pass "3. a failing step is reported and the next still runs" || fail "3. rc $rc ($out)"
out="$(bsw BOX_SWEEP_STEPS='tmp rm-rf')"; rc=$?
[ "$rc" = 2 ] && grep -q "unknown step 'rm-rf'" <<<"$out" && pass "3. an unknown step is refused" || fail "3. unknown step (rc $rc: $out)"
# the seatscratch step (SPL-6812): in the default steps, OFF unless BOX_SWEEP_SEAT_SCRATCH=1
: >"$L"; out="$(bsw DRY_RUN=0)"
grep -q 'SKIP step seatscratch: off (BOX_SWEEP_SEAT_SCRATCH=1 turns it on)' <<<"$out" && ! grep -q seat_scratch "$L" && [ "$(cat "$L")" = "$want" ] \
  && pass "3. seatscratch is OFF by default: a SKIP line, the utl action never runs" || fail "3. seatscratch default ($out / $(cat "$L"))"
: >"$L"; out="$(bsw DRY_RUN=0 BOX_SWEEP_SEAT_SCRATCH=1 BOX_SWEEP_STEPS='workdirs seatscratch')"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$L")" = "workdirs -a do_sweep_workdirs DRY_RUN=0 FREE=50
workdirs -a do_sweep_seat_scratch DRY_RUN=0 FREE=" ] && grep -q 'STEP-OK seatscratch' <<<"$out" \
  && pass "3. BOX_SWEEP_SEAT_SCRATCH=1 runs csi-spl-utl do_sweep_seat_scratch with DRY_RUN, after workdirs" || fail "3. seatscratch on (rc $rc: $out / $(cat "$L"))"
out="$(bsw BOX_SWEEP_SEAT_SCRATCH=yes)"; rc=$?
[ "$rc" = 2 ] && grep -q 'BOX_SWEEP_SEAT_SCRATCH must be 0 or 1' <<<"$out" && pass "3. a BOX_SWEEP_SEAT_SCRATCH that is not 0 or 1 is refused" || fail "3. seatscratch bad value (rc $rc: $out)"
: >"$L"
# the holder IS the sleep (flock on its own fd 9), so the kill below frees it
( exec 9>"$T/sweep.lock"; flock 9 && exec sleep 600 ) >/dev/null 2>&1 & lock_pid=$!
for _ in $(seq 300); do flock -n "$T/sweep.lock" true || break; sleep 0.1; done
out="$(bsw)"; rc=$?
kill "$lock_pid" 2>/dev/null; wait "$lock_pid" 2>/dev/null
[ "$rc" = 0 ] && grep -q 'SKIP another box disk sweep' <<<"$out" && [ ! -s "$L" ] && pass "3. a held lock skips the sweep" || fail "3. lock (rc $rc: $out)"

# ---- 3b. the free-space trigger ------------------------------------------------
lim() { grep -oE '^(go .* AGE=[0-9]* CAP=[0-9]*|prune-docker-images .* UNTIL=[0-9]+h)$' "$L" | sed -E 's/.*(AGE|UNTIL)=/\1=/' | tr '\n' ' '; }
for c in "50 normal AGE=1440 CAP=8 UNTIL=72h" "15 normal AGE=1440 CAP=8 UNTIL=72h" "10 low AGE=360 CAP=3 UNTIL=12h" "7 low AGE=360 CAP=3 UNTIL=12h" "3 crit AGE=60 CAP=1 UNTIL=2h"; do
  read -r f lv a g u <<<"$c"; : >"$L"; : >"$T/sent"
  out="$(FREE=$f bsw DRY_RUN=0)"
  [ "$(lim)" = "$a $g $u " ] && grep -q "START .* level=$lv free=$f% (planted) docker_until=${u#UNTIL=} builder_cap_pct=10 go_age_min=${a#AGE=} go_cap_gb=${g#CAP=} " <<<"$out" \
    && pass "3b. free $f% -> level $lv, go $a $g, docker $u" || fail "3b. free $f% ($(lim) / $out)"
done
grep -q "FAIL level=crit: still 3% free" <<<"$out" && [ "$(grep -c . "$T/sent")" = 1 ] \
  && grep -q -- '--to orchestrator --kind note --task disk-sweep-.* CRITICAL planted is still at 3% free after a crit sweep' "$T/sent" \
  && pass "3b. a crit sweep that leaves the disk under 7% sends ONE note to the orchestrator" || fail "3b. crit note ($out / $(cat "$T/sent"))"
: >"$T/sent"; FREE=3 bsw DRY_RUN=0 >/dev/null
[ ! -s "$T/sent" ] && pass "3b. ...once: the next crit tick sends nothing new" || fail "3b. crit repeat ($(cat "$T/sent"))"
FREE=20 bsw DRY_RUN=0 >/dev/null; : >"$T/sent"; FREE=3 bsw DRY_RUN=0 >/dev/null
[ "$(grep -c . "$T/sent")" = 1 ] && pass "3b. ...and again after the disk went back over 7%" || fail "3b. crit re-cross ($(cat "$T/sent"))"
: >"$T/sent"; out="$(FREE=10 bsw DRY_RUN=0)"
[ ! -s "$T/sent" ] && pass "3b. CONTROL: a low (not crit) sweep sends no note" || fail "3b. low note ($(cat "$T/sent"))"
rm -f "$T/sweep.lock.crit-noted"; : >"$T/sent"; out="$(FREE=3 bsw)"
[ ! -s "$T/sent" ] && grep -q 'PLAN note to orchestrator: CRITICAL' <<<"$out" && pass "3b. the dry run only plans the note" || fail "3b. dry note ($out)"
rm -f "$T/sweep.lock.last-normal"; FREE=50 bsw DRY_RUN=0 BOX_SWEEP_GATE=1 >/dev/null; : >"$L"
out="$(FREE=50 bsw DRY_RUN=0 BOX_SWEEP_GATE=1)"; rc=$?
[ "$rc" = 0 ] && grep -q 'SKIP level=normal free=50%' <<<"$out" && [ "$(cat "$L")" = "workdirs -a do_sweep_workdirs DRY_RUN=0 FREE=50 PRESS_ONLY=1" ] \
  && pass "3b. the gate skips a normal tick when the last normal sweep is under 4 h old, but for the over-the-limit workdirs pass" || fail "3b. gate (rc $rc: $out)"
: >"$L"; FREE=50 bsw DRY_RUN=0 BOX_SWEEP_GATE=1 BOX_SWEEP_STEPS=tmp >/dev/null
[ ! -s "$L" ] && pass "3b. ...and not that pass either when workdirs is not in the steps" || fail "3b. gate steps ($(cat "$L"))"
out="$(FREE=10 bsw DRY_RUN=0 BOX_SWEEP_GATE=1)"
grep -q 'level=low' <<<"$out" && [ -s "$L" ] && pass "3b. ...but never a low-space tick" || fail "3b. gate low ($out)"
touch -d '5 hours ago' "$T/sweep.lock.last-normal"; : >"$L"
out="$(FREE=50 bsw DRY_RUN=0 BOX_SWEEP_GATE=1)"
grep -q 'level=normal' <<<"$out" && [ -s "$L" ] && pass "3b. CONTROL: a 5 h old normal sweep lets the gate run" || fail "3b. gate old ($out)"

: >"$L"; FREE=10 bsw DRY_RUN=0 BOX_SWEEP_LOW_GO_CAP_GB=8 >/dev/null
[ "$(lim)" = "AGE=360 CAP=8 UNTIL=12h " ] && pass "3b. RED CONTROL: the old low-level go cap (8 GB) reaches the step as 8, so the CAP=3 check can fail" \
  || fail "3b. go cap control ($(lim))"
out="$(FREE=10 bsw BOX_SWEEP_LOW_GO_CAP_GB=x)"; rc=$?
[ "$rc" = 2 ] && grep -q "whole numbers, got 'x'" <<<"$out" && pass "3b. a bad go cap is refused" || fail "3b. bad go cap (rc $rc: $out)"

out="$(bsw BOX_SWEEP_FREE_PCT=)"
grep -qE "START .* level=[a-z]+ free=[0-9]+% \($T\)" <<<"$out" && pass "3b. CONTROL: unplanted, the real df measures the mount" || fail "3b. real df ($out)"

# ---- 3c. the build cache cap on a planted young cache ----------------------------
# the REAL docker step on a stubbed docker with sat's buildx (--keep-storage
# only): the cache lives in $D/cache as bytes, the until= prune finds nothing
# old, --keep-storage <n> cuts it to n; the disk is 100 GB
D="$T/dock"; mkdir -p "$D/bin" "$D/droot"
cat >"$D/bin/docker" <<EOF
#!/bin/bash
D='$D'; echo "docker \$*" >>"\$D/calls"
case "\$1 \$2" in
  "info --format") echo "\$D/droot" ;;
  "image prune") printf 'Total reclaimed space: 0B\n' ;;
  "system df") echo "Build Cache|\$(cat "\$D/cache")B" ;;
  "builder prune")
    [ "\$3" = --help ] && { echo '  --keep-storage bytes'; exit 0; }
    c="\$(cat "\$D/cache")"
    if [ "\$3 \$4" = "-f --keep-storage" ] && [ "\$c" -gt "\$5" ]; then
      echo "\$5" >"\$D/cache"; printf 'Total:\t%sB\n' "\$(( c - \$5 ))"
    else printf 'Total:\t0B\n'; fi ;;
  *) exit 0 ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' >"$D/bin/ps"
printf '#!/bin/sh\nprintf "Filesystem 1-blocks Used Available Capacity Mounted\\n/dev/x 100000000000 90000000000 10000000000 90%%%% /fake\\n"\n' >"$D/bin/df"
# The sweep puts /usr/bin etc. FIRST on PATH, which shadowed these stubs once
# and pruned the main box's real daemon (c-961, 2026-10-11T00:59Z). So the docker step
# is a wrapper that (1) puts the stubs first again and (2) GUARDS: it refuses,
# exit 97, before the real step runs unless `docker` resolves to the stub;
# and (3) DOCKER_HOST points at no daemon, so a real docker that slips past
# both fails instead of pruning. wrap <prepend 0|1> <guard 0|1> <file>
wrap() {
  { echo '#!/bin/bash'
    [ "$1" = 1 ] && printf 'PATH=%q:$PATH\n' "$D/bin"
    [ "$2" = 1 ] && printf '[ "$(command -v docker)" = %q ] || { echo "GUARD docker is $(command -v docker), not the stub: refused"; exit 97; }\n' "$D/bin/docker"
    printf 'exec bash %q\n' "$PROJ_ROOT/src/bash/scripts/prune-docker-images.sh"
  } >"$3"; chmod +x "$3"
}
mkdir -p "$D/w" "$D/w-noguard"
wrap 1 1 "$D/prune-docker-images.sh"; wrap 0 1 "$D/w/prune-docker-images.sh"; wrap 0 0 "$D/w-noguard/prune-docker-images.sh"
chmod +x "$D/bin/docker" "$D/bin/ps" "$D/bin/df"
csw() {
  echo 25000000000 >"$D/cache"; : >"$D/calls"
  env DOCKER_HOST="unix://$D/no-daemon.sock" BOX_SWEEP_SCRIPTS="${CW:-$D}" PRUNE_LOCK="$D/plock" PRUNE_NOTE=0 PRUNE_BOX=testbox DRY_RUN=0 BOX_SWEEP_STEPS=docker \
    BOX_SWEEP_LOCK="$D/sweep.lock" BOX_SWEEP_MOUNTS="$D" BOX_SWEEP_FREE_PCT=10 BOX_SWEEP_NOTE=0 "$@" \
    bash "$PROJ_ROOT/src/bash/scripts/box-disk-sweep.sh" 2>&1
}
out="$(csw)"; rc=$?
[ "$rc" = 0 ] && ! grep -q GUARD <<<"$out" && grep -q 'START .* level=low .* docker_until=12h builder_cap_pct=10 ' <<<"$out" \
  && grep -q '^docker builder prune -f --filter until=12h$' "$D/calls" \
  && grep -q 'PRUNE builder rc=0 reclaimed_bytes=0$' <<<"$out" \
  && grep -q 'PRUNE builder-cap --keep-storage 10000000000 rc=0 reclaimed_bytes=15000000000 cache_bytes_before=25000000000 cache_bytes_after=10000000000$' <<<"$out" \
  && [ "$(cat "$D/cache")" = 10000000000 ] \
  && pass "3c. LOW level: a planted 25 GB young cache (until=12h frees 0 B) is cut to the 10 GB cap" || fail "3c. cap (rc $rc: $out / $(cat "$D/calls"))"
out="$(csw BOX_SWEEP_BUILDER_CAP_PCT=0)"; rc=$?
[ "$rc" = 0 ] && [ "$(cat "$D/cache")" = 25000000000 ] && ! grep -q -- '--keep-storage [0-9]' "$D/calls" \
  && pass "3c. RED CONTROL: the old rule (no cap, until=12h only) leaves all 25 GB" || fail "3c. control (rc $rc: $out)"
out="$(CW="$D/w" csw)"; rc=$?
[ "$rc" = 1 ] && grep -q 'GUARD docker is .*, not the stub: refused' <<<"$out" && grep -q 'FAIL step docker rc=97' <<<"$out" \
  && ! grep -qE 'CHECK|PRUNE' <<<"$out" && [ ! -s "$D/calls" ] \
  && pass "3c. RED CONTROL: stubs shadowed by the sweep's PATH -> the guard refuses before the step runs" || fail "3c. guard (rc $rc: $out)"
out="$(CW="$D/w-noguard" csw)"; rc=$?
grep -q 'FAIL user .* cannot reach the docker daemon' <<<"$out" && ! grep -q 'PRUNE' <<<"$out" && [ ! -s "$D/calls" ] \
  && pass "3c. RED CONTROL: shadowed with no guard, the real docker reaches no daemon and prunes nothing" || fail "3c. no guard (rc $rc: $out)"

# ---- 3d. /var/tmp lane leftovers, under pressure only --------------------------
V="$T/vartmp"; mkdir -p "$V/c777-copy" "$V/c-778-base" "$V/c779-recent" "$V/.pnpm-store" "$V/notes"
head -c 1048576 /dev/zero >"$V/c777-copy/f"; for d in c-778-base c779-recent .pnpm-store notes; do echo x >"$V/$d/f"; done
old "$V"; touch "$V/c779-recent/f"
vsw() { TMP_STALE_ROOT="$V" TMP_STALE_SUDO=0 TMP_STALE_AGE_H=24 TMP_STALE_LIVE_IDS="c-778@sat c-001" bash "$PROJ_ROOT/src/bash/scripts/tmp-stale-sweep.sh" 2>&1; }
out="$(DRY_RUN=0 vsw)"
[ -d "$V/c777-copy" ] && ! grep -q 'REMOVE' <<<"$out" && pass "3d. RED CONTROL: the /tmp name shapes alone never touch a lane leftover" || fail "3d. shapes ($out)"
out="$(DRY_RUN=0 TMP_STALE_ANY=1 vsw)"; rc=$?
[ "$rc" = 0 ] && [ ! -e "$V/c777-copy" ] && [ ! -e "$V/notes" ] && grep -qE "REMOVE 10[0-9]{2}KB owner=.* $V/c777-copy\$" <<<"$out" \
  && grep -q 'DONE removed=2 (1 MB)' <<<"$out" && pass "3d. TMP_STALE_ANY=1 removes the idle leftovers and reports the 1 MB it freed" || fail "3d. any (rc $rc: $out)"
grep -q "KEEP live-lane $V/c-778-base\$" <<<"$out" && [ -f "$V/c-778-base/f" ] && pass "3d. a live lane's leftover is kept" || fail "3d. live-lane ($out)"
grep -q "KEEP recent $V/c779-recent\$" <<<"$out" && [ -f "$V/.pnpm-store/f" ] && ! grep -q pnpm <<<"$out" \
  && pass "3d. a recent one and a dot entry are kept" || fail "3d. recent/dot ($out)"
# 3f. a tree of two owners (sat, 2026-10-22: the agent user's lane dirs held the
# box user's subdirs, 250527 "Permission denied" lines in one tick): each owner
# removes its part, one line per dir; what root holds is ONE SKIP line
STS="${TMP_STALE_SCRIPT:-$PROJ_ROOT/src/bash/scripts/tmp-stale-sweep.sh}"
if sudo -n true 2>/dev/null && sudo -n -u nobody true 2>/dev/null; then
  W="$(mktemp -d)"; chmod 755 "$W"
  mkdir -m 777 "$W/c781-mixed" "$W/c782-rootkid"; mkdir "$W/c783-plain" "$W/c784-fresh"
  sudo -n -u nobody sh -c "mkdir -p '$W/c781-mixed/sub/a' && for i in \$(seq 60); do echo x >'$W/c781-mixed/sub/a/f'\$i; done && chmod 755 '$W/c781-mixed/sub' '$W/c781-mixed/sub/a'"
  sudo -n sh -c "mkdir '$W/c782-rootkid/r' && for i in \$(seq 60); do echo x >'$W/c782-rootkid/r/f'\$i; done"
  for d in c781-mixed c782-rootkid c783-plain c784-fresh; do echo x >"$W/$d/mine"; done
  sudo -n find "$W" -mindepth 1 -exec touch -h -d '3 days ago' {} +; touch "$W/c784-fresh/mine"
  out="$(DRY_RUN=0 TMP_STALE_ROOT="$W" TMP_STALE_ANY=1 TMP_STALE_AGE_H=24 TMP_STALE_LIVE_IDS=c-001 TMP_STALE_SUDO=1 bash "$STS" 2>&1)"; rc=$?
  [ "$rc" = 0 ] && [ ! -e "$W/c781-mixed" ] && [ "$(grep -c "$W/c781-mixed" <<<"$out")" = 1 ] && grep -q "REMOVE [0-9]*KB owner=$(id -un) $W/c781-mixed\$" <<<"$out" \
    && pass "3f. a dir holding another user's subdirs is removed as each owner, in one line" || fail "3f. mixed (rc $rc: $(head -c 2000 <<<"$out"))"
  [ "$(grep -c "$W/c782-rootkid" <<<"$out")" = 1 ] && ! grep -q 'Permission denied' <<<"$out" \
    && grep -qE "SKIP not-owner $W/c782-rootkid owner=$(id -un) left_owners=([^ ]*,)?root(,[^ ]*)? bytes=[0-9]+\$" <<<"$out" \
    && pass "3f. RED CONTROL: a root-owned child it cannot remove writes ONE SKIP line, not one per file" || fail "3f. rootkid ($(head -c 2000 <<<"$out"))"
  [ ! -e "$W/c783-plain" ] && grep -q "KEEP recent $W/c784-fresh\$" <<<"$out" && [ -f "$W/c784-fresh/mine" ] && grep -q 'DONE removed=2 .* skipped=1 ' <<<"$out" \
    && pass "3f. CONTROLS: a plain idle dir is still removed, a fresh one kept" || fail "3f. controls ($(head -c 2000 <<<"$out"))"
  sudo -n rm -rf -- "$W"
else
  echo "SKIP: 3f needs sudo -n (as root and as nobody) to plant a second owner"
fi
: >"$L"; out="$(FREE=50 bsw DRY_RUN=0 BOX_SWEEP_STEPS='vartmp logs')"
grep -q 'SKIP step vartmp: level normal' <<<"$out" && grep -q 'SKIP step logs: level normal' <<<"$out" && [ ! -s "$L" ] \
  && pass "3d. CONTROL: at the normal level vartmp and logs never run (free space drives them)" || fail "3d. normal ($out / $(cat "$L"))"
printf '#!/bin/sh\necho "log-sweep DRY_RUN=$DRY_RUN MAX=$LOG_SWEEP_MAX" >>%q\n' "$L" >"$F/log-sweep.sh"
printf '#!/bin/sh\necho "tmp-stale-sweep DRY_RUN=$DRY_RUN ROOT=$TMP_STALE_ROOT ANY=${TMP_STALE_ANY:-} AGE=$TMP_STALE_AGE_H" >>%q\n' "$L" >"$F/tmp-stale-sweep.sh"
mkdir -p "$T/vt/claude"
for c in "10 72" "3 24"; do
  read -r f a <<<"$c"; : >"$L"
  FREE=$f bsw DRY_RUN=0 BOX_SWEEP_STEPS='vartmp logs' BOX_SWEEP_VARTMP_ROOT="$T/vt $T/no-vt $T/vt/claude" >/dev/null
  [ "$(cat "$L")" = "tmp-stale-sweep DRY_RUN=0 ROOT=$T/vt ANY=1 AGE=$a
tmp-stale-sweep DRY_RUN=0 ROOT=$T/vt/claude ANY=1 AGE=$a
log-sweep DRY_RUN=0 MAX=256M" ] && pass "3d. free $f%: vartmp (idle $a h, each root that exists, /var/tmp/claude style) and logs run" || fail "3d. free $f% ($(cat "$L"))"
done

# ---- 3e. the logs step: a planted oversize log, the real delta ---------------
G2="$T/logs"; mkdir -p "$G2/apt"
printf '%s/big.log\n%s/small.log\n{\n\trotate 4\n}\n' "$G2" "$G2" >"$G2/conf"
# a logrotate stub: each named log -> <log>.1.gz, the live one emptied
printf '#!/bin/sh\necho "logrotate $*" >>%q\nfor f in %q %q; do gzip -c "$f" >"$f.1.gz"; : >"$f"; done\n' "$G2/calls" "$G2/big.log" "$G2/small.log" >"$G2/lr"
chmod +x "$G2/lr"
lsw() { env LOG_SWEEP_CONF="$G2/conf" LOG_SWEEP_LOGROTATE="$G2/lr" LOG_SWEEP_APT=true LOG_SWEEP_APT_DIR="$G2/apt" LOG_SWEEP_MAX=1M "$@" bash "$PROJ_ROOT/src/bash/scripts/log-sweep.sh" 2>&1; }
head -c 2097152 /dev/zero >"$G2/big.log"; echo x >"$G2/small.log"; : >"$G2/calls"
out="$(lsw DRY_RUN=1)"
[ ! -s "$G2/calls" ] && [ "$(stat -c %s "$G2/big.log")" = 2097152 ] && grep -q "PLAN logrotate -f $G2/conf ($G2/big.log is 2097152 bytes > 1M)" <<<"$out" \
  && pass "3e. the dry run plans the forced rotation and touches nothing" || fail "3e. dry ($out)"
# an empty dir is 0 bytes to du 9.7 and 4096 (ext4) or 40 (tmpfs) to du 9.1:
# measured as log-sweep.sh does, never assumed (SPL-9393)
apt_b="$(du -scb "$G2/apt" | tail -1 | cut -f1)"
out="$(lsw DRY_RUN=0)"; rc=$?
after="$(du -scb "$G2"/big.log* "$G2"/small.log* | tail -1 | cut -f1)"
[ "$rc" = 0 ] && [ "$(grep -c . "$G2/calls")" = 1 ] && grep -q "logrotate -f $G2/conf" "$G2/calls" && [ ! -s "$G2/big.log" ] \
  && grep -q "DONE log sweep rc=0 log_bytes=2097154->$after apt_bytes=$apt_b->$apt_b freed_bytes=$((2097154 - after))\$" <<<"$out" \
  && pass "3e. a planted 2 MB log over 1M is rotated once and the DONE line reports the real delta ($((2097154 - after)) B)" || fail "3e. live (rc $rc: $out / $(cat "$G2/calls"))"
rm -f "$G2"/*.gz; echo x >"$G2/big.log"; : >"$G2/calls"
out="$(lsw DRY_RUN=0)"
[ ! -s "$G2/calls" ] && grep -q 'freed_bytes=0$' <<<"$out" && pass "3e. RED CONTROL: logs under the limit are not rotated, 0 B freed" || fail "3e. control ($out)"

# ---- 4. the cron line --------------------------------------------------------
CT="$T/crontab"
printf '%s\n' '*/5 * * * * bash /x/a.sh # csi-spl:desk-reconcile-prd' '* * * * * bash /x/b.sh # csi-spl:box-disk-sweep-other' '@reboot /usr/bin/true' >"$CT"
cp "$CT" "$T/crontab.orig"
printf '#!/bin/sh\nif [ "$1" = -l ]; then cat %q; else cp "$1" %q; fi\n' "$CT" "$CT" >"$T/fake-crontab"; chmod +x "$T/fake-crontab"
mkdir -p "$T/seat-scratch-root"
inst() { SNIPPET='do_box_disk_sweep_install_cron' in_orc BOX_SWEEP_CRONTAB="$T/fake-crontab" BOX_SWEEP_CRON_LOG_DIR="$T/log" BOX_SWEEP_ALLOW_WORKTREE=1 BOX_SWEEP_CRON_SEAT_SCRATCH_ROOT="$T/seat-scratch-root" "$@" 2>&1; }
out="$(inst)"
grep -q '^  +11-59/15 \* \* \* \* DRY_RUN=0 BOX_SWEEP_RUNLOG_APPLY=1 BOX_SWEEP_SEAT_SCRATCH=1 BOX_SWEEP_GATE=1 BOX_SWEEP_LOCK='"$T"'/log/box-disk-sweep.lock BOX_SWEEP_HOME_SCRATCH=1 bash .*/box-disk-sweep.sh >> '"$T"'/log/box-disk-sweep.log 2>&1 # csi-spl:box-disk-sweep$' <<<"$out" \
  && pass "4. the dry run prints the 15-min gated line" || fail "4. dry-run diff ($out)"
cmp -s "$CT" "$T/crontab.orig" && pass "4. ...and changes nothing" || fail "4. the dry run wrote the crontab"
out="$(inst BOX_SWEEP_CRON_LOG_DIR= SPL_VAR_APP_DIR="$T/var")"
grep -q '^  +.* BOX_SWEEP_LOCK='"$T"'/var/box-disk-sweep/box-disk-sweep.lock BOX_SWEEP_HOME_SCRATCH=1 bash .*/box-disk-sweep.sh >> '"$T"'/var/box-disk-sweep/box-disk-sweep.log 2>&1 # csi-spl:box-disk-sweep$' <<<"$out" \
  && pass "4. no BOX_SWEEP_CRON_LOG_DIR: the dir is \$SPL_VAR_APP_DIR/box-disk-sweep" || fail "4. default log dir ($out)"
inst DRY_RUN=0 >/dev/null
[ "$(grep -c ' # csi-spl:box-disk-sweep$' "$CT")" = 1 ] && [ -d "$T/log" ] && pass "4. DRY_RUN=0 adds one tagged line and the log dir" || fail "4. tagged lines: $(cat "$CT")"
cmp -s <(grep -v ' # csi-spl:box-disk-sweep$' "$CT") "$T/crontab.orig" && pass "4. ...every other line kept (the -other tag too)" || fail "4. other lines changed"
out="$(inst DRY_RUN=0)"
grep -q 'OK cron: nothing to change' <<<"$out" && pass "4. a second install is a no-op" || fail "4. second install ($out)"
inst DRY_RUN=0 BOX_SWEEP_CRON_ACTION=remove >/dev/null
cmp -s "$CT" "$T/crontab.orig" && pass "4. remove restores the crontab byte for byte" || fail "4. remove ($(cat "$CT"))"

# the per-box journal size on the tagged line survives an install (SPL-5129)
printf '%s\n' '1 * * * * BOX_SWEEP_JOURNAL_MAX=9G bash /x/b.sh # csi-spl:box-disk-sweep-other' '11-59/15 * * * * DRY_RUN=0 BOX_SWEEP_JOURNAL_MAX=2G bash /old/box-disk-sweep.sh # csi-spl:box-disk-sweep' >"$CT"
inst DRY_RUN=0 >/dev/null
line="$(grep ' # csi-spl:box-disk-sweep$' "$CT")"
[ "$(grep -c ' # csi-spl:box-disk-sweep$' "$CT")" = 1 ] && grep -q ' BOX_SWEEP_GATE=1 ' <<<"$line" && [ "$(grep -o 'BOX_SWEEP_JOURNAL_MAX=[^ ]*' <<<"$line")" = BOX_SWEEP_JOURNAL_MAX=2G ] \
  && pass "4. an install keeps the line's BOX_SWEEP_JOURNAL_MAX" || fail "4. journal max lost ($(cat "$CT"))"
out="$(inst DRY_RUN=0)"
grep -q 'OK cron: nothing to change' <<<"$out" && pass "4. ...and a second install is a no-op" || fail "4. keep second install ($out)"
printf '%s\n' '1 * * * * BOX_SWEEP_JOURNAL_MAX=9G bash /x/b.sh # csi-spl:box-disk-sweep-other' '11-59/15 * * * * DRY_RUN=0 bash /old/box-disk-sweep.sh # csi-spl:box-disk-sweep' >"$CT"
inst DRY_RUN=0 >/dev/null
! grep ' # csi-spl:box-disk-sweep$' "$CT" | grep BOX_SWEEP_JOURNAL_MAX >/dev/null \
  && pass "4. CONTROL: a line without it gets none, another tag's value stays out" || fail "4. value invented ($(cat "$CT"))"
printf '%s\n' '11-59/15 * * * * BOX_SWEEP_JOURNAL_MAX=$(id) bash /old/box-disk-sweep.sh # csi-spl:box-disk-sweep' >"$CT"
inst DRY_RUN=0 >/dev/null
! grep -q 'BOX_SWEEP_JOURNAL_MAX' "$CT" && pass "4. CONTROL: a value that is no size is not carried over" || fail "4. bad value carried ($(cat "$CT"))"
# the seat scratch switch on the tagged line (SPL-6812): on by default (SPL-8954), kept, turned off, refused
: >"$CT"
inst DRY_RUN=0 >/dev/null
grep -q ' BOX_SWEEP_SEAT_SCRATCH=1 BOX_SWEEP_GATE=1 ' "$CT" && pass "4. no BOX_SWEEP_CRON_SEAT_SCRATCH, no switch on the line: the step is on (SPL-8954)" || fail "4. seat scratch default ($(cat "$CT"))"
: >"$CT"
out="$(inst DRY_RUN=0 BOX_SWEEP_CRON_SEAT_SCRATCH_ROOT="$T/no-such-root")"
! grep -q BOX_SWEEP_SEAT_SCRATCH "$CT" && grep -q "seat scratch stays off: no scratch root dir $T/no-such-root" <<<"$out" \
  && pass "4. CONTROL: no scratch root dir on the box: no switch, the step stays off" || fail "4. seat scratch without root ($out / $(cat "$CT"))"
: >"$CT"; inst DRY_RUN=0 >/dev/null
out="$(inst DRY_RUN=0 BOX_SWEEP_CRON_SEAT_SCRATCH=1)"
grep -q ' BOX_SWEEP_SEAT_SCRATCH=1 BOX_SWEEP_GATE=1 ' "$CT" && grep -q 'OK cron: nothing to change' <<<"$out" && pass "4. BOX_SWEEP_CRON_SEAT_SCRATCH=1 keeps BOX_SWEEP_SEAT_SCRATCH=1 on the line" || fail "4. seat scratch on ($out / $(cat "$CT"))"
out="$(inst DRY_RUN=0)"
grep -q 'OK cron: nothing to change' <<<"$out" && grep -q ' BOX_SWEEP_SEAT_SCRATCH=1 ' "$CT" && pass "4. ...an install without it keeps it" || fail "4. seat scratch kept ($out / $(cat "$CT"))"
inst DRY_RUN=0 BOX_SWEEP_CRON_SEAT_SCRATCH=0 >/dev/null
grep -q ' BOX_SWEEP_SEAT_SCRATCH=0 ' "$CT" && ! grep -q 'SEAT_SCRATCH=1' "$CT" && pass "4. ...and =0 turns it off" || fail "4. seat scratch off ($(cat "$CT"))"
out="$(inst DRY_RUN=0 BOX_SWEEP_CRON_SEAT_SCRATCH=on)"; rc=$?
[ "$rc" != 0 ] && grep -q 'BOX_SWEEP_CRON_SEAT_SCRATCH must be 0 or 1' <<<"$out" && pass "4. a BOX_SWEEP_CRON_SEAT_SCRATCH that is not 0 or 1 is refused" || fail "4. seat scratch bad (rc $rc: $out)"

# the home scratch switch on the tagged line (SPL-10161)
: >"$CT"; inst DRY_RUN=0 BOX_SWEEP_CRON_HOME_SCRATCH=0 >/dev/null; out="$(inst DRY_RUN=0)"
grep -q ' BOX_SWEEP_HOME_SCRATCH=0 bash ' "$CT" && grep -q 'OK cron: nothing to change' <<<"$out" && pass "4. BOX_SWEEP_CRON_HOME_SCRATCH=0 turns the homescratch step off, a later install keeps it off" || fail "4. home scratch off ($out / $(cat "$CT"))"
out="$(inst DRY_RUN=0 BOX_SWEEP_CRON_HOME_SCRATCH=on)"; rc=$?
[ "$rc" != 0 ] && grep -q 'BOX_SWEEP_CRON_HOME_SCRATCH must be 0 or 1' <<<"$out" && pass "4. a BOX_SWEEP_CRON_HOME_SCRATCH that is not 0 or 1 is refused" || fail "4. home scratch bad (rc $rc: $out)"

# ---- 3h. the homescratch step (SPL-10161) ----------------------------------------
# The stub run logs its whole environment but what a shell adds itself. The stub
# sudo keeps the caller's environment, the worst case of a real one (env_keep).
HU="$T/hs-utl" HL="$T/hs.log" me="$(id -un)" HS="$T/hs.lock.home-scratch.0"; mkdir -p "$HU" "$T/home"
cat >"$HU/run" <<EOF
#!/bin/sh
echo "\$USER \$* DRY_RUN=\$DRY_RUN" >>$HL
env | grep -vE '^(PWD|OLDPWD|SHLVL|_)=' | sort >$HL.env.\$USER
[ "\$USER" = bad ] && { echo "t REFUSE the lane worktree roots are unknown: nothing removed" >&2; exit 2; }
echo "t REMOVE 5MB /h/rv-1 kind=git:1 proof=on-origin wt=0"
echo "t KEEP recent 1MB /h/rv-2"; echo "t KEEP unpushed 0123456789ab:sub 1MB /h/rv-3"; echo "t KEEP recent 1MB /h/rv-4"
echo "t DONE removed=1 (5 MB) kept=3 dry_run=\$DRY_RUN"
EOF
printf '#!/bin/sh\n[ "$1 $3" = "-u -H" ] || exit 9\necho "$2" >>%q\n[ "$2" != nosudo ] || { echo "sudo: a password is required" >&2; exit 1; }\nshift 3; exec "$@"\n' "$HL.sudo" >"$T/hs-sudo"
cat >"$T/hs-getent" <<EOF
#!/bin/sh
case "\$2" in
  root|toor) echo "\$2:x:0:0::$T/home:/bin/sh" ;;
  nohome) echo "\$2:x:4001:4001::$T/no-such-home:/bin/sh" ;;
  ghost) exit 2 ;;
  *) echo "\$2:x:4000:4000::$T/home:/bin/sh" ;;
esac
EOF
chmod +x "$HU/run" "$T/hs-sudo" "$T/hs-getent"
hs() { : >"$HL"; : >"$HL.sudo"; : >"$L"; bsw DRY_RUN=0 BOX_SWEEP_UTL="$HU" BOX_SWEEP_LOCK="$T/hs.lock" BOX_SWEEP_SUDO="$T/hs-sudo" BOX_SWEEP_GETENT="$T/hs-getent" \
  BOX_SWEEP_HOME_SCRATCH=1 BOX_SWEEP_STEPS='homescratch journal' BOX_SWEEP_GATE=1 BOX_SWEEP_EVERY_MIN=0 "$@"; }
act="-a do_sweep_home_review_scratch"
out="$(hs BOX_SWEEP_HOME_SCRATCH=)"
grep -q 'SKIP step homescratch: off' <<<"$out" && [ ! -s "$HL" ] && grep -q journal-sweep "$L" && pass "3h. off by default: a SKIP line, the action never runs, the next step does" || fail "3h. off ($out)"
out="$(hs DRY_RUN=1)"
[ "$(cat "$HL")" = "$me $act DRY_RUN=1" ] && [ ! -e "$HS" ] && pass "3h. a dry run stays dry and does not use up the live day" || fail "3h. dry ($out / $(cat "$HL"))"
# FAIL 1 and 2 of the old branch: a variable of the caller could loosen a KEEP rule
out="$(hs BOX_SWEEP_RUNLOG_USERS="$me agentb" SPL_WT_ROOT=/h/wt SPL_WT_ROOTS=/h/wt:/h/w2 SPL_CODE_ROOT=/h SPOOL_ROOT="$T/no-spool" SPOOL_BOX_ENV=/h/e HOME=/h GIT_DIR=/h/g \
  HOME_SCRATCH_AGE_H=1 HOME_SCRATCH_RE=. HOME_SCRATCH_ROOTS=/h HOME_SCRATCH_LINK_ROOTS=/h HOME_SCRATCH_TMP_ROOTS=/h HOME_SCRATCH_NOGIT=1 HOME_SCRATCH_LANES=/h/l \
  HOME_SCRATCH_SUDO=0 HOME_SCRATCH_REPO=/h/r HOME_SCRATCH_TWIN_DAYS=999 MADE_UP_LATER=1)"; rc=$?
for u in "$me" agentb; do
  want="DRY_RUN=0
HOME=$T/home
HOME_SCRATCH_NOGIT=0
HOME_SCRATCH_TMP_ROOTS=/tmp /var/tmp /mnt/data/tmp
LC_ALL=C.UTF-8
LOGNAME=$u
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
USER=$u"
  [ "$(LC_ALL=C sort "$HL.env.$u")" = "$(LC_ALL=C sort <<<"$want")" ] && pass "3h. no variable of the caller reaches the action ($([ "$u" = agentb ] && echo "through sudo" || echo "the caller's own user"))" || fail "3h. environment of $u ($(cat "$HL.env.$u") / $out)"
done
[ "$rc" = 0 ] && [ "$(cat "$HL")" = "$me $act DRY_RUN=0
agentb $act DRY_RUN=0" ] && [ "$(cat "$HL.sudo")" = agentb ] && pass "3h. due: once per user, another user through sudo" || fail "3h. due (rc $rc: $out / $(cat "$HL"))"
grep -q 'HOME-SCRATCH user=agentb rc=0 removed=1 (5 MB) kept=3 dry_run=0 kept_why=recent:2,unpushed:1$' <<<"$out" && [ "$(grep -c HOME-SCRATCH <<<"$out")" = 2 ] \
  && grep -q 'REMOVE 5MB /h/rv-1' <<<"$out" && pass "3h. one log line per user: how many, how many MB, what was kept" || fail "3h. log line ($out)"
out="$(hs)"
grep -q 'SKIP step homescratch: its last start is under a day old' <<<"$out" && [ ! -s "$HL" ] && pass "3h. the next gated tick of the same day skips it" || fail "3h. not due ($out)"
touch -d '25 hours ago' "$HS"; out="$(hs BOX_SWEEP_RUNLOG_USERS="root toor ghost nohome nosudo bad $me")"; rc=$?
[ "$(cat "$HL")" = "bad $act DRY_RUN=0
$me $act DRY_RUN=0" ] && [ "$(cat "$HL.sudo")" = "nosudo
bad" ] && pass "3h. a day later it is due; root, uid 0 under another name, an unknown user and one with no home never run" || fail "3h. users ($out / $(cat "$HL" "$HL.sudo"))"
[ "$(grep -c 'SKIP homescratch user=\(root\|toor\): never as root' <<<"$out")" = 2 ] && grep -q "INFO homescratch user=nohome: no $T/no-such-home" <<<"$out" && grep -q 'WARN homescratch user=ghost: no such user' <<<"$out" \
  && pass "3h. ...each with one log line" || fail "3h. skip lines ($out)"
[ "$rc" = 1 ] && grep -q 'user=nosudo rc=1 no DONE line' <<<"$out" && grep -q 'user=bad rc=2 refused: the lane worktree roots are unknown: nothing removed kept_why=-$' <<<"$out" && grep -q "user=$me rc=0 removed=1" <<<"$out" \
  && grep -q 'FAIL step homescratch rc=1' <<<"$out" && grep -q journal-sweep "$L" && pass "3h. a refused sudo and a refusing user (its reason on the line, no done count) stop neither the next user nor the next step" || fail "3h. failing (rc $rc: $out)"
# SPL-10233: who of the spool group is swept (sat's polkitd: uid 987, home "/")
cat >"$T/grp-getent" <<EOF
#!/bin/sh
case "\$1 \$2" in
  group*) [ -z "\$MEMBERS" ] || echo "spool-agents:x:9:\$MEMBERS" ;;
  *" gone") exit 2 ;;
  *" broken") exit 3 ;;
  *" polkitd") echo "polkitd:x:987:987::/:/usr/sbin/nologin" ;;
  *" slash") echo "slash:x:1500:1500:://.:/bin/sh" ;;
  *" low") echo "low:x:999:999::$T/home:/bin/sh" ;;
  *" first") echo "first:x:1000:1000::$T/home:/usr/sbin/nologin" ;;
  *) echo "\$2:x:4000:4000::$T/home:/bin/sh" ;;
esac
EOF
chmod +x "$T/grp-getent"; (cd "$T/home" && mkdir -p var/log); printf '# UID_MIN 7\nUID_MIN\t\t  1000\nSYS_UID_MIN 100\n' >"$T/login.defs"
grp() { local m="$1"; shift; hs MEMBERS="$m" SPOOL_TEST=0 SPOOL_AGENT_USER= SPOOL_BOX_ENV="$T/no-box.env" BOX_SWEEP_GETENT="$T/grp-getent" BOX_SWEEP_LOGIN_DEFS="$T/login.defs" \
  BOX_SWEEP_STEPS='runlogs homescratch' BOX_SWEEP_GATE=0 "$@"; }
ran() { [ "$(cut -d' ' -f1 "$HL" | tr '\n' ' ')" = "$1 " ]; }
out="$(grp first,polkitd,gone)"; rc=$?
[ "$rc" = 0 ] && ran "$me first" && grep -q 'STEP-OK runlogs' <<<"$out" && grep -q 'STEP-OK homescratch' <<<"$out" && ! grep -q polkitd "$HL.sudo" \
  && pass "3h. a system account and an unknown name in the group start nothing, both steps read OK; uid 1000 with a nologin shell stays" || fail "3h. system account (rc $rc: $out / $(cat "$HL.sudo"))"
[ "$(grep -c 'polkitd' <<<"$out")" = 1 ] && grep -q 'SKIP users of group spool-agents: polkitd (system account, uid 987 under 1000), gone (no passwd entry)$' <<<"$out" \
  && pass "3h. ...one line per run names each and why" || fail "3h. left-out line ($out)"
out="$(grp slash,first)"; rc=$?
[ "$rc" = 0 ] && ran "$me first" && ! grep -q slash "$HL.sudo" && [ "$(grep -c 'SKIP \(runlogs\|homescratch\) user=slash: its home is /' <<<"$out")" = 2 ] \
  && pass "3h. a home of / is swept by neither step, whatever the uid" || fail "3h. home / (rc $rc: $out / $(cat "$HL.sudo"))"
out="$(grp first BOX_SWEEP_STEPS=runlogs HOME=/)"; rc=$?
[ "$rc" = 0 ] && grep -q "SKIP runlogs user=$me: its home is /" <<<"$out" && pass "3h. ...nor the running user's own" || fail "3h. own home / (rc $rc: $out)"
grp low SPOOL_AGENT_USER=low >/dev/null; ran "$me low" && r1=ok || r1="agent: $(cat "$HL")"
grp '' BOX_SWEEP_RUNLOG_USERS=low >/dev/null; ran low && r2=ok || r2="explicit: $(cat "$HL")"
[ "$r1$r2" = okok ] && pass "3h. SPOOL_AGENT_USER and an explicit list stay, whatever the uid" || fail "3h. kept ($r1 / $r2)"
out="$(grp low,first BOX_SWEEP_LOGIN_DEFS="$T/no-defs")"; ran "$me first" && grep -q 'low (system account, uid 999 under 1000)' <<<"$out" && r1=ok || r1="no defs: $out"
echo 'UID_MIN 500' >"$T/login500"; grp low BOX_SWEEP_LOGIN_DEFS="$T/login500" >/dev/null; ran "$me low" && r2=ok || r2="500: $(cat "$HL")"
[ "$r1$r2" = okok ] && pass "3h. UID_MIN comes from login.defs, 1000 when it cannot be read" || fail "3h. UID_MIN ($r1 / $r2)"
out="$(grp '')"; rc=$?
[ "$rc" = 0 ] && ran "$me" && ! grep -q 'SKIP users' <<<"$out" && pass "3h. an empty group: the running user alone, no left-out line" || fail "3h. empty group (rc $rc: $out)"
out="$(grp nosudo,broken,first)"; rc=$?
[ "$rc" = 1 ] && ran "$me first" && grep -q 'FAIL step runlogs' <<<"$out" && grep -q 'FAIL step homescratch' <<<"$out" && grep -q 'WARN homescratch user=broken' <<<"$out" \
  && pass "3h. a real user whose part fails, or whose lookup breaks, still fails the step" || fail "3h. real failure (rc $rc: $out)"
out="$(hs BOX_SWEEP_HOME_SCRATCH=yes)"; rc=$?
[ "$rc" = 2 ] && grep -q 'BOX_SWEEP_HOME_SCRATCH must be 0 or 1' <<<"$out" && [ ! -s "$HL" ] && pass "3h. a BOX_SWEEP_HOME_SCRATCH that is not 0 or 1 is refused" || fail "3h. bad switch (rc $rc: $out)"

# ---- 3g. the fast drop (SPL-5837) ------------------------------------------------
R="$T/cg" W="$T/writers.state" did=01e76e4ab6e7d87f254ed20df073f74a2e1f18ef62478bbbfba2631adc893ea9
mkdir -p "$R/system.slice/docker-$did.scope" "$R/system.slice/cron.service" "$R/user.slice"
cgw() { echo "259:0 rbytes=1 wbytes=$2 rios=1 wios=1" >"$R/$1/io.stat"; }
cgw . 9000000000; cgw system.slice 5000000000; cgw "system.slice/docker-$did.scope" 1000; cgw system.slice/cron.service 1000; cgw user.slice 1000
printf '#!/bin/sh\necho /c361-ub\n' >"$T/dk-stub"; chmod +x "$T/dk-stub"
dtw() { DISK_WRITERS_CGROUP_ROOT="$R" DISK_WRITERS_DOCKER="$T/dk-stub" bash "$PROJ_ROOT/src/bash/scripts/disk-top-writers.sh" "$W" 2>&1; }
out="$(dtw)"; rc=$?
[ "$rc" = 0 ] && [ -z "$out" ] && [ "$(wc -l <"$W")" = 3 ] && pass "3g. the first writers call prints nothing and records the 3 deepest cgroups" || fail "3g. first call (rc $rc: $out / $(cat "$W" 2>/dev/null))"
cgw "system.slice/docker-$did.scope" $((3 * 1073741824 + 1000)); cgw system.slice/cron.service 10000000; cgw system.slice 99000000000
out="$(dtw)"
[ "$out" = "3072 docker:c361-ub (01e76e4ab6e7)" ] && pass "3g. the next call names the container that wrote 3 GB, not the 10 MB service nor the parent slice" || fail "3g. writers ($out)"
out="$(dtw)"
[ -z "$out" ] && pass "3g. RED CONTROL: no new writes since the last call -> no writer" || fail "3g. no delta ($out)"

printf '#!/bin/sh\necho "468000 docker:c361-ub (01e76e4ab6e7)"\n' >"$T/w-stub"; chmod +x "$T/w-stub"
# the fake steps: sessions -> spl-session-prune, tmp -> tmp-stale-sweep, docker -> prune-docker-images
fd() { BOX_SWEEP_WRITERS="$T/w-stub" BOX_SWEEP_STEPS='sessions tmp worktrees docker' bsw DRY_RUN=0 BOX_SWEEP_GATE=1 "$@"; }
touch "$T/sweep.lock.last-normal"; rm -f "$T/sweep.lock.drop-noted"; : >"$L"; : >"$T/sent"
out="$(FREE=27 fd BOX_SWEEP_PREV_FREE_PCT=35)"
grep -q 'ESCALATE free fell 8% in one tick (35% -> 27%' <<<"$out" && grep -q "START .* level=low free=27%" <<<"$out" \
  && pass "3g. 35 -> 27% free runs the low level under the gate" || fail "3g. escalate low ($out)"
grep -q 'TOP-WRITER 468000 MB since the last tick: docker:c361-ub (01e76e4ab6e7)' <<<"$out" && pass "3g. the top writer is logged" || fail "3g. top writer ($out)"
[ "$(grep -c . "$T/sent")" = 1 ] && grep -q -- '--to orchestrator --kind note --task disk-sweep-.* FAST DROP .* fell 8% .*468000 docker:c361-ub' "$T/sent" \
  && pass "3g. ONE note to the orchestrator names the fall and the writer" || fail "3g. note ($(cat "$T/sent"))"
[ "$(sed -n 1p "$L" | cut -d' ' -f1)" = tmp-stale-sweep ] && [ "$(tail -n 1 "$L" | cut -d' ' -f1)" = spl-session-prune ] \
  && pass "3g. under pressure the sessions step runs last" || fail "3g. order ($(cat "$L"))"
: >"$T/sent"; out="$(FREE=18 fd BOX_SWEEP_PREV_FREE_PCT=27)"
[ ! -s "$T/sent" ] && grep -q "level=low free=18%" <<<"$out" && pass "3g. ...once: the next fast-drop tick sends no new note" || fail "3g. note repeat ($(cat "$T/sent") / $out)"
out="$(FREE=12 fd BOX_SWEEP_PREV_FREE_PCT=18)"
grep -q "START .* level=crit free=12% (planted) docker_until=2h" <<<"$out" && pass "3g. 18 -> 12%: one more such fall is under 7%, so crit" || fail "3g. crit ($out)"
for c in "31 BOX_SWEEP_DROP_PCT=5 a 4% fall" "27 BOX_SWEEP_DROP_PCT=0 an 8% fall with BOX_SWEEP_DROP_PCT=0"; do
  read -r f kv why <<<"$c"; : >"$L"; : >"$T/sent"
  out="$(FREE=$f fd BOX_SWEEP_PREV_FREE_PCT=35 "$kv" BOX_SWEEP_GATE=0)"
  grep -q "level=normal" <<<"$out" && ! grep -q ESCALATE <<<"$out" && [ ! -s "$T/sent" ] && [ "$(sed -n 1p "$L" | cut -d' ' -f1)" = spl-session-prune ] \
    && pass "3g. CONTROL: $why stays normal, sessions first, no note" || fail "3g. control $why ($out)"
done
echo 50 >"$T/sweep.lock.last-free"; : >"$T/sent"; rm -f "$T/sweep.lock.drop-noted"
out="$(FREE=40 fd)"
grep -q 'ESCALATE free fell 10% in one tick (50% -> 40%' <<<"$out" && pass "3g. the last tick's record ($T/sweep.lock.last-free) is read" || fail "3g. record ($out)"
touch -d '1 hour ago' "$T/sweep.lock.last-free"; out="$(FREE=40 fd BOX_SWEEP_GATE=0)"
! grep -q ESCALATE <<<"$out" && pass "3g. CONTROL: a record older than 35 min is no tick" || fail "3g. old record ($out)"
rm -f "$T/sweep.lock.last-free"; out="$(fd BOX_SWEEP_FREE_PCT= BOX_SWEEP_GATE=0)"
grep -qE '^[0-9]+$' "$T/sweep.lock.last-free" && pass "3g. an unplanted live tick records its free %" || fail "3g. no record ($out)"

echo "box-disk-sweep: ${fails} failure(s)"
[ "$fails" -eq 0 ]
