#!/usr/bin/env bash
# test-lane-rebase-tick-busy.sh — the lane rebase tick never moves a lane
#   tree while a pre-push gate or a do_spl_review_ready self-check runs in it
#   (SPL-8458; c-676's gate and c-740's self-check were rebased under them).
#   The runs are fakes: a process whose cwd is outside the lane (so the
#   agent-alive read does not see it and only the busy check stands) holds
#   the busy marker both actions write (csi-spl-iac
#   lib/bash/funcs/tree-busy.func.sh), or the pidfile check-pre-push.func.sh
#   writes, in the field order it really writes ("<pid> <pgid> <start>
#   <tree>", the pgid blank when ps gave none). A marker or pidfile of a run
#   that is gone, or of a re-used pid, never blocks; a dead marker is removed;
#   a marker that appears while the tick replays the lane stops the move.
#   The lanes are c-061.fx .. c-067.fx, ids no seat can have: the tick reads
#   the whole box's /proc for a process with SPOOL_AGENT_ID=<lane id>, and one
#   that exits between its two reads of the environment (id, then SPOOL_ROOT)
#   counts as this root's. With the bare ids a busy real seat c-064 turned the
#   lane into "SKIP c-064 its agent is alive" at random (SPL-9809).
#   RED on master before SPL-8458: c-061, c-062 and c-063 read REBASED.
#   The writers are proven in csi-spl-iac/src/bash/tests/stop-pre-push.tst.sh
#   (the gate) and csi-spl-orc/src/bash/tests/spl-review-ready.tst.sh.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="$T_SCRIPTS/lane-rebase-tick.sh"
# shellcheck source=../../../../../../csi-spl-iac/lib/bash/funcs/tree-busy.func.sh
. "$T_REPO/csi-spl-iac/lib/bash/funcs/tree-busy.func.sh"
export XDG_CACHE_HOME="$T_TMP/cache" GIT_CONFIG_GLOBAL="$T_TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch master
SENT="$T_TMP/sent"; : >"$SENT"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\n' "$SENT" >"$T_TMP/send.sh"; chmod +x "$T_TMP/send.sh"
# no lane's pane is alive (a non-empty list: an empty one counts every lane alive)
export LANE_REBASE_SEND="$T_TMP/send.sh" LANE_REBASE_FROM=c-001 LANE_REBASE_EVERY_MIN=5 \
  LANE_REBASE_PANES="%999" LANE_REBASE_TMPDIR="$T_TMP/rtmp" SPOOL_BOX_TAG=box1
mkdir -p "$LANE_REBASE_TMPDIR" "$XDG_CACHE_HOME/csi-spl"
g() { git -c user.name=FirstName\ LastName -c user.email=dev@example.com "$@"; }
commit() {  # DIR FILE TEXT
  printf '%s\n' "$3" >"$1/$2" && g -C "$1" add "$2" && g -C "$1" commit -qm "$2 $3"
}
pids=()
trap 'for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done; rm -rf "$T_TMP"' EXIT
start_of() { _tree_busy_start "$1"; }
pf_of() { printf '%s/csi-spl/pre-push.%s.pid' "$XDG_CACHE_HOME" "$(printf '%s' "$1" | sha1sum | cut -c1-12)"; }
# hold <tree> <what>: a fake run, cwd /, that marks <tree> busy as the actions
# do and waits; its pid in $hp once the marker is there
hold() {
  local ready="$T_TMP/ready.${#pids[@]}"
  ( cd / && tree_busy_mark "$1" "$2" && : >"$ready" && exec sleep 300 ) &
  hp=$!; pids+=("$hp")
  # it marks the tree or it exits: no wall-clock limit a loaded box can miss
  until [ -e "$ready" ]; do
    kill -0 "$hp" 2>/dev/null || { nok "the fake run marked $1 busy"; return 1; }
    sleep 0.05
  done
}

ids="c-061.fx c-062.fx c-063.fx c-064.fx c-065.fx c-066.fx c-067.fx"
O="$T_TMP/origin.git"; W="$T_TMP/wt"
git init -q --bare "$O"
g clone -q "$O" "$T_TMP/seed" 2>/dev/null
commit "$T_TMP/seed" base.txt base && g -C "$T_TMP/seed" push -q origin master
for id in $ids; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
  printf '%s\tclaude\t%%%s\t%s\t20261218T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
export LANE_REBASE_LIVE_IDS="$ids"
commit "$T_TMP/seed" trunk.txt one && g -C "$T_TMP/seed" push -q origin master
for id in $ids; do g -C "$W/$id" fetch -q --all; done

# c-061: its review-ready self-check runs; c-062: its pre-push gate runs
hold "$W/c-061.fx" "review-ready self-check"; h61="$hp"
hold "$W/c-062.fx" "pre-push gate"; h62="$hp"
# c-063: a gate of older code, its pidfile only, as the gate writes it
( cd / && exec sleep 300 ) & h63=$!; pids+=("$h63")
s63="$(start_of "$h63")"
printf '%s %s %s %s\n' "$h63" "$(ps -o pgid= -p "$h63" | tr -d ' ')" "$s63" "$W/c-063.fx" >"$(pf_of "$W/c-063.fx")"
# c-064: the same with the pgid blank (ps gave none)
printf '%s  %s %s\n' "$h63" "$s63" "$W/c-064.fx" >"$(pf_of "$W/c-064.fx")"
# c-065: the marker of a run that is gone; c-066: a pidfile naming a live pid
# with another start time (the pid re-used)
( exit 0 ) & dead=$!; wait "$dead"
m65="$(tree_busy_file "$W/c-065.fx" "$dead")"; mkdir -p "${m65%/*}"; echo "$dead 12345 pre-push gate" >"$m65"
printf '%s %s %s %s\n' "$h63" 1 1 "$W/c-066.fx" >"$(pf_of "$W/c-066.fx")"
# c-067: its self-check starts while the tick replays it (a git stub writes
# the marker of a live run when the tick adds the throwaway worktree)
m67="$(tree_busy_file "$W/c-067.fx" "$h61")"
B="$T_TMP/bin"; mkdir -p "$B"
cat >"$B/git" <<EOF
#!/usr/bin/env bash
case " \$* " in *" -C $W/c-067.fx "*" worktree add "*) mkdir -p "${m67%/*}"; cat "$(tree_busy_file "$W/c-061.fx" "$h61")" >"$m67" ;; esac
exec $(command -v git) "\$@"
EOF
chmod +x "$B/git"
declare -A h0
for id in $ids; do h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done

out="$(PATH="$B:$PATH" LANE_REBASE_NOW="$(date +%s)" bash "$R" 2>&1)"; rc=$?
eq "a tick exits 0" 0 "$rc"
has "a running review-ready self-check is skipped" "SKIP c-061.fx its review-ready self-check runs (pid $h61)" "$out"
has "a running pre-push gate is skipped" "SKIP c-062.fx its pre-push gate runs (pid $h62)" "$out"
has "a gate's pidfile, in the order the gate writes it, is skipped" "SKIP c-063.fx its check runs (pre-push pid $h63)" "$out"
has "... and with its pgid blank" "SKIP c-064.fx its check runs (pre-push pid $h63)" "$out"
for id in c-061.fx c-062.fx c-063.fx c-064.fx c-067.fx; do
  eq "${id%.fx} is not moved" "${h0[$id]}" "$(git -C "$W/$id" rev-parse HEAD)"
done
has "a gone run's marker never blocks" "REBASED c-065.fx ${h0[c-065.fx]:0:10}.." "$out"
check "... and is removed" test ! -e "$m65"
has "a pidfile of a re-used pid never blocks" "REBASED c-066.fx ${h0[c-066.fx]:0:10}.." "$out"
has "a self-check started while the tick ran stops the move" "SKIP c-067.fx its review-ready self-check runs (pid $h61), started while the tick ran (not moved, nothing written)" "$out"
eq "no throwaway worktree is left" "" "$(ls -A "$LANE_REBASE_TMPDIR")"
has "the summary" "lanes=7 rebased=2 skipped=5 conflicts=0" "$out"

# the runs end: their lanes are rebased on the next tick, the markers gone
for p in "${pids[@]}"; do kill "$p" 2>/dev/null; wait "$p" 2>/dev/null; done; pids=()
out="$(LANE_REBASE_NOW="$(($(date +%s) + 300))" bash "$R" 2>&1)"
for id in c-061.fx c-062.fx c-063.fx c-067.fx; do has "${id%.fx} is rebased once its run ended" "REBASED $id ${h0[$id]:0:10}.." "$out"; done
eq "the ended runs' markers are removed" "" "$(find "${m67%/*}" "$(dirname "$(tree_busy_file "$W/c-061.fx" 1)")" -type f 2>/dev/null)"
t_done
