#!/usr/bin/env bash
# test-lane-rebase-tick.sh — the 5-min lane tick (SPL-8237): a clean lane
#   behind origin/master is rebased under its own identity; a lane with
#   uncommitted work or a running pre-push gate is skipped; a conflict is
#   aborted (branch unchanged) and noted once; a lane behind its own upstream
#   is pulled with --rebase first; another lane's review branch that changes
#   one of the lane's files is reported as OVERLAP once, a disjoint one never;
#   the minutes between ticks do nothing; --dry-run changes nothing.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="$T_SCRIPTS/lane-rebase-tick.sh"
export XDG_CACHE_HOME="$T_TMP/cache" GIT_CONFIG_GLOBAL="$T_TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch master
SENT="$T_TMP/sent"; : >"$SENT"
cat >"$T_TMP/send.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$SENT"
exit \${SEND_RC:-0}
EOF
chmod +x "$T_TMP/send.sh"
export LANE_REBASE_SEND="$T_TMP/send.sh" LANE_REBASE_FROM=c-001 LANE_REBASE_EVERY_MIN=5
# the fleet lane map: c-093 is not live
export LANE_REBASE_LIVE_IDS="c-050 c-051 c-052 c-053 c-090 c-091 c-092"
g() { git -c user.name=FirstName\ LastName -c user.email=dev@example.com "$@"; }
commit() {  # DIR FILE TEXT
  printf '%s\n' "$3" >"$1/$2" && g -C "$1" add "$2" && g -C "$1" commit -qm "$2 $3"
}

O="$T_TMP/origin.git"; W="$T_TMP/wt"
git init -q --bare "$O"
g clone -q "$O" "$T_TMP/seed" 2>/dev/null
commit "$T_TMP/seed" base.txt base && commit "$T_TMP/seed" shared.txt one &&
  printf '1\n2\n3\n4\n5\n6\n' >"$T_TMP/seed/c50.txt" && g -C "$T_TMP/seed" add c50.txt && g -C "$T_TMP/seed" commit -qm c50
g -C "$T_TMP/seed" push -q origin master
for id in c-050 c-051 c-052 c-053; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work"
done
commit "$W/c-050" a.txt lane50 && printf '1\n2\n3\n4\n5\ny\n' >"$W/c-050/c50.txt" && g -C "$W/c-050" commit -qam c50y
commit "$W/c-051" b.txt lane51 && echo dirty >>"$W/c-051/b.txt"
commit "$W/c-052" shared.txt lane52
commit "$W/c-053" d.txt lane53
# c-053 tracks its own review branch, which holds one commit it lacks
g -C "$W/c-053" push -q origin c-053-work:review/c-053-work
g clone -q "$O" "$T_TMP/peer" && g -C "$T_TMP/peer" checkout -qb review/c-053-work origin/review/c-053-work
commit "$T_TMP/peer" e.txt peer && g -C "$T_TMP/peer" push -q origin review/c-053-work
g -C "$W/c-053" branch -q --set-upstream-to=origin/review/c-053-work
# another live lane's review branch conflicts with c-050 in a.txt; a second
# one is disjoint; a third changes c-050's c50.txt in other hunks (merges
# clean: no overlap); a fourth conflicts but its lane is not live
g -C "$T_TMP/peer" checkout -qb review/c-090-x origin/master && commit "$T_TMP/peer" a.txt peer90 &&
  g -C "$T_TMP/peer" push -q origin review/c-090-x
g -C "$T_TMP/peer" checkout -qb wip/c-091-y origin/master && commit "$T_TMP/peer" z.txt peer91 &&
  g -C "$T_TMP/peer" push -q origin wip/c-091-y
g -C "$T_TMP/peer" checkout -qb review/c-092-h origin/master && printf 'x\n2\n3\n4\n5\n6\n' >"$T_TMP/peer/c50.txt" &&
  g -C "$T_TMP/peer" add c50.txt && g -C "$T_TMP/peer" commit -qm c50 && g -C "$T_TMP/peer" push -q origin review/c-092-h
g -C "$T_TMP/peer" checkout -qb review/c-093-old origin/master && commit "$T_TMP/peer" a.txt stale93 &&
  g -C "$T_TMP/peer" push -q origin review/c-093-old
# trunk moves on: c-052's shared.txt now conflicts
commit "$T_TMP/seed" shared.txt two && commit "$T_TMP/seed" c.txt trunk && g -C "$T_TMP/seed" push -q origin master
for id in c-050 c-051 c-052 c-053; do
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
# c-053 waits on the first tick in its pre-push gate (pid of this shell)
st="$(cat /proc/$$/stat)"; st="${st##*) }"; st="$(awk '{ print $20 }' <<<"$st")"
mkdir -p "$XDG_CACHE_HOME/csi-spl"
pf="$XDG_CACHE_HOME/csi-spl/pre-push.$(printf '%s' "$W/c-053" | sha1sum | cut -c1-12).pid"
echo "$$ $st" >"$pf"
h50="$(git -C "$W/c-050" rev-parse HEAD)"; h52="$(git -C "$W/c-052" rev-parse HEAD)"; h53="$(git -C "$W/c-053" rev-parse HEAD)"
t0="$(date +%s)"
# the dry run fetches nothing: the lanes' own FETCH brought the refs
for id in c-050 c-051 c-052 c-053; do git -C "$W/$id" fetch -q --all; done

before="$(cd "$T_TMP" && find . \( -path ./cache -o -path "*/objects" \) -prune -o -type f -newer "$R" -print | sort | md5sum)"
out="$(LANE_REBASE_NOW="$t0" bash "$R" --dry-run 2>&1)"; rc=$?
eq "dry run exits 0" 0 "$rc"
has "dry run names the rebase it would do" "WOULD-REBASE c-050 behind=2 upstream_ahead=0" "$out"
eq "dry run changed nothing" "$h50" "$(git -C "$W/c-050" rev-parse HEAD)"
# merge-tree writes loose objects only
eq "dry run wrote nothing and sent nothing" "$before" "$(cd "$T_TMP" && find . \( -path ./cache -o -path "*/objects" \) -prune -o -type f -newer "$R" -print | sort | md5sum)"

# The sender exits 6 here, as spool-send.sh does AFTER delivering to a pane
# with unsent text: the note still counts (held below, once per HEAD).
out="$(SEND_RC=6 LANE_REBASE_NOW="$t0" bash "$R" 2>&1)"; rc=$?
eq "a tick exits 0" 0 "$rc"
has "a clean lane behind is rebased" "REBASED c-050 ${h50:0:10}.." "$out"
check "c-050 now holds origin/master" git -C "$W/c-050" merge-base --is-ancestor origin/master HEAD
eq "c-050 keeps its two commits" 2 "$(git -C "$W/c-050" rev-list --count origin/master..HEAD)"
eq "the rebase kept the lane's committer" "dev@example.com" "$(git -C "$W/c-050" log -1 --format=%ce)"
has "uncommitted work is skipped" "SKIP c-051 uncommitted changes" "$out"
has "the dirty lane keeps its edit" "dirty" "$(cat "$W/c-051/b.txt")"
has "a conflict is aborted and reported" "CONFLICT c-052 rebase onto origin/master aborted, HEAD ${h52:0:10}" "$out"
eq "the conflicted branch is unchanged" "$h52" "$(git -C "$W/c-052" rev-parse HEAD)"
check "no rebase is left in progress" test ! -d "$(git -C "$W/c-052" rev-parse --absolute-git-dir)/rebase-merge"
has "the conflict is noted to the lane" "--to c-052 --kind note --no-ask --body REBASE-CONFLICT" "$(cat "$SENT")"
has "the note says abort + BLOCKED, never resolve alone (owner msg 4fd9909e)" "Stop, do not resolve it: post BLOCKED BY rebase conflict with origin/master IN <your topic>, BECAUSE <files> and send the same line to the orchestrator" "$(cat "$SENT")"
has "a running pre-push gate is skipped" "SKIP c-053 its check runs (pre-push pid $$)" "$out"
eq "the gated lane is untouched" "$h53" "$(git -C "$W/c-053" rev-parse HEAD)"
has "a shared file on another lane's branch is an OVERLAP" "c-050 OVERLAP review/c-090-x c-090 a.txt" "$out"
hasnt "a disjoint branch is not reported" "wip/c-091-y" "$out"
hasnt "a shared file that merges clean is not reported" "review/c-092-h" "$out"
hasnt "a branch of a lane that is not live is not reported" "review/c-093-old" "$out"
hasnt "a lane's own branch is not reported" "OVERLAP review/c-053-work" "$out"
has "the overlap is noted to the lane" "--to c-050 --kind note --no-ask --body Other lanes' in-flight branches" "$(cat "$SENT")"
has "the summary line" "lanes=4 rebased=1 skipped=2 conflicts=1 overlaps=1 median_behind=2 max_behind=2" "$out"
hasnt "a lane with no pre-push pidfile prints no shell error" "No such file" "$out"

eq "a minute later the tick does nothing" "" "$(LANE_REBASE_NOW=$((t0 + 60)) bash "$R" 2>&1)"

rm -f "$pf"; : >"$SENT"
out="$(LANE_REBASE_NOW=$((t0 + 300)) bash "$R" 2>&1)"; rc=$?
eq "the next tick exits 0" 0 "$rc"
has "a lane behind its own upstream is pulled, then rebased" "REBASED c-053 ${h53:0:10}.." "$out"
eq "c-053 holds its upstream's commit" peer "$(git -C "$W/c-053" show HEAD:e.txt 2>&1)"
check "c-053 holds origin/master" git -C "$W/c-053" merge-base --is-ancestor origin/master HEAD
eq "c-053 made no merge commit" 0 "$(git -C "$W/c-053" rev-list --merges --count HEAD)"
has "the same conflict is reported again" "CONFLICT c-052" "$out"
hasnt "but noted only once per HEAD" "c-052" "$(cat "$SENT")"
hasnt "an unchanged overlapping branch is not reported again" "OVERLAP review/c-090-x" "$out"
eq "a bad cadence is refused" 64 "$(LANE_REBASE_EVERY_MIN=x bash "$R" >/dev/null 2>&1; echo $?)"
eq "a bad argument is refused" 64 "$(bash "$R" --now >/dev/null 2>&1; echo $?)"
t_done
