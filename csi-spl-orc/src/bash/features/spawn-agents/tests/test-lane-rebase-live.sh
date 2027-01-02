#!/usr/bin/env bash
# test-lane-rebase-live.sh — SPL-9520: the 5-minute lane tick also rebases a
#   lane whose agent is ALIVE, in its own folder, only when every check holds
#   right before and again under the lane's index.lock: nothing uncommitted,
#   staged or untracked; no git operation in progress (index.lock,
#   rebase-merge), no detached HEAD; no push worker, gate slot or tool
#   process of the seat;
#   the agent idle (its transcript, else its pane text, unchanged for
#   LANE_REBASE_IDLE_S), an unreadable idle state is not idle. Each skip
#   leaves HEAD, the index and every file byte for byte as they were. The
#   agent's own git that starts while the tick holds the lock refuses and
#   loses nothing; an edit at that moment makes git refuse the move. A
#   conflict is aborted in the throwaway worktree, the HEAD is the old one,
#   one BLOCKED line goes to the seat and the dispatch holder, not again the
#   next tick. A clean idle lane 3 behind is rebased: the same patch ids,
#   nothing pushed. A retired lane (workdirs.tsv, no registry row) is
#   rebased too; one retired long ago is named, not rebased. Every branch
#   still behind gets one BEHIND line; the summary counts live_rebased.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="$T_SCRIPTS/lane-rebase-tick.sh"
export XDG_CACHE_HOME="$T_TMP/cache" GIT_CONFIG_GLOBAL="$T_TMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_OPTIONAL_LOCKS=0
git config --file "$GIT_CONFIG_GLOBAL" init.defaultBranch master
SENT="$T_TMP/sent"; : >"$SENT"
cat >"$T_TMP/send.sh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$SENT"
EOF
chmod +x "$T_TMP/send.sh"
# the pane reader: only c-216's pane (an agy seat) has text, the same each tick
cat >"$T_TMP/capture.sh" <<'EOF'
#!/usr/bin/env bash
[ "$1" = %216 ] && echo "agy > waiting" && exit 0
exit 1
EOF
chmod +x "$T_TMP/capture.sh"
HOMES="$T_TMP/home"
export LANE_REBASE_SEND="$T_TMP/send.sh" LANE_REBASE_FROM=c-001 LANE_REBASE_EVERY_MIN=5 LANE_REBASE_TMPDIR="$T_TMP/rtmp" \
  LANE_REBASE_GATE_SLOT_DIR="$T_TMP/slots" LANE_REBASE_TRANSCRIPT_HOMES="$HOMES" LANE_REBASE_CAPTURE="$T_TMP/capture.sh" \
  LANE_REBASE_HOLDER=c-003@sat LANE_REBASE_IDLE_S=120 SPOOL_BOX_TAG=box1
mkdir -p "$LANE_REBASE_TMPDIR" "$LANE_REBASE_GATE_SLOT_DIR"
g() { git -c user.name=FirstName\ LastName -c user.email=dev@example.com "$@"; }
commit() {  # DIR FILE TEXT
  printf '%s\n' "$3" >"$1/$2" && g -C "$1" add -- "$2" && g -C "$1" commit -qm "$2 $3"
}
# snap DIR -> HEAD, its branch, the index and every file (not .git), hashed
snap() {
  { git -C "$1" rev-parse HEAD; git -C "$1" symbolic-ref -q HEAD; md5sum <"$1/.git/index"
    (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print0 | sort -z | xargs -0 md5sum); } | md5sum
}
# pids DIR BASE -> the patch ids of the branch's own commits, sorted
pids() {
  git -C "$1" rev-list "$2..HEAD" | while read -r c; do git -C "$1" diff-tree -p "$c" | git patch-id --stable | cut -d' ' -f1; done | sort
}

O="$T_TMP/origin.git"; W="$T_TMP/wt"
git init -q --bare "$O"
g clone -q "$O" "$T_TMP/seed" 2>/dev/null
commit "$T_TMP/seed" base.txt base && commit "$T_TMP/seed" shared.txt one && commit "$T_TMP/seed" e.txt one
g -C "$T_TMP/seed" push -q origin master
LIVE="c-201 c-202 c-203 c-204 c-205 c-206 c-207 c-208 c-209 c-210 c-211 c-212 c-213 c-214 c-215 c-216 c-217"
for id in $LIVE c-220 c-221; do
  g clone -q "$O" "$W/$id" && g -C "$W/$id" checkout -qb "$id-work" && commit "$W/$id" "$id.txt" "$id"
done
commit "$W/c-214" c-214b.txt two
commit "$W/c-213" shared.txt lane213
b214="$(git -C "$W/c-214" rev-parse origin/master)"
# the trunk moves on by 3: shared.txt (c-213 conflicts), e.txt, t3.txt
commit "$T_TMP/seed" shared.txt two && commit "$T_TMP/seed" e.txt two && commit "$T_TMP/seed" t3.txt three &&
  g -C "$T_TMP/seed" push -q origin master
trunk="$(git -C "$T_TMP/seed" rev-parse HEAD)"
# registry: vendor claude, c-209 grok, c-216 agy; every pane alive
: >"$SPOOL_ROOT/registry.tsv"; panes=""
for id in $LIVE; do
  v=claude; [ "$id" != c-209 ] || v=grok; [ "$id" != c-216 ] || v=agy
  printf '%s\t%s\t%%%s\t%s\t20261225T050000Z\n' "$id" "$v" "${id#c-}" "$W/$id" >>"$SPOOL_ROOT/registry.tsv"
  panes+="%${id#c-} "
done
export LANE_REBASE_PANES="$panes" LANE_REBASE_LIVE_IDS="$LIVE"
# retired lanes: c-220 closed an hour ago, c-221 ten days ago (no registry row)
t0="$(date +%s)"
printf '# path\tkind\tagent\tbox\tbranch\tfinished_at\n%s\tworktree\tc-220\tbox1\tc-220-work\t%s\n%s\tworktree\tc-221\tbox1\tc-221-work\t%s\n' \
  "$W/c-220" "$(date -u -d "@$((t0 - 3600))" +%FT%TZ)" "$W/c-221" "$(date -u -d "@$((t0 - 864000))" +%FT%TZ)" >"$SPOOL_ROOT/workdirs.tsv"
# idle: each claude seat's transcript is 10 min old; c-208's is 10 s old
transcript() {  # ID AGE
  local s; s="$(sed 's/[^A-Za-z0-9]/-/g' <<<"$W/$1")"
  mkdir -p "$HOMES/.claude/projects/$s" && touch -d "@$((t0 - $2))" "$HOMES/.claude/projects/$s/x.jsonl"
}
for id in $LIVE; do transcript "$id" 600; done
transcript c-208 10
# the planted cases
echo unstaged >>"$W/c-201/c-201.txt"
echo staged >>"$W/c-202/c-202.txt" && git -C "$W/c-202" add c-202.txt
echo new >"$W/c-203/untracked.txt"
: >"$W/c-204/.git/index.lock"
mkdir -p "$W/c-205/.git/rebase-merge"
git -C "$W/c-217" checkout -q --detach
mkdir -p "$SPOOL_ROOT/c-206/lifetime/push-master"
flock "$SPOOL_ROOT/c-206/lifetime/push-master/lock" sleep 300 & P1=$!
st="$(cat /proc/$$/stat)"; st="$(awk '{ print $20 }' <<<"${st##*) }")"
echo "$$ $st tester c-207 $t0 pre-push orc-features" >"$LANE_REBASE_GATE_SLOT_DIR/slot-1.who"
# the running tool: a bash child that names itself make (a copied sleep does
# not run where sleep is a multicall binary). It waits in the read builtin,
# so it has no child that would carry the name too.
mkfifo "$T_TMP/p2.fifo"
(cd "$W/c-215" && exec bash -c 'printf %s make >/proc/self/comm; read -r -t 300 _ <>"$1"' _ "$T_TMP/p2.fifo") & P2=$!
p2_is() { echo "$(cat "/proc/$P2/comm" 2>/dev/null) $(readlink "/proc/$P2/cwd" 2>/dev/null)"; }
for _ in $(seq 100); do [ "$(p2_is)" = "make $W/c-215" ] && break; sleep 0.1; done
eq "the planted tool runs as make in c-215" "make $W/c-215" "$(p2_is)"
# the agent's own git at a given moment of the tick (a git stub on PATH):
# c-210 runs `git add` while the tick holds its index.lock (read-tree),
# c-211's git holds index.lock just before the tick takes it (cherry), c-212
# saves a file the trunk changes while the tick holds the lock (read-tree)
RB="$T_TMP/racebin"; mkdir -p "$RB"; G="$(command -v git)"
printf '%s readtree add\n%s cherry lock\n%s readtree edit\n' "$W/c-210" "$W/c-211" "$W/c-212" >"$T_TMP/race"
cat >"$RB/git" <<EOF
#!/usr/bin/env bash
w=""; [ "\$1" != -C ] || w="\$(awk -v d="\$2" '\$1 == d { print \$2, \$3 }' "$T_TMP/race")"
case " \$* " in *" read-tree -m -u "*) at=readtree ;; *" cherry "*) at=cherry ;; *) at="" ;; esac
if [ -n "\$w" ] && [ "\${w%% *}" = "\$at" ] && [ ! -e "\$2.race-done" ]; then
  touch "\$2.race-done"
  case "\${w#* }" in
    add) echo agent >"\$2/agent.txt"; env -u GIT_INDEX_FILE "$G" -C "\$2" add agent.txt >"\$2.race-out" 2>&1; echo "rc=\$?" >>"\$2.race-out" ;;
    lock) : >"\$2/.git/index.lock" ;;
    edit) echo agent-edit >>"\$2/e.txt" ;;
  esac
fi
exec "$G" "\$@"
EOF
chmod +x "$RB/git"
declare -A s0 h0
for id in $LIVE c-220 c-221; do git -C "$W/$id" fetch -q; s0[$id]="$(snap "$W/$id")"; h0[$id]="$(git -C "$W/$id" rev-parse HEAD)"; done
p214="$(pids "$W/c-214" "$b214")"
refs0="$(git -C "$O" for-each-ref)"

out="$(PATH="$RB:$PATH" LANE_REBASE_NOW="$t0" bash "$R" 2>&1)"; rc=$?
kill "$P1" "$P2" 2>/dev/null; wait "$P1" "$P2" 2>/dev/null
eq "the tick exits 0" 0 "$rc"
w="its agent is alive and its folder may not be written now:"
has "a detached HEAD: skipped" "SKIP c-217 $w detached HEAD" "$out"
has "an unstaged change: skipped" "SKIP c-201 $w uncommitted changes" "$out"
has "a staged change: skipped" "SKIP c-202 $w uncommitted changes" "$out"
has "an untracked file: skipped" "SKIP c-203 $w uncommitted changes" "$out"
has "an index.lock: skipped" "SKIP c-204 $w index.lock in progress" "$out"
has "a rebase in progress: skipped" "SKIP c-205 $w rebase-merge in progress" "$out"
has "a running push worker: skipped" "SKIP c-206 $w its land push runs" "$out"
has "a gate slot held by the seat: skipped" "SKIP c-207 $w its gate slot is held (slot-1.who, pid $$)" "$out"
has "an agent that is not idle: skipped" "SKIP c-208 $w it is not idle (its transcript changed 10s ago, under 120s)" "$out"
has "an unreadable idle state: skipped" "SKIP c-209 $w its idle state is unreadable (no transcript, no pane text)" "$out"
has "a tool process in its folder: skipped" "SKIP c-215 $w a tool runs in it ($P2 make)" "$out"
has "a pane seen for the first time is not idle" "SKIP c-216 $w it is not idle (its pane changed 0s ago, under 120s)" "$out"
for id in c-201 c-202 c-203 c-204 c-205 c-206 c-207 c-208 c-209 c-215 c-216 c-217; do
  eq "$id: HEAD, index and files byte for byte unchanged" "${s0[$id]}" "$(snap "$W/$id")"
done
check "the planted index.lock is still the agent's" test -e "$W/c-204/.git/index.lock"
# the lock
has "the agent's git while the tick holds the lock: the lane is still rebased" "REBASED c-210 ${h0[c-210]:0:10}.." "$out"
has "and that git refused, at the lock" "index.lock" "$(cat "$W/c-210.race-out" 2>&1)"
hasnt "it did not run" "rc=0" "$(cat "$W/c-210.race-out" 2>&1)"
eq "its new file is kept, untracked, nothing else changed" "?? agent.txt" "$(git -C "$W/c-210" status --porcelain)"
check "no index.lock is left in c-210" test ! -e "$W/c-210/.git/index.lock"
has "an index.lock taken just before the tick's: skipped" "SKIP c-211 its index.lock is held: its git runs (not moved, nothing written)" "$out"
rm -f "$W/c-211/.git/index.lock"
eq "c-211: HEAD, index and files byte for byte unchanged" "${s0[c-211]}" "$(snap "$W/c-211")"
has "a save under the lock: git refuses the move" "SKIP c-212 its folder changed while the tick ran (git refused the move:" "$out"
eq "c-212's edit is kept" agent-edit "$(tail -1 "$W/c-212/e.txt")"
eq "c-212's HEAD and index are the old ones" "${h0[c-212]}| M e.txt" "$(git -C "$W/c-212" rev-parse HEAD)|$(git -C "$W/c-212" status --porcelain)"
check "no index.lock is left in c-212" test ! -e "$W/c-212/.git/index.lock"
# the conflict
has "a conflict is aborted in the throwaway worktree" "CONFLICT c-213 rebase onto origin/master aborted in a throwaway worktree, HEAD ${h0[c-213]:0:10} untouched" "$out"
eq "c-213: HEAD, index and files byte for byte unchanged" "${s0[c-213]}" "$(snap "$W/c-213")"
c213="$(git -C "$T_TMP/seed" log -1 --format=%h HEAD~2)"
line="BLOCKED BY rebase conflict with $c213 IN c-213 (c-213-work), BECAUSE shared.txt"
has "the BLOCKED line names the trunk commit and the file" "c-213 $line" "$out"
eq "sent once to the seat" 1 "$(grep -cF -- "--to c-213 --kind note --no-ask --body $line" "$SENT")"
eq "and once to the dispatch holder" 1 "$(grep -cF -- "--to c-003@sat --kind note --no-ask --body $line" "$SENT")"
hasnt "never the gone-lane REBASE-CONFLICT note" "REBASE-CONFLICT" "$(cat "$SENT")"
# the clean idle lane
has "a clean idle lane 3 behind is rebased in place" "REBASED c-214 ${h0[c-214]:0:10}.." "$out"
has "said as a live move" "behind=3 (its agent is alive; moved under its index.lock)" "$(grep '^REBASED c-214' <<<"$out")"
check "c-214 holds the trunk" git -C "$W/c-214" merge-base --is-ancestor "$trunk" HEAD
eq "c-214 keeps its two commits, the same patch ids" "$p214" "$(pids "$W/c-214" "$trunk")"
eq "c-214 is clean, on its branch" "refs/heads/c-214-work|" "$(git -C "$W/c-214" symbolic-ref HEAD)|$(git -C "$W/c-214" status --porcelain)"
eq "c-214's reflog names the tick" "lane-rebase-tick: rebased onto origin/master (SPL-9520)" "$(git -C "$W/c-214" reflog -1 --format=%gs c-214-work)"
eq "nothing was pushed" "$refs0" "$(git -C "$O" for-each-ref)"
eq "no throwaway worktree is left" "" "$(ls -A "$LANE_REBASE_TMPDIR")"
eq "no tick index file is left" "" "$(ls "$W"/c-2*/.git/lane-rebase-index.* 2>/dev/null)"
# the retired lanes (SPL-9520: not in the registry)
has "a retired lane is rebased" "REBASED c-220 ${h0[c-220]:0:10}.." "$out"
has "one retired long ago is named, not rebased" "SKIP c-221 retired more than 3 days ago (workdirs.tsv; LANE_REBASE_RETIRED_DAYS): not rebased" "$out"
eq "c-221 is unchanged" "${s0[c-221]}" "$(snap "$W/c-221")"
hasnt "a retired lane gets no note" "--to c-22" "$(cat "$SENT")"
# the report
for id in c-201 c-202 c-203 c-204 c-205 c-206 c-207 c-208 c-209 c-211 c-212 c-215 c-216; do
  has "$id is reported behind as unsafe" "BEHIND $id $id-work behind=3 why=unsafe: " "$out"
done
has "a detached HEAD is reported behind" "BEHIND c-217 (detached) behind=3 why=unsafe: " "$out"
has "the conflict is reported behind" "BEHIND c-213 c-213-work behind=3 why=conflict: rebase onto origin/master aborted" "$out"
has "the old retired lane is reported behind" "BEHIND c-221 c-221-work behind=3 why=retired: retired more than 3 days ago" "$out"
hasnt "a rebased lane is not" "BEHIND c-214" "$out"
has "the summary counts the live moves" "lanes=19 rebased=3 skipped=15 conflicts=1 overlaps=0 median_behind=3 max_behind=3 perms=0 live_rebased=2" "$out"

: >"$SENT"
out="$(LANE_REBASE_NOW=$((t0 + 300)) bash "$R" 2>&1)"
has "the same conflict is remembered" "CONFLICT c-213 rebase onto origin/master aborted in a throwaway worktree, HEAD ${h0[c-213]:0:10} untouched (remembered:" "$out"
hasnt "and its BLOCKED line not sent again" "c-213" "$(cat "$SENT")"
has "a pane unchanged for a tick is idle: rebased" "REBASED c-216 ${h0[c-216]:0:10}.." "$out"
eq "a bad idle setting is refused" 64 "$(LANE_REBASE_IDLE_S=x bash "$R" >/dev/null 2>&1; echo $?)"
t_done
