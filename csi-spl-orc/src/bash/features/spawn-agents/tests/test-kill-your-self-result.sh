#!/usr/bin/env bash
# test-kill-your-self-result.sh — practice 07 (agent-token-focus-plan): the
#   --result body is <= 800 chars (outcome, numbers, sha, detail path); a long
#   detail goes to the report file, and text cut to fit is kept whole there.
#   The report file is never empty (m-897's was 0 bytes, c-894 finding 3).
#   With no --sha it names only the lane's own commits (origin/<trunk>..HEAD),
#   never a trunk HEAD the seat did not make (c-002's d751a5070, SPL-5928),
#   and only those made since the session started (c-002's bad4d9d583, SPL-8959).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
R="$T_SCRIPTS/kill-your-self-report.sh"
export REPORT_DIR="$T_TMP/reports" SPOOL_AGENT_ID=c-007
unset TMUX_PANE CLE_TMUX_PANE GRK_TMUX_PANE AGY_TMUX_PANE QWN_TMUX_PANE MISTRAL_TMUX_PANE KSR_SESSION_START
W="$T_TMP/wt" && git init -q "$W" && git -C "$W" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m init

out="$(bash "$R" --result --outcome "landed the fix" --numbers "n=3, 1563 -> 412 B" "$W")"; rc=$?
eq "exits 0" 0 "$rc"
eq "short body: outcome, numbers, sha (none: no origin trunk to read), detail path" \
  "landed the fix"$'\n'"numbers: n=3, 1563 -> 412 B"$'\n'"sha: none"$'\n'"detail: $REPORT_DIR/c-007.md" "$out"
hasnt "no discovery text in result mode" "discovery" "$out"

# A role seat sits on someone else's trunk commit: no --sha must not name it.
C="$T_TMP/seat" && git clone -q "$W" "$C" 2>/dev/null
has "a worktree on the trunk commit, no --sha: sha none" "sha: none" "$(bash "$R" --result --outcome ok "$C")"
git -C "$C" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m one
git -C "$C" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m two
own="$(git -C "$C" rev-list --reverse --abbrev-commit origin/HEAD..HEAD | tr '\n' ' ')"
has "the lane's own commits are named, oldest first" "sha: ${own% }" "$(bash "$R" --result --outcome ok "$C")"

# SPL-8959: c-002's worktree sat on bad4d9d583, an old commit ahead of trunk
# the session never made; every retire report named it. Only commits made
# since the session started count (KSR_SESSION_START, else the pane's
# process start).
O="$T_TMP/old" && git clone -q "$W" "$O" 2>/dev/null
now="$(date +%s)"
GIT_COMMITTER_DATE="@$(( now - 20 * 86400 )) +0000" git -C "$O" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m stale
stale="$(git -C "$O" rev-parse --short HEAD)"
out="$(KSR_SESSION_START=$(( now - 60 )) bash "$R" --result --outcome ok "$O")"
has "an old commit ahead of trunk, no session commit: sha none" "sha: none" "$out"
hasnt "the old commit is not named" "$stale" "$out"
git -C "$O" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m mine
mine="$(git -C "$O" rev-parse --short HEAD)"
eq "a session commit is still named, the old one is not" "sha: $mine" \
  "$(KSR_SESSION_START=$(( now - 60 )) bash "$R" --result --outcome ok "$O" | grep '^sha:')"
has "no session start known: the whole range, as before" "sha: $stale $mine" "$(bash "$R" --result --outcome ok "$O")"

# The session start from the pane (a `su -` launch keeps only CLE_TMUX_PANE):
# the pane's process started after the old commit and before the new one.
t_tmux
pane="$(t_window c-007 'exec sleep 600')"
git -C "$O" reset -q --hard "$stale"
has "the pane started after the old commit: sha none" "sha: none" "$(CLE_TMUX_PANE="$pane" bash "$R" --result --outcome ok "$O")"
GIT_COMMITTER_DATE="@$(( $(date +%s) + 5 )) +0000" git -C "$O" -c user.name=FirstName\ LastName -c user.email=dev@example.com commit -q --allow-empty -m mine2
eq "a commit after the pane started is named" "sha: $(git -C "$O" rev-parse --short HEAD)" \
  "$(CLE_TMUX_PANE="$pane" bash "$R" --result --outcome ok "$O" | grep '^sha:')"

big="$(printf 'line %s of the long detail\n' $(seq 200))"
out="$(printf '%s\n' "$big" | bash "$R" --result --outcome ok --sha a1 --sha b2 --detail - "$W")"
has "both shas are named" "sha: a1 b2" "$out"
eq "the long detail went to the file" "$big" "$(cat "$REPORT_DIR/c-007.md")"
check "the body stays short" [ "${#out}" -lt 200 ]

long="$(printf 'y%.0s' $(seq 3000))"
out="$(bash "$R" --result --outcome "$long" --numbers "$long" "$W")"
check "an over-long body is cut to <= 800 chars" [ "$(printf '%s\n' "$out" | wc -m)" -le 800 ]
has "the cut body still names the detail file" "detail: $REPORT_DIR/c-007.md" "$out"
check "the whole outcome is kept in the detail file" grep -q "$long" "$REPORT_DIR/c-007.md"

out="$(bash "$R" --result --outcome "doc only" --detail-path doc/md/x.md "$W")"
has "--detail-path names a doc instead of the report file" "detail: doc/md/x.md" "$out"
bash "$R" --result "$W" >/dev/null 2>&1; eq "--outcome is required" 2 "$?"

# m-897 passed --detail /dev/null: the report file was 0 bytes.
rm -f "$REPORT_DIR/c-007.md"
out="$(bash "$R" --result --outcome "DONE proof: nothing to land" --sha none --numbers "0, 0 -> 0" --detail /dev/null "$W")"
check "an empty --detail leaves a non-empty report" [ -s "$REPORT_DIR/c-007.md" ]
eq "it holds the outcome, numbers and sha" "# c-007 report"$'\n\n'"DONE proof: nothing to land"$'\n'"numbers: 0, 0 -> 0"$'\n'"sha: none" "$(cat "$REPORT_DIR/c-007.md")"
has "the body names that file" "detail: $REPORT_DIR/c-007.md" "$out"
rm -f "$REPORT_DIR/c-007.md"
bash "$R" --result --outcome "no detail" --sha c3 "$W" >/dev/null
has "no --detail at all: the named file still exists with the outcome" "no detail" "$(cat "$REPORT_DIR/c-007.md" 2>/dev/null)"
echo keep >"$REPORT_DIR/c-007.md"
err="$(bash "$R" --result --outcome x --detail "$T_TMP/missing.md" "$W" 2>&1 >/dev/null)"; rc=$?
eq "an unreadable --detail is refused" 2 "$rc"
has "the refusal says nothing was written" "nothing written" "$err"
eq "and the old report is not truncated" "keep" "$(cat "$REPORT_DIR/c-007.md")"
# SPL-8275 (c-001 0fab1a52): a role seat keeps its id across rotations; a fixed
# reports/<id>.md was reused, and a refused write left the result citing an OLD
# report there. (a) Each role-seat run gets its own file, the old one untouched.
SR="$T_TMP/role-reports"
mkdir -p "$SR" && echo "OLD 2026-11-20 report" >"$SR/c-003.md"
o1="$(SPOOL_AGENT_ID=c-003 REPORT_DIR="$SR" bash "$R" --result --outcome "rotation one" --sha r1 "$W")"; rc1=$?
o2="$(SPOOL_AGENT_ID=c-003 REPORT_DIR="$SR" bash "$R" --result --outcome "rotation two" --sha r2 "$W")"; rc2=$?
d1="${o1##*detail: }" d2="${o2##*detail: }"
eq "two role-seat rotations both exit 0" "0 0" "$rc1 $rc2"
check "two rotations of the same id name two different detail files" [ "$d1" != "$d2" ]
has "rotation one's file holds rotation one" "rotation one" "$(cat "$d1" 2>/dev/null)"
has "rotation two's file holds rotation two" "rotation two" "$(cat "$d2" 2>/dev/null)"
hasnt "neither names the fixed <id>.md" "detail: $SR/c-003.md" "$o1$o2"
eq "the old fixed file is not overwritten" "OLD 2026-11-20 report" "$(cat "$SR/c-003.md")"
has "the role-seat name is <id>-<UTC stamp>.md" "c-003-20" "$d1"
out="$(SPOOL_AGENT_ID=c-003@sat REPORT_DIR="$SR" bash "$R" --result --outcome "boxed id" --sha r3 "$W")"
has "an @box id is a role seat too, its file has no @box" "detail: $SR/c-003-20" "$out"

# (b) An unwritable existing detail file: the result step fails loudly and
# nothing is sent. root writes through a 0444 file, so root gets a directory.
U="$T_TMP/ro-reports" && mkdir -p "$U"
if [ "$(id -u)" = 0 ]; then mkdir -p "$U/c-007.md"; else echo "OLD lane report" >"$U/c-007.md" && chmod 0444 "$U/c-007.md"; fi
SUM="$T_TMP/summary.txt"
REPORT_DIR="$U" bash "$R" --result --outcome "new outcome" --sha u1 "$W" >"$SUM" 2>"$T_TMP/err"; rc=$?
eq "an unwritable detail file fails the result step (exit 1)" 1 "$rc"
check "no result is printed that names the stale file" [ ! -s "$SUM" ]
has "the failure is loud: names the file and says no result" "FAILED to write the detail file $U/c-007.md; NO result printed" "$(cat "$T_TMP/err")"
bash "$T_SCRIPTS/spool-send.sh" --from c-007 --to c-001 --kind result --body-file "$SUM" >/dev/null 2>&1; rc=$?
eq "the documented send of that summary file sends nothing (exit 2)" 2 "$rc"
check "no message reached the reporter's inbox" [ -z "$(ls -A "$SPOOL_ROOT/c-001/inbox" 2>/dev/null)" ]
[ "$(id -u)" = 0 ] || chmod 0644 "$U/c-007.md"
# (c) The first write works, the append of an over-long outcome is refused: the
# same loud failure. A file size limit refuses it, for root too; 2 blocks (1 or
# 2 KiB, by the shell's block size) hold the short detail, not the 6000 chars.
A="$T_TMP/append-reports" SUM="$T_TMP/append-summary.txt"
( trap '' XFSZ; ulimit -f 2 || exit 99
  printf 'short detail\n' | REPORT_DIR="$A" bash "$R" --result --outcome "$long" --numbers "$long" --sha a1 --detail - "$W" >"$SUM" 2>"$T_TMP/append-err" ); rc=$?
eq "the first write worked: the file opens with the detail" "short detail" "$(head -n 1 "$A/c-007.md" 2>/dev/null)"
eq "a refused append fails the result step (exit 1)" 1 "$rc"
check "a refused append prints no result" [ ! -s "$SUM" ]
has "a refused append is loud too" "FAILED to write the detail file $A/c-007.md; NO result printed" "$(cat "$T_TMP/append-err")"
t_done
