#!/usr/bin/env bash
# test-lane-rebase-tick.sh — the 5-min lane tick (SPL-8237): a clean lane
#   behind origin/master whose agent is gone is rebased under its own
#   identity, in a throwaway worktree, and moved by `reset --keep`; a lane
#   whose agent is alive is never written (SPL-8296); a lane with uncommitted
#   work or a running pre-push gate is skipped; a conflict leaves the lane's
#   folder untouched and is noted once; a lane behind its own upstream is
#   pulled with --rebase first; another live lane's review branch that
#   changes one of the lane's files is reported as OVERLAP once, a disjoint
#   one never; the minutes between ticks do nothing; --dry-run changes
#   nothing; a change of the agent's, or an ignored file, is never lost; an
#   agent with no pane but a process, or another live id on its folder, or
#   back while the tick ran, counts alive; a failed replay is not run again
#   for the same HEAD and trunk; the throwaway worktree goes on TERM too, a
#   gone tick's are swept, and no other worktree entry is ever pruned.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
TICK="$T_SCRIPTS/lane-rebase-tick.sh"
# The tick reads the whole box's /proc for a process with a lane's id, so the
# registry names every lane <id>.fx, an id no real seat can have (SPL-9808: a
# busy real c-070 made the lane "alive": skipped before its replay, so the
# stub below never made its change). Only c-058, c-066 and c-067, alive by
# their panes, keep the bare id their branches' owners are read by. R is the
# tick itself (exec: its pid, its exit), its lines without the .fx.
R="$T_TMP/tick.sh"
printf '#!/usr/bin/env bash\nexec bash "%s" "$@" > >(exec sed "s/[.]fx//g") 2>&1\n' "$TICK" >"$R"
export XDG_CACHE_HOME="$T_TMP/cache" GIT_CONFIG_GLOBAL="$T_TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch master
SENT="$T_TMP/sent"; : >"$SENT"
cat >"$T_TMP/send.sh" <<EOF
#!/usr/bin/env bash
set -- "\${@//.fx/}"; printf '%s\n' "\$*" >>"$SENT"
[ ! -r "$T_TMP/send-rc.\$4" ] || exit "\$(cat "$T_TMP/send-rc.\$4")"
exit \${SEND_RC:-0}
EOF
chmod +x "$T_TMP/send.sh"
export LANE_REBASE_SEND="$T_TMP/send.sh" LANE_REBASE_FROM=c-001 LANE_REBASE_EVERY_MIN=5
# the tmux panes alive: only c-058's (the others' agents are gone)
export LANE_REBASE_PANES="%058" LANE_REBASE_TMPDIR="$T_TMP/rtmp"
mkdir -p "$LANE_REBASE_TMPDIR"
# SPL-9520: never the box's gate slots, transcripts or tmux panes; no idle
# state is readable here, so a live lane is never written (its own test:
# test-lane-rebase-live.sh)
export LANE_REBASE_GATE_SLOT_DIR="$T_TMP/slots" LANE_REBASE_TRANSCRIPT_HOMES="$T_TMP/no-home" LANE_REBASE_CAPTURE=false
# the fleet lane map: c-093 is not live; id[@box][:issue key], a bare id is
# this box's (SPL-8450): c-094 is live only on box2, c-095's issue is diss
# on the hub, c-096 now holds SPL-7 (its id is reused) and SPL-96 is held by
# c-097@box2, c-098 holds SPL-99 (its old branch's SPL-98 is no live lane's),
# c-058 holds SPL-58, c-089's key is not known; R7 W1: SPL-77 is shared by
# c-061 and c-062@box2, SPL-58 by c-058 and c-064 (Issue-Role: shared); N1:
# c-065 holds SPL-65 (its branch cites SPL-66, no live lane's). The tick
# sorts these rows as it sorts the lane map's (R7 N2), so c-061 is the first
# holder of SPL-77 in both.
export SPOOL_BOX_TAG=box1
export LANE_REBASE_LIVE_IDS="c-050 c-051 c-052 c-053 c-090 c-091 c-092 c-094@box2 c-095:SPL-95 c-096:SPL-7 c-097@box2:SPL-96 c-098:SPL-99 c-058:SPL-58 c-089 c-064:SPL-58 c-061:SPL-77 c-062@box2:SPL-77 c-065:SPL-65"
# the hub's issue status (lane-issue.inc.sh li_hub_read): SPL-95 is diss
cat >"$T_TMP/issue-status.sh" <<'EOF2'
#!/usr/bin/env bash
case "$1" in SPL-95) s=diss ;; *) s=wip ;; esac
printf 'issue-status\t%s\t%s\n' "$1" "$s"
EOF2
chmod +x "$T_TMP/issue-status.sh"
export LI_HUB_STATUS_CMD="$T_TMP/issue-status.sh"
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
for id in c-050 c-051 c-052 c-053 c-058; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work"
done
commit "$W/c-058" a.txt lane58
commit "$W/c-050" a.txt lane50 && printf '1\n2\n3\n4\n5\ny\n' >"$W/c-050/c50.txt" && g -C "$W/c-050" commit -qam c50y
commit "$W/c-051" b.txt lane51 && echo dirty >>"$W/c-051/b.txt"
commit "$W/c-052" shared.txt lane52
commit "$W/c-053" d.txt lane53
# c-053 tracks its own review branch, which holds one commit it lacks
g -C "$W/c-053" push -q origin c-053-work:review/c-053-work
g clone -q "$O" "$T_TMP/peer" && g -C "$T_TMP/peer" checkout -qb review/c-053-work origin/review/c-053-work
commit "$T_TMP/peer" e.txt peer && g -C "$T_TMP/peer" push -q origin review/c-053-work
g -C "$W/c-053" branch -q --set-upstream-to=origin/review/c-053-work
# another live lane's review branch conflicts with c-050 and c-058 in a.txt
# (c-050's agent is gone: no overlap note); a second one is disjoint; a
# third changes c-050's c50.txt in other hunks (merges clean: no overlap); a
# fourth conflicts but its lane is not live
g -C "$T_TMP/peer" checkout -qb review/c-090-x origin/master && commit "$T_TMP/peer" a.txt peer90 &&
  g -C "$T_TMP/peer" push -q origin review/c-090-x
g -C "$T_TMP/peer" checkout -qb wip/c-091-y origin/master && commit "$T_TMP/peer" z.txt peer91 &&
  g -C "$T_TMP/peer" push -q origin wip/c-091-y
g -C "$T_TMP/peer" checkout -qb review/c-092-h origin/master && printf 'x\n2\n3\n4\n5\n6\n' >"$T_TMP/peer/c50.txt" &&
  g -C "$T_TMP/peer" add c50.txt && g -C "$T_TMP/peer" commit -qm c50 && g -C "$T_TMP/peer" push -q origin review/c-092-h
g -C "$T_TMP/peer" checkout -qb review/c-093-old origin/master && commit "$T_TMP/peer" a.txt stale93 &&
  g -C "$T_TMP/peer" push -q origin review/c-093-old
# SPL-8450: six more branches conflict with c-058 in a.txt; each one's owner
# is told by the lane map and the issue key in its commit subjects
peer_branch() {  # BRANCH SUBJECT
  g -C "$T_TMP/peer" checkout -qb "$1" origin/master && printf '%s\n' "$1" >"$T_TMP/peer/a.txt" &&
    g -C "$T_TMP/peer" add a.txt && g -C "$T_TMP/peer" commit -qm "$2" && g -C "$T_TMP/peer" push -q origin "$1"
}
peer_branch review/c-094-z "a.txt on box2"
peer_branch review/c-095-d "fix(orc, SPL-95): a.txt of a diss issue"
peer_branch review/c-096-old "feat(orc, SPL-96): a.txt, taken over"
peer_branch review/c-098-old "fix(orc, SPL-98): a.txt of an ended lane"
peer_branch review/c-099-t "feat(orc, SPL-58): a.txt, c-058 takes it over"
peer_branch review/c-089-k "fix(orc, SPL-89): a.txt of a lane whose key the map lacks"
peer_branch review/c-062-s "fix(orc, SPL-77): a.txt of a shared key, the 2nd holder's"
peer_branch review/c-063-a "fix(orc, SPL-77): a.txt of a shared key, no holder of its id"
peer_branch review/c-064-s "feat(orc, SPL-58): a.txt of the key c-064 shares with c-058"
peer_branch review/c-065-n "fix(orc, SPL-66): a.txt of c-065's second issue"
# trunk moves on: c-052's shared.txt now conflicts
commit "$T_TMP/seed" shared.txt two && commit "$T_TMP/seed" c.txt trunk && g -C "$T_TMP/seed" push -q origin master
for id in c-050 c-051 c-052 c-053 c-058; do
  x="$id.fx"; [ "$id" != c-058 ] || x="$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$x" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
# c-053 waits on the first tick in its pre-push gate (pid of this shell)
st="$(cat /proc/$$/stat)"; st="${st##*) }"; st="$(awk '{ print $20 }' <<<"$st")"
mkdir -p "$XDG_CACHE_HOME/csi-spl"
pf="$XDG_CACHE_HOME/csi-spl/pre-push.$(printf '%s' "$W/c-053" | sha1sum | cut -c1-12).pid"
echo "$$ $st" >"$pf"
h58="$(git -C "$W/c-058" rev-parse HEAD)"
h50="$(git -C "$W/c-050" rev-parse HEAD)"; h52="$(git -C "$W/c-052" rev-parse HEAD)"; h53="$(git -C "$W/c-053" rev-parse HEAD)"
t0="$(date +%s)"
# the dry run fetches nothing: the lanes' own FETCH brought the refs
for id in c-050 c-051 c-052 c-053 c-058; do git -C "$W/$id" fetch -q --all; done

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
has "a conflict is reported, the folder untouched" "CONFLICT c-052 rebase onto origin/master aborted in a throwaway worktree, HEAD ${h52:0:10} untouched" "$out"
eq "the conflicted branch is unchanged" "$h52" "$(git -C "$W/c-052" rev-parse HEAD)"
eq "the conflicted folder is clean" "" "$(git -C "$W/c-052" status --porcelain)"
check "no rebase is left in progress" test ! -d "$(git -C "$W/c-052" rev-parse --absolute-git-dir)/rebase-merge"
eq "no throwaway worktree is left registered" 1 "$(git -C "$W/c-052" worktree list | grep -c .)"
eq "no throwaway folder is left" "" "$(ls -A "$LANE_REBASE_TMPDIR")"
has "the conflict is noted to the lane" "--to c-052 --kind note --no-ask --body REBASE-CONFLICT" "$(cat "$SENT")"
has "the note says abort + BLOCKED, never resolve alone (owner msg 4fd9909e)" "Stop, do not resolve it: post BLOCKED BY rebase conflict with origin/master IN <your topic>, BECAUSE <files> and send the same line to the orchestrator" "$(cat "$SENT")"
has "a running pre-push gate is skipped" "SKIP c-053 its check runs (pre-push pid $$)" "$out"
eq "the gated lane is untouched" "$h53" "$(git -C "$W/c-053" rev-parse HEAD)"
has "a live lane whose idle state is unreadable is never rebased (SPL-9520)" "SKIP c-058 its agent is alive and its folder may not be written now: its idle state is unreadable (no transcript, no pane text)" "$out"
has "and it is reported behind, with why" "BEHIND c-058 c-058-work behind=2 why=unsafe: its agent is alive and its folder may not be written now: its idle state is unreadable" "$out"
eq "the live lane's HEAD is untouched" "$h58" "$(git -C "$W/c-058" rev-parse HEAD)"
eq "the live lane got no throwaway worktree" 1 "$(git -C "$W/c-058" worktree list | grep -c .)"
has "a shared file on another lane's branch is an OVERLAP, its owner with its box" "c-058 OVERLAP review/c-090-x c-090@box1 a.txt" "$out"
has "a branch whose id is live only on another box names that box (SPL-8450)" "c-058 OVERLAP review/c-094-z c-094@box2 a.txt" "$out"
hasnt "never this box's lane of that id" "c-094@box1" "$out"
hasnt "a branch whose issue is diss is not reported (SPL-8450)" "review/c-095-d" "$out"
has "a branch whose id is not its issue's lane names the issue's lane (SPL-8450)" "c-058 OVERLAP review/c-096-old c-097@box2 a.txt" "$out"
hasnt "never the lane that now holds the reused id" "c-096@box1" "$out"
hasnt "a branch whose issue no live lane holds is not reported (SPL-8450)" "OVERLAP review/c-098-old" "$out"
has "but said in the log, its id's lane holding another key (R7 N1)" "c-058 OWNER? review/c-098-old a.txt: its key SPL-98 is held by no live lane; c-098 is c-098@box1 on SPL-99 (a reused id or a second issue: no guess)" "$out"
has "a live owner's branch of a second issue is said, not dropped (R7 N1)" "c-058 OWNER? review/c-065-n a.txt: its key SPL-66 is held by no live lane; c-065 is c-065@box1 on SPL-65" "$out"
hasnt "a branch of the lane's own issue is not reported (SPL-8450)" "OVERLAP review/c-099-t" "$out"
has "a shared key names the holder of the branch's id, not the first (R7 W1a)" "c-058 OVERLAP review/c-062-s c-062@box2 a.txt" "$out"
hasnt "never the first holder in sort order" "OVERLAP review/c-062-s c-061@box1" "$out"
has "the ticked lane sharing the key still gets the branch's lane (R7 W1b)" "c-058 OVERLAP review/c-064-s c-064@box1 a.txt" "$out"
has "a shared key with no holder of the branch's id is said, not guessed (R7 W1)" "c-058 OWNER? review/c-063-a a.txt: its key SPL-77 is held by c-061@box1,c-062@box2, not one of them c-063 (no guess)" "$out"
hasnt "and not sent" "OVERLAP review/c-063-a" "$out"
has "the lane's own key shared, a 3rd id's branch is said, not guessed" "c-058 OWNER? review/c-099-t a.txt: its key SPL-58 is held by c-058@box1,c-064@box1, not one of them c-099 (no guess)" "$out"
hasnt "an OWNER? line is the log's, not the note's" "OWNER?" "$(cat "$SENT")"
has "a keyed branch of a live id whose key the map lacks names that lane" "c-058 OVERLAP review/c-089-k c-089@box1 a.txt" "$out"
has "the note names the owner with its box" "c-094@box2 a.txt" "$(cat "$SENT")"
hasnt "a lane whose agent is gone gets no overlap" "c-050 OVERLAP" "$out"
hasnt "a disjoint branch is not reported" "wip/c-091-y" "$out"
hasnt "a shared file that merges clean is not reported" "review/c-092-h" "$out"
hasnt "a branch of a lane that is not live is not reported" "review/c-093-old" "$out"
hasnt "a lane's own branch is not reported" "OVERLAP review/c-053-work" "$out"
has "the overlap is noted to the lane" "--to c-058 --kind note --no-ask --body Other lanes' in-flight branches" "$(cat "$SENT")"
has "the summary line" "lanes=5 rebased=1 skipped=3 conflicts=1 overlaps=6 median_behind=2 max_behind=2 perms=0 live_rebased=0" "$out"
hasnt "a lane with no pre-push pidfile prints no shell error" "No such file" "$out"

eq "a minute later the tick does nothing" "" "$(LANE_REBASE_NOW=$((t0 + 60)) bash "$R" 2>&1)"

rm -f "$pf"; : >"$SENT"
out="$(LANE_REBASE_NOW=$((t0 + 300)) bash "$R" 2>&1)"; rc=$?
eq "the next tick exits 0" 0 "$rc"
has "a lane behind its own upstream is pulled, then rebased" "REBASED c-053 ${h53:0:10}.." "$out"
eq "c-053 holds its upstream's commit" peer "$(git -C "$W/c-053" show HEAD:e.txt 2>&1)"
check "c-053 holds origin/master" git -C "$W/c-053" merge-base --is-ancestor origin/master HEAD
eq "c-053 made no merge commit" 0 "$(git -C "$W/c-053" rev-list --merges --count HEAD)"
has "the same conflict is reported again, not replayed (R7 r8 N1)" "CONFLICT c-052 rebase onto origin/master aborted in a throwaway worktree, HEAD ${h52:0:10} untouched (remembered: this HEAD failed on this trunk before, not replayed)" "$out"
hasnt "but noted only once per HEAD" "c-052" "$(cat "$SENT")"
hasnt "an unchanged overlapping branch is not reported again" "OVERLAP review/c-090-x" "$out"
out="$(LANE_REBASE_PANES="" LANE_REBASE_NOW=$((t0 + 600)) bash "$R" 2>&1)"
has "every lane counts alive when tmux lists no pane" "SKIP c-052 its agent is alive" "$out"
has "so nothing is rebased" "rebased=0 skipped=3 conflicts=0" "$out"

# SPL-8296: the cron user is not the worktree owner. Stubs on PATH: stat names
# the owner from $T_TMP/owners, sudo logs "-u <user>" and runs the command (it
# refuses no-sudo-user like `sudo -n` without a rule) as that user (STUB_USER;
# a folder its mktemp makes is that user's in the owners file), git refuses to
# enter such a throwaway folder as any other user (mktemp -d makes it 0700:
# R7 r8 W1), getent gives each fake owner a home under $T_TMP.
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
export STUB_USER="\$3"; shift 3
[ "\$1" = mktemp ] || exec "\$@"
t="\$("\$@")" || exit
printf '%s %s\n' "\$t" "\$STUB_USER" >>"$OWN"; echo "\$t"
EOF
cat >"$B/git" <<EOF
#!/usr/bin/env bash
if [ "\$1" = -C ]; then
  while read -r d u; do
    case "\$2/" in "\$d"/*) [ "\$u" = "\${STUB_USER:-\$(id -un)}" ] || { echo "fatal: cannot change to '\$2': Permission denied" >&2; exit 128; } ;; esac
  done < <(grep '/lane-rebase\.' "$OWN")
fi
exec $(command -v git) "\$@"
EOF
cat >"$B/getent" <<EOF
#!/usr/bin/env bash
[ "\$1" = passwd ] && [ "\$2" != "\$(id -un)" ] && { echo "\$2:x:1:1::$T_TMP/home-\$2:/bin/sh"; exit 0; }
exec $(command -v getent) "\$@"
EOF
chmod +x "$B/stat" "$B/sudo" "$B/getent" "$B/git"
commit "$T_TMP/seed" top.txt one && mkdir -p "$T_TMP/seed/sub" && commit "$T_TMP/seed" sub/s.txt one && g -C "$T_TMP/seed" push -q origin master
for id in c-054 c-055 c-056 c-057; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
  x="$id.fx"; [ "$id" != c-058 ] || x="$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$x" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
commit "$T_TMP/seed" top.txt two && commit "$T_TMP/seed" sub/s.txt two && g -C "$T_TMP/seed" push -q origin master
# c-054 and c-057 belong to lane-owner, c-055 to a user the tick may not sudo
# to, c-056 to the tick's own user with a directory it cannot write
printf '%s lane-owner\n%s no-sudo-user\n%s lane-owner\n' "$W/c-054" "$W/c-055" "$W/c-057" >>"$OWN"
chmod a-w "$W/c-056/sub"
# c-057's owner runs its pre-push gate: the pidfile is under the OWNER's cache
mkdir -p "$T_TMP/home-lane-owner/.cache/csi-spl"
echo "$$ $st" >"$T_TMP/home-lane-owner/.cache/csi-spl/pre-push.$(printf '%s' "$W/c-057" | sha1sum | cut -c1-12).pid"
declare -A h0 s0
for id in c-054 c-055 c-056 c-057; do
  git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; s0[$id]="$(git -C "$W/$id" status --porcelain)"
done
: >"$SENT"
out="$(SPOOL_AGENT_USER=lane-agent PATH="$B:$PATH" LANE_REBASE_NOW=$((t0 + 900)) bash "$R" 2>&1)"; rc=$?
eq "a tick over other owners' lanes exits 0" 0 "$rc"
has "another owner's clean lane is rebased" "REBASED c-054 ${h0[c-054]:0:10}.." "$out"
check "c-054 now holds origin/master" git -C "$W/c-054" merge-base --is-ancestor origin/master HEAD
has "its throwaway worktree was added as its owner" "lane-owner env LC_ALL=C git -C $W/c-054 -c core.hooksPath=/dev/null worktree add -q --detach $LANE_REBASE_TMPDIR/lane-rebase." "$(cat "$SUDOLOG")"
has "its rebase ran there as its owner, in the C locale" "lane-owner env LC_ALL=C GIT_EDITOR=true GIT_TERMINAL_PROMPT=0 git -C $LANE_REBASE_TMPDIR/lane-rebase." "$(cat "$SUDOLOG")"
has "under the lane's identity, hooks off" "-c core.hooksPath=/dev/null -c user.name=FirstName LastName -c user.email=dev@example.com rebase -q --no-autostash origin/master" "$(cat "$SUDOLOG")"
has "its move ran as its owner, by reset --keep" "lane-owner env LC_ALL=C GIT_REFLOG_ACTION=lane-rebase-tick-" "$(grep -- "-C $W/c-054 -c core.logAllRefUpdates=always -c core.hooksPath=/dev/null reset -q --keep" "$SUDOLOG")"
has "its fetch ran as its owner" "lane-owner env GIT_TERMINAL_PROMPT=0 git -C $W/c-054 fetch" "$(cat "$SUDOLOG")"
has "the rebased commit was read as its owner (R7 r8 W1)" "lane-owner env LC_ALL=C GIT_EDITOR=true GIT_TERMINAL_PROMPT=0 git -C $LANE_REBASE_TMPDIR/lane-rebase." "$(grep -- " rev-parse --verify -q HEAD" "$SUDOLOG")"
has "its owner's processes were read as its owner (R7 r8 W2)" "lane-owner bash -c procs_of" "$(cat "$SUDOLOG")"
hasnt "the tick's own lanes run git without sudo" "$W/c-056 " "$(grep -v ' procs_of ' "$SUDOLOG")"
# (a sudo log entry is many lines: the function, then its arguments; the
# tick's own lane is sudo'd only to the agent user)
has "the box's agent user's processes are read too (R7 r9 N1)" "lane-agent bash -c procs_of" "$(cat "$SUDOLOG")"
has "for the tick's own lanes too" "echo ok _ $W/c-056 c-056.fx " "$(cat "$SUDOLOG")"
has "a refused sudo reads PERM: its owner's processes are unknown" "PERM c-055 its processes could not be read as no-sudo-user: sudo: a password is required (its agent may be alive: not rebased, nothing written)" "$out"
has "a directory the owner may not write reads PERM, before any write" "PERM c-056 move to the rebased commit as $(id -un): $W/c-056/sub is not writable (not moved, nothing written)" "$out"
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
# SPL-8296 r8 (the holder's ruling): no change of the agent's is ever lost in
# a lane whose agent is gone. A git stub plays the agent of each lane named
# in $RACE at one moment: "add" just before the tick's throwaway worktree is
# added (after the tick looked: its move must see the change), "move" just
# before its `reset --keep` (git itself must refuse, or the change survive).
# c-070 stages a mode change only, c-071 deletes d/x and writes a file d
# (the trunk removes d/), c-072 replaces d/ by a symlink (the trunk changes
# d/x), all at "add"; c-073 commits at "move" (the commit stays on the
# branch); c-074 edits a file the trunk changes at "move" (git refuses the
# move). Not covered: a staged-only change or a symlink over a directory made
# in the instant between the last check and `reset --keep` (git's own
# checkout drops them; the tick writes no lane whose agent is alive). c-075
# and c-076 are plain lanes. Dirty before the tick:
# c-077 staged only, c-078 a file over a removed d/, c-079 d/ a symlink.
# Ignored files in the way: c-080 gen.txt (the trunk adds it), c-081 a file
# p (the trunk adds p/q), c-082 a directory cache/ (the trunk adds a file
# cache), c-083 ':x' (the trunk adds it; N1). Controls: c-084 a plain lane,
# its HEAD with no reflog (core.logAllRefUpdates false) is rebased; c-085
# an ignored file the trunk does not touch is no obstacle.
RACE="$T_TMP/race"; RB="$T_TMP/racebin"; mkdir -p "$RB"; : >"$RACE"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
G=$(command -v git)
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2, \$3, \$4 }' "$RACE")"
at="\${w%% *}"; w="\${w#* }"; act="\${w%% *}"; arg="\${w#* }"
case " \$* " in
  *" worktree add "*) [ "\$at" = add ] || act="" ;;
  *" reset -q --keep "*) [ "\$at" = move ] || act="" ;;
  *) act="" ;;
esac
if [ -n "\$act" ] && [ ! -e "\$2/.git/race-done" ]; then
  touch "\$2/.git/race-done"
  case "\$act" in
    stagemode) \$G -C "\$2" update-index --chmod=+x "\$arg" ;;
    fileoverdir) rm -rf "\$2/\$arg" && echo agent-file >"\$2/\$arg" ;;
    symlinkdir) mv "\$2/\$arg" "\$2/\$arg.real" && ln -s "\$arg.real" "\$2/\$arg" ;;
    append) echo agent-edit >>"\$2/\$arg" ;;
    commit) echo agent-commit >"\$2/\$arg" && \$G -C "\$2" add "\$arg" &&
      \$G -C "\$2" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -qm agent ;;
    unhold) rm -f "\$arg" ;;
    restore) printf '%s\tclaude\t%s\t%s\t20261217T100000Z\n' "\$arg" %058 "\$2" >>"$SPOOL_ROOT/registry.tsv" ;;
  esac
fi
# the replay onto the trunk hangs once, while $T_TMP/hang is there (R7 r8 W5)
case "\$2 \$*" in "$T_TMP/rtmp/"*" rebase -q --no-autostash origin/master"*)
  [ ! -e "$T_TMP/hang" ] || { rm -f "$T_TMP/hang"; touch "$T_TMP/hanging"; exec sleep 30; } ;;
esac
exec \$G "\$@"
EOF
chmod +x "$RB/git"
mkdir -p "$T_TMP/seed/d" && commit "$T_TMP/seed" d/x dx && commit "$T_TMP/seed" e.txt base && g -C "$T_TMP/seed" push -q origin master
L3="c-070 c-071 c-072 c-073 c-074 c-075 c-076 c-077 c-078 c-079 c-080 c-081 c-082 c-083 c-084 c-085 c-086 c-087 c-088 c-094"
for id in $L3; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
  x="$id.fx"; [ "$id" != c-058 ] || x="$id"
  printf '%s\tclaude\t%%%s\t%s\t20261216T100000Z\n' "$x" "${id#c-}" "$W/$id"
done >"$SPOOL_ROOT/registry.tsv"
# R7 r8 W2: c-086's agent has no pane but runs in a folder under its folder,
# c-087's runs elsewhere with its id; c-089, live in tmux, shares c-088's
# folder; c-075's id runs under another spool root (a control). W3: c-094's
# agent is restored while the tick replays it (a registry row, a live pane).
printf 'c-089.fx\tclaude\t%%058\t%s\t20261217T100000Z\n' "$W/c-088" >>"$SPOOL_ROOT/registry.tsv"
(cd "$W/c-086/d" && exec sleep 300) & P1=$!
SPOOL_AGENT_ID=c-087.fx SPOOL_ROOT="$SPOOL_ROOT" sleep 300 & P2=$!
SPOOL_AGENT_ID=c-075.fx SPOOL_ROOT="$T_TMP/other-root" sleep 300 & P3=$!
# R7 r8 W4: another worktree of c-076's repository the tick cannot see
g -C "$W/c-076" worktree add -q --detach "$T_TMP/hidden/wt" && mv "$T_TMP/hidden" "$T_TMP/hidden.away"
printf 'gen.txt\np\ncache/\n:x\nkeep.log\n' >"$T_TMP/excl"
for id in c-080 c-081 c-082 c-083 c-085; do cp "$T_TMP/excl" "$W/$id/.git/info/exclude"; done
echo mine >"$W/c-080/gen.txt"; echo mine >"$W/c-081/p"; mkdir -p "$W/c-082/cache" && echo mine >"$W/c-082/cache/f"
echo mine >"$W/c-083/:x"; echo mine >"$W/c-085/keep.log"
git -C "$W/c-084" config core.logAllRefUpdates false && rm -f "$W/c-084/.git/logs/HEAD"
# the trunk changes d/x and e.txt, adds gen.txt, p/q, cache and :x
echo dx2 >"$T_TMP/seed/d/x" && commit "$T_TMP/seed" e.txt two && g -C "$T_TMP/seed" add d/x && g -C "$T_TMP/seed" commit -qm dx2
mkdir -p "$T_TMP/seed/p" && commit "$T_TMP/seed" gen.txt trunk && commit "$T_TMP/seed" p/q trunk && commit "$T_TMP/seed" cache trunk &&
  echo trunk >"$T_TMP/seed/:x" && g -C "$T_TMP/seed" add -- ':(literal):x' && g -C "$T_TMP/seed" commit -qm colon-x &&
  g -C "$T_TMP/seed" push -q origin master
git -C "$W/c-077" update-index --chmod=+x base.txt
rm -rf "$W/c-078/d" && echo agent-file >"$W/c-078/d"
mv "$W/c-079/d" "$W/c-079/d.real" && ln -s d.real "$W/c-079/d"
printf '%s add stagemode base.txt\n%s add fileoverdir d\n%s add symlinkdir d\n%s move commit agent.txt\n%s move append e.txt\n%s add restore c-094.fx\n' \
  "$W/c-070" "$W/c-071" "$W/c-072" "$W/c-073" "$W/c-074" "$W/c-094" >"$RACE"
for id in $L3; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
: >"$SENT"
out="$(PATH="$RB:$PATH" LANE_REBASE_NOW=$((t0 + 1200)) bash "$R" 2>&1)"; rc=$?
eq "a tick over lanes changed meanwhile exits 0" 0 "$rc"
kill "$P1" "$P2" "$P3" 2>/dev/null; wait "$P1" "$P2" "$P3" 2>/dev/null
for id in c-086 c-087 c-088 c-089; do
  has "$id with no live pane of its own but a live agent is not rebased" "SKIP $id its agent is alive" "$out"
done
eq "c-086, c-087 and c-088 are where they were" "${h0[c-086]} ${h0[c-087]} ${h0[c-088]}" \
  "$(git -C "$W/c-086" rev-parse HEAD) $(git -C "$W/c-087" rev-parse HEAD) $(git -C "$W/c-088" rev-parse HEAD)"
has "an agent back while the tick ran stops the move" "SKIP c-094 its agent is alive again (not moved, nothing written)" "$out"
eq "c-094 is where it was" "${h0[c-094]}" "$(git -C "$W/c-094" rev-parse HEAD)"
check "another worktree's entry is never pruned" test -f "$W/c-076/.git/worktrees/wt/gitdir"
for id in c-070 c-071 c-072; do
  has "$id changed during the replay is not moved" "SKIP $id its folder changed while the tick ran (not moved, nothing written)" "$out"
done
eq "c-070's staged-only mode change is kept" 100755 "$(git -C "$W/c-070" ls-files -s base.txt | cut -d' ' -f1)"
eq "c-071's file over its removed d/ is kept" agent-file "$(cat "$W/c-071/d" 2>&1)"
check "c-072's symlink over d/ is kept" test -L "$W/c-072/d"
eq "c-072's moved directory is kept" dx "$(cat "$W/c-072/d.real/x" 2>&1)"
has "a commit made just before the move stays on the branch" "SKIP c-073 a commit made while the tick ran is kept (moved back to" "$out"
eq "c-073's branch holds the agent's commit" agent "$(git -C "$W/c-073" log -1 --format=%s c-073-work)"
eq "c-073's HEAD is on its branch" refs/heads/c-073-work "$(git -C "$W/c-073" symbolic-ref HEAD)"
eq "c-073's tree holds the commit, clean" "agent-commit|" "$(cat "$W/c-073/agent.txt")|$(git -C "$W/c-073" status --porcelain)"
eq "c-073's tree is its commit's, not the trunk's" dx "$(cat "$W/c-073/d/x")"
has "an edit just before the move: git refuses it" "SKIP c-074 its folder changed while the tick ran (git refused the move, nothing written)" "$out"
eq "c-074's edit is kept" agent-edit "$(tail -1 "$W/c-074/e.txt")"
for id in c-075 c-076; do has "plain lane $id is rebased" "REBASED $id ${h0[$id]:0:10}.." "$out"; done
for id in c-077 c-078 c-079; do has "$id dirty before the tick is skipped" "SKIP $id uncommitted changes" "$out"; done
eq "c-077's staged-only mode change is kept" 100755 "$(git -C "$W/c-077" ls-files -s base.txt | cut -d' ' -f1)"
eq "c-078's file over its removed d/ is kept" agent-file "$(cat "$W/c-078/d" 2>&1)"
check "c-079's symlink over d/ is kept" test -L "$W/c-079/d"
has "an ignored file where the trunk adds one is in the way" "SKIP c-080 an ignored file is in the way at gen.txt (not moved, nothing written)" "$out"
has "an ignored file where the trunk adds a directory is in the way" "SKIP c-081 an ignored file is in the way at p (not moved, nothing written)" "$out"
has "an ignored directory where the trunk adds a file is in the way" "SKIP c-082 an ignored file is in the way at cache (not moved, nothing written)" "$out"
has "a name that starts with ':' is read literally" "SKIP c-083 an ignored file is in the way at :x (not moved, nothing written)" "$out"
for x in c-080/gen.txt c-081/p c-082/cache/f c-083/:x; do eq "$x is kept" mine "$(cat "$W/$x" 2>&1)"; done
has "a HEAD with no reflog is still moved" "REBASED c-084 ${h0[c-084]:0:10}.." "$out"
has "an ignored file the trunk does not touch is no obstacle" "REBASED c-085 ${h0[c-085]:0:10}.." "$out"
eq "c-085's ignored file is kept" mine "$(cat "$W/c-085/keep.log")"
for id in c-084 c-085 c-075 c-076; do check "$id holds origin/master" git -C "$W/$id" merge-base --is-ancestor origin/master HEAD; done
for id in c-070 c-071 c-072 c-074 c-077 c-078 c-079 c-080 c-081 c-082 c-083; do
  eq "$id's branch is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse "$id-work")"
done
eq "no throwaway worktree is left in any lane" "" "$(for id in $L3; do git -C "$W/$id" worktree list | sed 1d; done | grep -v "$T_TMP/hidden/wt")"
eq "no throwaway folder is left" "" "$(ls -A "$LANE_REBASE_TMPDIR")"
hasnt "none of them is a CONFLICT" "CONFLICT" "$out"
hasnt "and none sends a note" "REBASE-" "$(cat "$SENT")"
has "the summary counts them" "lanes=21 rebased=4 skipped=17 conflicts=0 overlaps=0" "$out"
out="$(PATH="$RB:$PATH" LANE_REBASE_NOW=$((t0 + 1500)) bash "$R" 2>&1)"
has "an ignored file in the way is not replayed again (R7 r8 N1)" "SKIP c-080 an ignored file is in the way at gen.txt (not moved, nothing written) (remembered:" "$out"
commit "$T_TMP/seed" f.txt trunk && g -C "$T_TMP/seed" push -q origin master && git -C "$W/c-080" fetch -q --all
out="$(PATH="$RB:$PATH" LANE_REBASE_NOW=$((t0 + 1800)) bash "$R" 2>&1)"
eq "once the trunk moved it is replayed again" "SKIP c-080 an ignored file is in the way at gen.txt (not moved, nothing written)" "$(grep '^SKIP c-080' <<<"$out")"

# R7 r8 W5: TERM mid-replay leaves no throwaway worktree; a gone tick's
# leftovers (its pid in the folder's name) are swept by the next tick
g clone -q "$O" "$W/c-095" && g -C "$W/c-095" checkout -qb c-095-work && commit "$W/c-095" c-095.txt c-095
printf 'c-095.fx\tclaude\t%%95\t%s\t20261216T100000Z\n' "$W/c-095" >"$SPOOL_ROOT/registry.tsv"
commit "$T_TMP/seed" f.txt two && g -C "$T_TMP/seed" push -q origin master && git -C "$W/c-095" fetch -q --all
h95="$(git -C "$W/c-095" rev-parse HEAD)"
: >"$T_TMP/hang"; rm -f "$T_TMP/hanging"
PATH="$RB:$PATH" LANE_REBASE_NOW=$((t0 + 2100)) setsid bash "$R" >"$T_TMP/killed.out" 2>&1 & kp=$!
for _ in $(seq 100); do [ ! -e "$T_TMP/hanging" ] || break; sleep 0.1; done
check "the replay hung" test -e "$T_TMP/hanging"
kill -TERM -- -"$kp" 2>/dev/null; wait "$kp"; rc=$?
eq "TERM ends the tick" 143 "$rc"
eq "TERM leaves no throwaway folder" "" "$(ls -A "$LANE_REBASE_TMPDIR")"
eq "nor a throwaway worktree entry" "" "$(git -C "$W/c-095" worktree list | sed 1d)"
eq "c-095 is where it was" "$h95" "$(git -C "$W/c-095" rev-parse HEAD)"
bash -c 'exit 0' & dp=$!; wait "$dp"
g -C "$W/c-095" worktree add -q --detach "$LANE_REBASE_TMPDIR/lane-rebase.$dp.abcdefghij/wt"
out="$(PATH="$RB:$PATH" LANE_REBASE_NOW=$((t0 + 2400)) bash "$R" 2>&1)"
has "the next tick rebases the lane" "REBASED c-095 ${h95:0:10}.." "$out"
eq "and swept the gone tick's folder" "" "$(ls -A "$LANE_REBASE_TMPDIR")"
eq "and its worktree entry" "" "$(git -C "$W/c-095" worktree list | sed 1d)"
# R7 r9 N1: the box's agent user's processes cannot be read: never moved
commit "$T_TMP/seed" f.txt three && g -C "$T_TMP/seed" push -q origin master && git -C "$W/c-095" fetch -q --all
h95="$(git -C "$W/c-095" rev-parse HEAD)"
out="$(SPOOL_AGENT_USER=no-sudo-user PATH="$B:$PATH" LANE_REBASE_NOW=$((t0 + 2700)) bash "$R" 2>&1)"
has "an agent user whose processes cannot be read reads PERM" "PERM c-095 its processes could not be read as no-sudo-user: sudo: a password is required (its agent may be alive: not rebased, nothing written)" "$out"
eq "and the lane is where it was" "$h95" "$(git -C "$W/c-095" rev-parse HEAD)"
# SPL-8475 (R7 r10 c-316 N1/N2, c-320 N1/N2): a PERM of the agent's last
# read, right before the move, is not a failed replay: not remembered, the
# next tick replays. Decided on move_lane's rc, not its text: both alive()
# PERMs (the agent user's processes, the folder's owner) are covered. Stubs:
# sudo refuses flaky-user from its 2nd call (the 1st is the lane's first
# read); git arms find when the move's unwritable check runs, find arms stat,
# stat then fails once on c-095 (alive()'s read of the owner).
FB="$T_TMP/flakybin"; mkdir -p "$FB"
cat >"$FB/sudo" <<EOF
#!/usr/bin/env bash
if [ "\$3" = flaky-user ]; then
  echo x >>"$T_TMP/flaky.n"
  [ "\$(wc -l <"$T_TMP/flaky.n")" -lt 2 ] || { echo "sudo: a password is required" >&2; exit 1; }
fi
exec "$B/sudo" "\$@"
EOF
cat >"$FB/git" <<EOF
#!/usr/bin/env bash
case " \$* " in *" -C $W/c-095 diff --no-renames --name-only "*) [ ! -e "$T_TMP/arm" ] || { rm -f "$T_TMP/arm"; touch "$T_TMP/arm-find"; } ;; esac
exec $(command -v git) "\$@"
EOF
cat >"$FB/find" <<EOF
#!/usr/bin/env bash
[ "\$1" != /proc ] || [ ! -e "$T_TMP/arm-find" ] || { rm -f "$T_TMP/arm-find"; touch "$T_TMP/arm-stat"; }
exec $(command -v find) "\$@"
EOF
cat >"$FB/stat" <<EOF
#!/usr/bin/env bash
[ "\$*" != "-c %U $W/c-095" ] || [ ! -e "$T_TMP/arm-stat" ] || { rm -f "$T_TMP/arm-stat"; exit 1; }
exec $(command -v stat) "\$@"
EOF
chmod +x "$FB/sudo" "$FB/git" "$FB/find" "$FB/stat"
: >"$T_TMP/flaky.n"
out="$(SPOOL_AGENT_USER=flaky-user PATH="$FB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 3000)) bash "$R" 2>&1)"
has "a PERM of the processes read right before the move" "PERM c-095 its processes could not be read as flaky-user: sudo: a password is required (its agent may be alive: not moved, nothing written)" "$out"
has "counts as a PERM" "rebased=0 skipped=0 conflicts=0 overlaps=0 median_behind=1 max_behind=1 perms=1" "$out"
eq "the lane is where it was" "$h95" "$(git -C "$W/c-095" rev-parse HEAD)"
out="$(PATH="$B:$PATH" LANE_REBASE_NOW=$((t0 + 3300)) bash "$R" 2>&1)"
hasnt "it is not remembered (SPL-8475)" "remembered" "$out"
has "the next tick replays and moves it" "REBASED c-095 ${h95:0:10}.." "$out"
commit "$T_TMP/seed" f.txt four && g -C "$T_TMP/seed" push -q origin master && git -C "$W/c-095" fetch -q --all
h95="$(git -C "$W/c-095" rev-parse HEAD)"
touch "$T_TMP/arm"
out="$(PATH="$FB:$B:$PATH" LANE_REBASE_NOW=$((t0 + 3600)) bash "$R" 2>&1)"
has "the folder's owner unknown right before the move reads PERM" "PERM c-095 its folder's owner is unknown (its agent may be alive: not moved, nothing written)" "$out"
eq "the stubs fired, in order" "" "$(compgen -G "$T_TMP/arm*")"
eq "the lane is where it was, again" "$h95" "$(git -C "$W/c-095" rev-parse HEAD)"
out="$(PATH="$B:$PATH" LANE_REBASE_NOW=$((t0 + 3900)) bash "$R" 2>&1)"
hasnt "nor is that PERM remembered (rc, not text: R7 r10 N2)" "remembered" "$out"
has "the next tick moves it" "REBASED c-095 ${h95:0:10}.." "$out"
# SPL-9808: a process with the lane's id under another spool root that ends
# right after the id search has no environment left to say so: it is not the
# lane's agent. The grep stub starts one per search, lets the search find it
# and ends it before it answers: the first $T_TMP/ends searches, no later one.
EB="$T_TMP/endbin"; mkdir -p "$EB"
cat >"$EB/grep" <<EOF
#!/usr/bin/env bash
G=$(command -v grep)
case " \$* " in *" -l -x -- SPOOL_AGENT_ID=c-095.fx "*)
  echo x >>"$T_TMP/searches"
  if [ "\$(wc -l <"$T_TMP/searches")" -le "\$(cat "$T_TMP/ends")" ]; then
    SPOOL_AGENT_ID=c-095.fx SPOOL_ROOT="$T_TMP/other-root" sleep 300 & p=\$!
    until \$G -qsaz "^SPOOL_ROOT=$T_TMP/other-root" "/proc/\$p/environ"; do :; done
    found="\$(\$G "\$@" "/proc/\$p/environ")"; kill "\$p"; wait "\$p" 2>/dev/null
    printf '%s\\n' "\$found"; exit 0
  fi ;;
esac
exec \$G "\$@"
EOF
chmod +x "$EB/grep"
trunk_on() {  # TEXT: the trunk moves on, c-095 is behind it
  commit "$T_TMP/seed" f.txt "$1" && g -C "$T_TMP/seed" push -q origin master && git -C "$W/c-095" fetch -q --all
  h95="$(git -C "$W/c-095" rev-parse HEAD)"; : >"$T_TMP/searches"
}
ends_tick() { PATH="$EB:$PATH" LANE_REBASE_EVERY_MIN=1 LANE_REBASE_NOW="$1" bash "$R" 2>&1; }
trunk_on five; echo 1 >"$T_TMP/ends"
out="$(ends_tick $((t0 + 3960)))"
has "another root's process that ends while it is read is not the lane's agent (SPL-9808)" "REBASED c-095 ${h95:0:10}.." "$out"
trunk_on six; echo 99 >"$T_TMP/ends"
out="$(ends_tick $((t0 + 4020)))"
has "one that ends in every read counts alive: never a guess" "SKIP c-095 its agent is alive" "$out"
eq "after 3 reads" 3 "$(grep -c x "$T_TMP/searches")"
SPOOL_AGENT_ID=c-095.fx SPOOL_ROOT="$SPOOL_ROOT" sleep 300 & P4=$!
echo 1 >"$T_TMP/ends"; : >"$T_TMP/searches"
out="$(ends_tick $((t0 + 4080)))"
kill "$P4"; wait "$P4" 2>/dev/null
has "a live agent beside one that ends is still seen" "SKIP c-095 its agent is alive" "$out"
eq "the lane is where it was, both times" "$h95" "$(git -C "$W/c-095" rev-parse HEAD)"
# R7 W2: two live lanes conflict with one keyed branch: one hub read of its
# key per tick, not one per lane
cat >"$T_TMP/count-status.sh" <<EOF2
#!/usr/bin/env bash
echo "\$1" >>"$T_TMP/reads"
printf 'issue-status\t%s\twip\n' "\$1"
EOF2
chmod +x "$T_TMP/count-status.sh"; : >"$T_TMP/reads"
: >"$SPOOL_ROOT/registry.tsv"
for id in c-066 c-067; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" k.txt "$id"
  printf '%s\tclaude\t%%%s\t%s\t20261218T100000Z\n' "$id" "${id#c-}" "$W/$id" >>"$SPOOL_ROOT/registry.tsv"
done
g -C "$T_TMP/peer" fetch -q origin && g -C "$T_TMP/peer" checkout -qb review/c-068-k origin/master &&
  commit "$T_TMP/peer" k.txt peer68 && g -C "$T_TMP/peer" commit -q --amend -m "fix(orc, SPL-68): k.txt" &&
  g -C "$T_TMP/peer" push -q origin review/c-068-k
for id in c-066 c-067; do git -C "$W/$id" fetch -q --all; done
out="$(LANE_REBASE_PANES="%066 %067" LANE_REBASE_LIVE_IDS="c-066 c-067 c-068:SPL-68" LI_HUB_STATUS_CMD="$T_TMP/count-status.sh" \
  LANE_REBASE_NOW=$((t0 + 4500)) bash "$R" 2>&1)"
has "the first live lane is told" "c-066 OVERLAP review/c-068-k c-068@box1 k.txt" "$out"
has "and the second" "c-067 OVERLAP review/c-068-k c-068@box1 k.txt" "$out"
eq "one hub read of the key in the tick (R7 W2)" 1 "$(grep -c '^SPL-68$' "$T_TMP/reads")"
# SPL-10339: a lane its work window closed keeps its pane (a sleep) and has no
# agent: rebased like any lane whose agent is gone. All panes below are alive.
# c-101 the mark; c-102 the mark under <id>@<box>; c-103 no mark (the control);
# c-104 the mark and its agent's process (just restored); c-105 the mark over
# uncommitted work; c-106's mark goes while the tick replays it (the restore);
# c-107 the mark, its folder shared with c-108, live and with no mark.
: >"$SPOOL_ROOT/registry.tsv"; L4="c-101 c-102 c-103 c-104 c-105 c-106 c-107"
for id in $L4; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
  printf '%s.fx\tclaude\t%%%s\t%s\t20261218T100000Z\n' "$id" "${id#c-}" "$W/$id" >>"$SPOOL_ROOT/registry.tsv"
  x="$id.fx"; [ "$id" != c-102 ] || x+=@box1
  [ "$id" = c-103 ] || { mkdir -p "$SPOOL_ROOT/$x/lifetime" && echo class=refactor >"$SPOOL_ROOT/$x/lifetime/work-window-held"; }
done
printf 'c-108.fx\tclaude\t%%108\t%s\t20261218T100000Z\n' "$W/c-107" >>"$SPOOL_ROOT/registry.tsv"
commit "$T_TMP/seed" f.txt held && g -C "$T_TMP/seed" push -q origin master
echo dirty >>"$W/c-105/c-105.txt"
for id in $L4; do git -C "$W/$id" fetch -q --all; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
printf '%s add unhold %s\n' "$W/c-106" "$SPOOL_ROOT/c-106.fx/lifetime/work-window-held" >"$RACE"
SPOOL_AGENT_ID=c-104.fx SPOOL_ROOT="$SPOOL_ROOT" sleep 300 & P5=$!
export LANE_REBASE_PANES="%101 %102 %103 %104 %105 %106 %107 %108"
out="$(SPOOL_AGENT_USER=no-sudo-user PATH="$B:$PATH" LANE_REBASE_NOW=$((t0 + 4800)) bash "$R" 2>&1)"
has "a window-closed lane whose processes cannot be read reads PERM" "PERM c-101 its processes could not be read as no-sudo-user" "$out"
eq "... and is not moved" "${h0[c-101]}" "$(git -C "$W/c-101" rev-parse HEAD)"
out="$(PATH="$RB:$PATH" LANE_REBASE_NOW=$((t0 + 5100)) bash "$R" 2>&1)"
kill "$P5"; wait "$P5" 2>/dev/null
for id in c-101 c-102; do
  has "$id, closed by its work window, is rebased although its pane is there" "REBASED $id ${h0[$id]:0:10}.." "$out"
  check "$id holds origin/master" git -C "$W/$id" merge-base --is-ancestor origin/master HEAD
done
has "the same pane with no mark is alive" "SKIP c-103 its agent is alive" "$out"
has "the mark over a running agent process is alive" "SKIP c-104 its agent is alive" "$out"
has "a window-closed lane with uncommitted work is skipped" "SKIP c-105 uncommitted changes" "$out"
has "a lane restored while the tick replays it is not moved" "SKIP c-106 its agent is alive again (not moved, nothing written)" "$out"
has "another live id on the folder still counts" "SKIP c-107 its agent is alive" "$out"
for id in c-103 c-104 c-105 c-106 c-107; do eq "$id is where it was" "${h0[$id]}" "$(git -C "$W/$id" rev-parse HEAD)"; done
has "c-105 keeps its edit" dirty "$(cat "$W/c-105/c-105.txt")"
eq "a bad cadence is refused" 64 "$(LANE_REBASE_EVERY_MIN=x bash "$R" >/dev/null 2>&1; echo $?)"
eq "a bad argument is refused" 64 "$(bash "$R" --now >/dev/null 2>&1; echo $?)"
t_done
