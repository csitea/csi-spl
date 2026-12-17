#!/usr/bin/env bash
# test-lane-rebase-tick.sh — the 5-min lane tick (SPL-8237): a clean lane
#   behind origin/master is rebased under its own identity; a lane with
#   uncommitted work or a running pre-push gate is skipped; a conflict is
#   aborted (branch unchanged) and noted once; a lane behind its own upstream
#   is pulled with --rebase first; another lane's review branch that changes
#   one of the lane's files is reported as OVERLAP once, a disjoint one never;
#   the minutes between ticks do nothing; --dry-run changes nothing; a lane
#   whose agent edits its tree while the tick runs keeps the edit (SPL-8296).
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
[ ! -r "$T_TMP/send-rc.\$4" ] || exit "\$(cat "$T_TMP/send-rc.\$4")"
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

# SPL-8296: the cron user is not the worktree owner. Stubs on PATH: stat names
# the owner from $T_TMP/owners, sudo logs "-u <user>" and runs the command (it
# refuses no-sudo-user like `sudo -n` without a rule), getent gives each fake
# owner a home under $T_TMP.
B="$T_TMP/bin"; OWN="$T_TMP/owners"; SUDOLOG="$T_TMP/sudo.log"; mkdir -p "$B"; : >"$OWN"; : >"$SUDOLOG"
cat >"$B/stat" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -c ] && [ "\$2" = %U ]; then u="\$(awk -v d="\$3" '\$1 == d { print \$2 }' "$OWN")"; [ -z "\$u" ] || { echo "\$u"; exit 0; }; fi
exec $(command -v stat) "\$@"
EOF
cat >"$B/sudo" <<EOF
#!/usr/bin/env bash
[ "\$1" = -n ] && [ "\$2" = -u ] || exit 2
printf '%s %s\n' "\$3" "\${*:4}" >>"$SUDOLOG"
[ "\$3" != no-sudo-user ] || { echo "sudo: a password is required" >&2; exit 1; }
shift 3; exec "\$@"
EOF
cat >"$B/getent" <<EOF
#!/usr/bin/env bash
[ "\$1" = passwd ] && [ "\$2" != "\$(id -un)" ] && { echo "\$2:x:1:1::$T_TMP/home-\$2:/bin/sh"; exit 0; }
exec $(command -v getent) "\$@"
EOF
chmod +x "$B/stat" "$B/sudo" "$B/getent"
commit "$T_TMP/seed" top.txt one && mkdir -p "$T_TMP/seed/sub" && commit "$T_TMP/seed" sub/s.txt one && g -C "$T_TMP/seed" push -q origin master
for id in c-054 c-055 c-056 c-057; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
commit "$T_TMP/seed" top.txt two && commit "$T_TMP/seed" sub/s.txt two && g -C "$T_TMP/seed" push -q origin master
# c-054 and c-057 belong to lane-owner, c-055 to a user the tick may not sudo
# to, c-056 to the tick's own user with a directory it cannot write
printf '%s lane-owner\n%s no-sudo-user\n%s lane-owner\n' "$W/c-054" "$W/c-055" "$W/c-057" >"$OWN"
chmod a-w "$W/c-056/sub"
# c-057's owner runs its pre-push gate: the pidfile is under the OWNER's cache
mkdir -p "$T_TMP/home-lane-owner/.cache/csi-spl"
echo "$$ $st" >"$T_TMP/home-lane-owner/.cache/csi-spl/pre-push.$(printf '%s' "$W/c-057" | sha1sum | cut -c1-12).pid"
declare -A h0 s0
for id in c-054 c-055 c-056 c-057; do
  git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; s0[$id]="$(git -C "$W/$id" status --porcelain)"
done
: >"$SENT"
out="$(PATH="$B:$PATH" LANE_REBASE_NOW=$((t0 + 600)) bash "$R" 2>&1)"; rc=$?
eq "a tick over other owners' lanes exits 0" 0 "$rc"
has "another owner's clean lane is rebased" "REBASED c-054 ${h0[c-054]:0:10}.." "$out"
check "c-054 now holds origin/master" git -C "$W/c-054" merge-base --is-ancestor origin/master HEAD
has "its rebase ran as its owner, in the C locale" "lane-owner env LC_ALL=C GIT_EDITOR=true GIT_TERMINAL_PROMPT=0 git -C $W/c-054 -c user.name=FirstName LastName -c user.email=dev@example.com rebase" "$(cat "$SUDOLOG")"
has "its fetch ran as its owner" "lane-owner env GIT_TERMINAL_PROMPT=0 git -C $W/c-054 fetch" "$(cat "$SUDOLOG")"
hasnt "the tick's own lanes run without sudo" "$W/c-056 " "$(cat "$SUDOLOG")"
has "a refused sudo reads PERM" "PERM c-055 rebase onto origin/master as no-sudo-user: sudo: a password is required" "$out"
has "a write the owner may not do reads PERM" "PERM c-056 rebase onto origin/master as $(id -un): error: unable to unlink old 'sub/s.txt': Permission denied" "$out"
hasnt "a permission failure is never a CONFLICT" "CONFLICT" "$out"
hasnt "and sends no REBASE-CONFLICT note" "REBASE-CONFLICT" "$(cat "$SENT")"
for id in c-055 c-056; do
  eq "$id HEAD is what it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse HEAD)"
  eq "$id status is what it was" "${s0[$id]}" "$(git -C "$W/$id" status --porcelain)"
done
has "the owner's running pre-push gate is seen" "SKIP c-057 its check runs (pre-push pid $$)" "$out"
eq "the gated lane of another owner is untouched" "${h0[c-057]}" "$(git -C "$W/c-057" rev-parse HEAD)"
has "the summary counts the PERM lanes" "lanes=4 rebased=1 skipped=1 conflicts=0 overlaps=0 median_behind=2 max_behind=2 perms=2" "$out"
chmod u+w "$W/c-056/sub"
# SPL-8296 W1: the lane's agent edits its tree while the tick runs. A git stub
# wraps the tick's rebase of each lane named in $RACE: "before" appends a line
# to a tracked file just before git runs (git refuses: unstaged changes),
# "after" just after it failed (a checkout failed part way, the agent edited
# meanwhile). c-060 edits its own file, c-061 one the trunk changes too, c-062
# fails on sub/ and edits its own file; c-063 belongs to another owner and
# its gate runs as the tick's user.
RB="$T_TMP/racebin"; RACE="$T_TMP/race"; mkdir -p "$RB"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2, \$3 }' "$RACE")"
case " \$* " in *" rebase -q --no-autostash origin/master "*) ;; *) w="" ;; esac
[ "\${w%% *}" != before ] || echo agent-edit >>"\$2/\${w#* }"
$(command -v git) "\$@"; rc=\$?
[ "\${w%% *}" != after ] || echo agent-edit >>"\$2/\${w#* }"
exit \$rc
EOF
chmod +x "$RB/git"
for id in c-060 c-061 c-062 c-063; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
commit "$T_TMP/seed" top.txt three && commit "$T_TMP/seed" sub/s.txt three && g -C "$T_TMP/seed" push -q origin master
printf '%s before c-060.txt\n%s before top.txt\n%s after c-062.txt\n' "$W/c-060" "$W/c-061" "$W/c-062" >"$RACE"
chmod a-w "$W/c-062/sub"
printf '%s lane-owner\n' "$W/c-063" >"$OWN"
echo "$$ $st" >"$XDG_CACHE_HOME/csi-spl/pre-push.$(printf '%s' "$W/c-063" | sha1sum | cut -c1-12).pid"
for id in c-060 c-061 c-062 c-063; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
: >"$SENT"
out="$(PATH="$RB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 1200)) bash "$R" 2>&1)"; rc=$?
eq "a tick over lanes edited meanwhile exits 0" 0 "$rc"
has "a rebase refused over the agent's edit is a SKIP" "SKIP c-060 its tree changed while the tick ran (rebase onto origin/master refused, nothing written)" "$out"
has "also when the edited file is one the trunk changes" "SKIP c-061 its tree changed while the tick ran" "$out"
eq "c-060 keeps the agent's edit" " M c-060.txt" "$(git -C "$W/c-060" status --porcelain --untracked-files=no)"
eq "c-061 keeps the agent's edit" " M top.txt" "$(git -C "$W/c-061" status --porcelain --untracked-files=no)"
has "c-061's edited file still holds it" "agent-edit" "$(cat "$W/c-061/top.txt")"
has "a failed step over the agent's edit resets nothing" "PERM c-062 rebase onto origin/master as $(id -un): error: unable to unlink old 'sub/s.txt': Permission denied; HEAD ${h0[c-062]:0:10} (was ${h0[c-062]:0:10}), TREE DIFFERS from before (changed meanwhile, not reset: c-062.txt)" "$out"
has "c-062 keeps the agent's edit" "agent-edit" "$(cat "$W/c-062/c-062.txt")"
for id in c-060 c-061 c-062; do eq "$id HEAD is what it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse HEAD)"; done
hasnt "an edit while the tick runs is never a CONFLICT" "CONFLICT" "$out"
hasnt "and sends no note" "REBASE-CONFLICT" "$(cat "$SENT")"
has "another owner's lane gated by the tick's user is seen" "SKIP c-063 its check runs (pre-push pid $$)" "$out"
eq "c-063 is untouched" "${h0[c-063]}" "$(git -C "$W/c-063" rev-parse HEAD)"
has "the summary counts them" "lanes=4 rebased=0 skipped=3 conflicts=0 overlaps=0" "$out"
chmod u+w "$W/c-062/sub"
# SPL-8296 R7 r2 W1: the agent edits DURING the replay (a post-checkout hook
# fires once, after the rebase checked out the trunk, before it picks the
# lane's commits): c-064 re-saves its own file (untracked on the trunk), c-065
# edits a tracked file, c-066 stages that edit. W2: c-067's agent starts its
# own rebase (stopped on a conflict) after the tick looked.
for id in c-064 c-065 c-066 c-067; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
commit "$W/c-067" shared.txt lane67
commit "$T_TMP/seed" shared.txt four && commit "$T_TMP/seed" five.txt five && g -C "$T_TMP/seed" push -q origin master
hook() {  # DIR SHELL: SHELL once, on the first checkout after now
  printf '#!/bin/sh\n[ -e .git/hook-done ] && exit 0\ntouch .git/hook-done\n%s\n' "$2" >"$1/.git/hooks/post-checkout"
  chmod +x "$1/.git/hooks/post-checkout"
}
hook "$W/c-064" 'echo agent-edit >>c-064.txt'
hook "$W/c-065" 'echo agent-edit >>base.txt'
hook "$W/c-066" 'echo agent-edit >>base.txt && git add base.txt'
printf '%s own\n' "$W/c-067" >"$RACE"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2 }' "$RACE")"
case " \$* " in *" rebase -q --no-autostash origin/master "*) ;; *) w="" ;; esac
[ "\$w" != own ] || $(command -v git) -C "\$2" -c user.name=A -c user.email=a@example.com rebase -q origin/master >/dev/null 2>&1
exec $(command -v git) "\$@"
EOF
for id in c-064 c-065 c-066 c-067; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
: >"$SENT"
out="$(PATH="$RB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 1800)) bash "$R" 2>&1)"; rc=$?
eq "a tick over lanes edited during the replay exits 0" 0 "$rc"
for id in c-064 c-065 c-066; do
  has "$id's stopped rebase over the agent's edit is a SKIP" "SKIP $id its tree changed while the tick ran (rebase onto origin/master stopped" "$out"
  eq "$id: no rebase left behind" no "$([ -e "$W/$id/.git/rebase-merge" ] && echo yes || echo no)"
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
done
has "c-064's re-saved file keeps the edit" "agent-edit" "$(cat "$W/c-064/c-064.txt")"
has "c-064's checkout refused over its file: HEAD left detached, said so" "SKIP c-064 its tree changed while the tick ran (rebase onto origin/master stopped, the change kept, HEAD DETACHED at" "$out"
has "and its lane is told how to get back" "--to c-064 --kind note --no-ask --body REBASE-STOPPED:" "$(cat "$SENT")"
has "with the plain checkout of its branch" "then 'git checkout c-064-work'" "$(cat "$SENT")"
for id in c-065 c-066; do
  has "$id is undone without a reset" "SKIP $id its tree changed while the tick ran (rebase onto origin/master stopped, undone without a reset: HEAD ${h0[$id]:0:10}, the change kept)" "$out"
  eq "$id HEAD is what it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse HEAD)"
  has "$id's edit is kept" "agent-edit" "$(cat "$W/$id/base.txt")"
done
eq "c-065's unstaged edit stays unstaged" " M base.txt" "$(git -C "$W/c-065" status --porcelain --untracked-files=no)"
eq "c-066's staged edit stays staged" "M  base.txt" "$(git -C "$W/c-066" status --porcelain --untracked-files=no)"
has "the agent's own rebase is never ended" "SKIP c-067 its own rebase started while the tick ran (rebase onto origin/master refused, nothing written)" "$out"
eq "c-067's own rebase is still there" yes "$([ -d "$W/c-067/.git/rebase-merge" ] && echo yes || echo no)"
eq "c-067's conflict is still there" "UU shared.txt" "$(git -C "$W/c-067" status --porcelain --untracked-files=no)"
hasnt "none of them is a CONFLICT" "CONFLICT" "$out"
has "the summary counts them" "lanes=4 rebased=0 skipped=4 conflicts=0 overlaps=0" "$out"
# SPL-8296 R7 r3 W1: the lane's upstream is ahead and its agent starts its own
# conflicting rebase after the tick looked, before the tick's pull: c-068
# leaves it stopped (UU), c-069 stages a resolution. N1: c-070's agent edits
# another tracked file just after the tick's rebase stopped on a real
# conflict. N2: c-071's agent re-saves its own file (added by a later pick)
# after an earlier pick conflicts, so the tick's abort is refused.
for id in c-068 c-069 c-070 c-071; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" shared.txt "$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
commit "$W/c-071" c-071.txt c-071
for id in c-068 c-069; do
  g -C "$W/$id" push -q origin "$id-work:review/$id-work"
  g -C "$T_TMP/peer" fetch -q origin && g -C "$T_TMP/peer" checkout -qb "review/$id-work" "origin/review/$id-work" &&
    commit "$T_TMP/peer" "$id-up.txt" up && g -C "$T_TMP/peer" push -q origin "review/$id-work"
  g -C "$W/$id" branch -q --set-upstream-to="origin/review/$id-work"
done
commit "$T_TMP/seed" shared.txt six && g -C "$T_TMP/seed" push -q origin master
printf '%s own\n%s staged\n%s after base.txt\n%s after c-071.txt\n' "$W/c-068" "$W/c-069" "$W/c-070" "$W/c-071" >"$RACE"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
G=$(command -v git)
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2, \$3 }' "$RACE")"
case " \$* " in
  *" rebase -q --no-autostash --fork-point "*) case "\${w%% *}" in own|staged) \$G -C "\$2" -c user.name=A -c user.email=a@example.com rebase -q origin/master >/dev/null 2>&1 ;; esac ;;
  *" rebase -q --no-autostash origin/master "*) ;;
  *) w="" ;;
esac
[ "\${w%% *}" != staged ] || { \$G -C "\$2" checkout -q --theirs shared.txt && \$G -C "\$2" add shared.txt; }
\$G "\$@"; rc=\$?
[ "\${w%% *}" != after ] || echo agent-edit >>"\$2/\${w#* }"
exit \$rc
EOF
for id in c-068 c-069 c-070 c-071; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
: >"$SENT"
out="$(PATH="$RB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 2400)) bash "$R" 2>&1)"; rc=$?
eq "a tick over agents' own rebases and late edits exits 0" 0 "$rc"
for id in c-068 c-069; do
  has "$id's pull refused over the agent's own rebase is a SKIP" "SKIP $id its own rebase started while the tick ran (rebase onto its upstream refused, nothing written)" "$out"
  eq "$id's own rebase is still there" yes "$([ -d "$W/$id/.git/rebase-merge" ] && echo yes || echo no)"
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
done
eq "c-068's conflict is still there" "UU shared.txt" "$(git -C "$W/c-068" status --porcelain --untracked-files=no)"
eq "c-069's staged resolution is still there" "M  shared.txt" "$(git -C "$W/c-069" status --porcelain --untracked-files=no)"
for id in c-070 c-071; do
  has "$id's stopped rebase over a late edit is a SKIP" "SKIP $id its tree changed while the tick ran (rebase onto origin/master stopped, the change kept, HEAD DETACHED at" "$out"
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
  has "$id's note names the checkout a conflicted index needs" "--to $id --kind note --no-ask --body REBASE-STOPPED:" "$(grep -- "--to $id " "$SENT")"
  has "$id's note says checkout -f" "then 'git checkout -f $id-work'" "$(grep -- "--to $id " "$SENT")"
done
has "c-070's edit is kept" "agent-edit" "$(cat "$W/c-070/base.txt")"
has "c-071's re-saved file keeps the edit" "agent-edit" "$(cat "$W/c-071/c-071.txt")"
hasnt "a refused abort is never reported as aborted" "CONFLICT c-071" "$out"
hasnt "none of them is a CONFLICT" "CONFLICT" "$out"
has "the summary counts them" "lanes=4 rebased=0 skipped=4 conflicts=0 overlaps=0" "$out"
# SPL-8296 R7 r4 W1: the agent's own rebase holds a detached HEAD over a CLEAN
# tree when the tick's step starts: c-101 stopped at `edit`, c-102 at `break`
# (as mid-replay) before the upstream step, c-105 at `edit` before the trunk
# step. W2: after the tick's rebase stopped on a real conflict c-103's agent
# edits and stages another file, c-104's edits the conflicted file. Controls:
# c-106's pick conflicts in one file and merges another clean (aborted, as
# before); N1: c-107's upstream is pulled, then the trunk conflicts. The
# sender exits 5 for c-106, 7 for c-107: both notes count.
for id in c-101 c-102 c-103 c-104 c-105 c-106 c-107; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work"
  case "$id" in c-101|c-102|c-105) commit "$W/$id" "$id.txt" "$id" ;; *) commit "$W/$id" shared.txt "$id" ;; esac
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
echo c-106 >"$W/c-106/c-106.txt" && g -C "$W/c-106" add c-106.txt && g -C "$W/c-106" commit -q --amend --no-edit
for id in c-101 c-102 c-107; do
  g -C "$W/$id" push -q origin "$id-work:review/$id-work"
  g -C "$T_TMP/peer" fetch -q origin && g -C "$T_TMP/peer" checkout -qb "review/$id-work" "origin/review/$id-work" &&
    commit "$T_TMP/peer" "$id-up.txt" up && g -C "$T_TMP/peer" push -q origin "review/$id-work"
  g -C "$W/$id" branch -q --set-upstream-to="origin/review/$id-work"
done
commit "$T_TMP/seed" shared.txt seven && commit "$T_TMP/seed" base.txt seven && g -C "$T_TMP/seed" push -q origin master
printf '%s edit up\n%s break up\n%s edit trunk\n%s staged base.txt\n%s after shared.txt\n' \
  "$W/c-101" "$W/c-102" "$W/c-105" "$W/c-103" "$W/c-104" >"$RACE"
echo 5 >"$T_TMP/send-rc.c-106"; echo 7 >"$T_TMP/send-rc.c-107"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
G=$(command -v git)
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2, \$3 }' "$RACE")"
case " \$* " in
  *" rebase -q --no-autostash --fork-point "*) [ "\${w#* }" = up ] || w="" ;;
  *" rebase -q --no-autostash origin/master "*) [ "\${w#* }" != up ] || w="" ;;
  *) w="" ;;
esac
case "\${w%% *}" in
  edit) GIT_SEQUENCE_EDITOR="sed -i 1s/^pick/edit/" \$G -C "\$2" -c user.name=A -c user.email=a@example.com rebase -qi origin/master >/dev/null 2>&1 ;;
  break) GIT_SEQUENCE_EDITOR="sed -i 1ibreak" \$G -C "\$2" -c user.name=A -c user.email=a@example.com rebase -qi origin/master >/dev/null 2>&1 ;;
esac
\$G "\$@"; rc=\$?
case "\${w%% *}" in
  staged) echo agent-edit >>"\$2/\${w#* }" && \$G -C "\$2" add "\${w#* }" ;;
  after) echo agent-edit >>"\$2/\${w#* }" ;;
esac
exit \$rc
EOF
for id in c-101 c-102 c-103 c-104 c-105 c-106 c-107; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
: >"$SENT"
out="$(PATH="$RB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 3000)) bash "$R" 2>&1)"; rc=$?
eq "a tick over agents' clean rebases and staged late edits exits 0" 0 "$rc"
for id in c-101 c-102; do
  has "$id's upstream step refused over the agent's own rebase is a SKIP" "SKIP $id its own rebase started while the tick ran (rebase onto its upstream refused, nothing written)" "$out"
done
has "c-105's trunk step refused over the agent's own rebase is a SKIP" "SKIP c-105 its own rebase started while the tick ran (rebase onto origin/master refused, nothing written)" "$out"
for id in c-101 c-102 c-105; do
  eq "$id's own rebase is still there" yes "$([ -d "$W/$id/.git/rebase-merge" ] && echo yes || echo no)"
  eq "$id's HEAD stays detached" no "$(git -C "$W/$id" symbolic-ref -q HEAD >/dev/null && echo yes || echo no)"
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
done
eq "c-101's own rebase still stops at edit" edit "$(head -c4 "$W/c-101/.git/rebase-merge/done" 2>/dev/null)"
eq "c-102's own rebase still stops at break" break "$(head -1 "$W/c-102/.git/rebase-merge/done" 2>/dev/null)"
for id in c-103 c-104; do
  has "$id's stopped rebase over a late edit is a SKIP" "SKIP $id its tree changed while the tick ran (rebase onto origin/master stopped, the change kept, HEAD DETACHED at" "$out"
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
done
eq "c-103's staged edit is kept, staged" agent-edit "$(git -C "$W/c-103" show :base.txt | tail -1)"
eq "c-103's edit is in its tree" agent-edit "$(tail -1 "$W/c-103/base.txt")"
eq "c-104's edit of the conflicted file is kept" agent-edit "$(tail -1 "$W/c-104/shared.txt")"
has "a conflict that also merged another file is aborted" "CONFLICT c-106 rebase onto origin/master aborted, HEAD ${h0[c-106]:0:10} (was ${h0[c-106]:0:10})" "$out"
eq "c-106's tree is as it was" "" "$(git -C "$W/c-106" status --porcelain --untracked-files=no)"
p107="$(git -C "$W/c-107" rev-parse c-107-work)"
eq "c-107's upstream was pulled" up "$(git -C "$W/c-107" show HEAD:c-107-up.txt 2>&1)"
has "after the pull the trunk conflict compares with the pulled head" "CONFLICT c-107 rebase onto origin/master aborted, HEAD ${p107:0:10} (was ${p107:0:10})" "$out"
hasnt "and finds no tree difference" "TREE DIFFERS" "$(grep 'c-107' <<<"$out")"
eq "c-107's tree is clean" "" "$(git -C "$W/c-107" status --porcelain --untracked-files=no)"
eq "a note delivered with rc 5 counts" "${h0[c-106]}" "$(cat "$SPOOL_ROOT/c-106/lifetime/rebase-conflict" 2>&1)"
eq "a note delivered with rc 7 counts" "$p107" "$(cat "$SPOOL_ROOT/c-107/lifetime/rebase-conflict" 2>&1)"
has "the summary counts them" "lanes=7 rebased=0 skipped=5 conflicts=2 overlaps=0" "$out"
# SPL-8296 R7 r5: the git stub emulates git 2.39 (no merge-tree --merge-base,
# rc 129) in c-108: W1, its plain conflict is still aborted. W2: after the stop
# c-109's agent makes base.txt executable, c-110's the conflicted file;
# c-111's rewrites gen.txt, which its branch tracks and the trunk now ignores.
# W3: c-112's agent commits during the replay (a post-checkout hook), c-113's
# resolves and commits on the detached HEAD just after the stop.
commit "$T_TMP/seed" gen.txt gen && g -C "$T_TMP/seed" push -q origin master
for id in c-108 c-109 c-110 c-111 c-112 c-113; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" shared.txt "$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
commit "$T_TMP/seed" shared.txt eight && g -C "$T_TMP/seed" rm -q --cached gen.txt && echo gen.txt >"$T_TMP/seed/.gitignore" &&
  g -C "$T_TMP/seed" add .gitignore && g -C "$T_TMP/seed" commit -qm untrack-gen && g -C "$T_TMP/seed" push -q origin master
hook "$W/c-112" 'echo agent >agent.txt && git add agent.txt && git -c user.name=A -c user.email=a@example.com commit -qm agent'
printf '%s chmod base.txt\n%s chmod shared.txt\n%s write gen.txt\n%s commit -\n' \
  "$W/c-109" "$W/c-110" "$W/c-111" "$W/c-113" >"$RACE"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
G=$(command -v git)
[ "\$2" != "$W/c-108" ] || case " \$* " in *" --merge-base"*) echo "error: unknown option \\\`merge-base'" >&2; exit 129 ;; esac
[ "\$1" != version ] || [ -z "\${GIT_SHIM_VERSION:-}" ] || { echo "git version \$GIT_SHIM_VERSION"; exit 0; }
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2, \$3 }' "$RACE")"
case " \$* " in *" rebase -q --no-autostash origin/master "*) ;; *) w="" ;; esac
\$G "\$@"; rc=\$?
case "\${w%% *}" in
  chmod) chmod +x "\$2/\${w#* }" ;;
  write) echo agent-gen >"\$2/\${w#* }" ;;
  commit) \$G -C "\$2" checkout -q --theirs shared.txt && \$G -C "\$2" add shared.txt &&
            \$G -C "\$2" -c user.name=A -c user.email=a@example.com commit -qm agent2 ;;
esac
exit \$rc
EOF
for id in c-108 c-109 c-110 c-111 c-112 c-113; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
: >"$SENT"
out="$(GIT_SHIM_VERSION=2.37.1 PATH="$RB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 3600)) bash "$R" 2>&1)"; rc=$?
eq "a git older than 2.38 runs no tick" 1 "$rc"
has "and says so" "git version 2.37.1 is older than 2.38 (no merge-tree --write-tree): no lane rebased" "$out"
for id in c-108 c-109 c-110 c-111 c-112 c-113; do eq "$id is untouched by it" "${h0[$id]}" "$(git -C "$W/$id" rev-parse HEAD)"; done
out="$(GIT_SHIM_VERSION=2.39.5 PATH="$RB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 3600)) bash "$R" 2>&1)"; rc=$?
eq "a tick on git 2.39 exits 0" 0 "$rc"
has "a conflict on git 2.39 is aborted" "CONFLICT c-108 rebase onto origin/master aborted, HEAD ${h0[c-108]:0:10} (was ${h0[c-108]:0:10})" "$out"
eq "c-108's tree is as it was" "" "$(git -C "$W/c-108" status --porcelain --untracked-files=no)"
eq "c-108 is back on its branch" "refs/heads/c-108-work" "$(git -C "$W/c-108" symbolic-ref -q HEAD)"
eq "c-108's gen.txt is back" gen "$(cat "$W/c-108/gen.txt" 2>&1)"
for id in c-109 c-110 c-111; do
  has "$id's stopped rebase over a late change is a SKIP" "SKIP $id its tree changed while the tick ran (rebase onto origin/master stopped" "$out"
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
done
check "c-109's mode change is kept" test -x "$W/c-109/base.txt"
check "c-110's mode change of the conflicted file is kept" test -x "$W/c-110/shared.txt"
eq "c-111's rewrite of the ignored file is kept" agent-gen "$(cat "$W/c-111/gen.txt" 2>&1)"
for id in c-112 c-113; do
  has "$id's commit on the detached HEAD is left as it is" "SKIP $id HEAD holds a commit made while the tick ran (rebase onto origin/master stopped, left as it is: HEAD DETACHED at" "$out"
  eq "$id's rebase is still there" yes "$([ -d "$W/$id/.git/rebase-merge" ] && echo yes || echo no)"
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
  has "$id's lane is told to keep the commit" "Keep that commit ('git branch <name> $(git -C "$W/$id" rev-parse --short=10 HEAD)')" "$(grep -- "--to $id " "$SENT")"
done
eq "c-112's HEAD is the agent's commit" agent "$(git -C "$W/c-112" log -1 --format=%s 2>&1)"
eq "c-113's HEAD is the agent's commit" agent2 "$(git -C "$W/c-113" log -1 --format=%s 2>&1)"
eq "only c-108 is a CONFLICT" 1 "$(grep -c "^CONFLICT" <<<"$out")"
has "the summary counts them" "lanes=6 rebased=0 skipped=5 conflicts=1 overlaps=0" "$out"
# SPL-8296 R7 r6: N1, c-114's HEAD has no reflog (core.logAllRefUpdates
# false): its plain conflict is left stopped, said to be unchecked. W1: after
# the stop c-115's agent edits the tracked café.txt. W2: c-116's branch tracks
# d/x, the trunk removes d/ and ignores d, and its agent writes a file d. W3:
# c-117's checkout fails on its unwritable sub/ and its agent makes base.txt
# executable; c-118's edits café.txt.
mkdir -p "$T_TMP/seed/d" && commit "$T_TMP/seed" café.txt cafe && commit "$T_TMP/seed" d/x dx && g -C "$T_TMP/seed" push -q origin master
for id in c-114 c-115 c-116 c-117 c-118; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work"
  case "$id" in c-117|c-118) commit "$W/$id" "$id.txt" "$id" ;; *) commit "$W/$id" shared.txt "$id" ;; esac
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$id" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
git -C "$W/c-114" config core.logAllRefUpdates false && rm -f "$W/c-114/.git/logs/HEAD"
commit "$T_TMP/seed" shared.txt nine && commit "$T_TMP/seed" sub/s.txt nine && g -C "$T_TMP/seed" rm -rq d &&
  echo d >>"$T_TMP/seed/.gitignore" && g -C "$T_TMP/seed" add .gitignore && g -C "$T_TMP/seed" commit -qm untrack-d &&
  g -C "$T_TMP/seed" push -q origin master
chmod a-w "$W/c-117/sub" "$W/c-118/sub"
printf '%s append café.txt\n%s write d\n%s chmod base.txt\n%s append café.txt\n' \
  "$W/c-115" "$W/c-116" "$W/c-117" "$W/c-118" >"$RACE"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
G=$(command -v git)
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2, \$3 }' "$RACE")"
case " \$* " in *" rebase -q --no-autostash origin/master "*) ;; *) w="" ;; esac
\$G "\$@"; rc=\$?
case "\${w%% *}" in
  append) echo agent-edit >>"\$2/\${w#* }" ;;
  write) echo agent-d >"\$2/\${w#* }" ;;
  chmod) chmod +x "\$2/\${w#* }" ;;
esac
exit \$rc
EOF
for id in c-114 c-115 c-116 c-117 c-118; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
: >"$SENT"
out="$(PATH="$RB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 4200)) bash "$R" 2>&1)"; rc=$?
eq "a tick over late changes to odd paths exits 0" 0 "$rc"
has "a stop with no reflog is left, said to be unchecked" "SKIP c-114 HEAD could not be checked for a commit made while the tick ran (no reflog of the step) (rebase onto origin/master stopped, left as it is: HEAD DETACHED at" "$out"
has "c-114's note says it could not be checked" "could not be checked for a commit made while it ran" "$(grep -- "--to c-114 " "$SENT")"
hasnt "and never that HEAD holds a commit" "holds a commit made" "$(grep -- "--to c-114 " "$SENT")"
eq "c-114's rebase is still there" yes "$([ -d "$W/c-114/.git/rebase-merge" ] && echo yes || echo no)"
for id in c-115 c-116; do
  has "$id's stopped rebase over a late change is a SKIP" "SKIP $id its tree changed while the tick ran (rebase onto origin/master stopped" "$out"
done
eq "c-115's edit of the non-ASCII name is kept" agent-edit "$(tail -1 "$W/c-115/café.txt" 2>&1)"
eq "c-116's file where the branch has a directory is kept" agent-d "$(cat "$W/c-116/d" 2>&1)"
has "a failed step over a late mode change resets nothing" "PERM c-117 rebase onto origin/master as $(id -un): error: unable to unlink old 'sub/s.txt': Permission denied; HEAD ${h0[c-117]:0:10} (was ${h0[c-117]:0:10}), TREE DIFFERS from before (changed meanwhile, not reset: base.txt)" "$out"
check "c-117's mode change is kept" test -x "$W/c-117/base.txt"
has "a failed step over a late edit of a non-ASCII name resets nothing" "PERM c-118 rebase onto origin/master as $(id -un): error: unable to unlink old 'sub/s.txt': Permission denied; HEAD ${h0[c-118]:0:10} (was ${h0[c-118]:0:10}), TREE DIFFERS from before (changed meanwhile, not reset: café.txt)" "$out"
eq "c-118's edit of the non-ASCII name is kept" agent-edit "$(tail -1 "$W/c-118/café.txt" 2>&1)"
for id in c-114 c-115 c-116 c-117 c-118; do eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"; done
hasnt "none of them is a CONFLICT" "CONFLICT" "$out"
has "the summary counts them" "lanes=5 rebased=0 skipped=3 conflicts=0 overlaps=0" "$out"
has "and the PERM lanes" "perms=2" "$out"
chmod u+w "$W/c-117/sub" "$W/c-118/sub"
eq "a bad cadence is refused" 64 "$(LANE_REBASE_EVERY_MIN=x bash "$R" >/dev/null 2>&1; echo $?)"
eq "a bad argument is refused" 64 "$(bash "$R" --now >/dev/null 2>&1; echo $?)"
t_done
