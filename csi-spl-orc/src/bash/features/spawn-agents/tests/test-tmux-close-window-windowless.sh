#!/usr/bin/env bash
# SPL-8341: tmux-close-window.sh --agent <ID> --retire ends a seat that has no
# tmux window. On 2026-12-16 a tmux restart took the windows of eleven live
# agents; their CLIs, behind a pty relay, ran on and no close tool ended them.
# A stub CLI (argv0 claude) in its own session under a launcher, a private tmux
# server, a private spool root; never a live seat.
#   1. its tmux server killed, the process alive: the tree ended (launcher
#      included), the issue ended before the retire, the id retired
#   2. the record's pid runs with another start time: refused, it lives
#   3. no process, no window: the id is retired; an id nothing holds: refused
#   4. a neighbour seat and a look-alike untouched; a role id, a desk id refused
#   5. an uncommitted file: refused (6), named, told to the holder, it lives
#   6. --dry-run prints pid and start, ends nothing
#   7. a commit on no remote branch: refused (6), its sha named; the same patch
#      on a remote branch under another sha: ended; white space differs: refused
#   8. its pane lives in a window of another name: refused, it lives
#   9. tmux cannot be asked (no such-server answer is missing): refused
#  11. a CLI the record does not name (a dead pid in it, no record, a second one
#      under the id): refused, it lives
#  12. work not at HEAD (the lane's branch, a detached commit, a half-done
#      rebase, a stash): refused; another worktree's stash does not count
#  13. a deleted remote branch, a remote that cannot be asked, a worktree git
#      cannot read or enter, a file written meanwhile: refused
#  14. a tmux server whose argv names the launcher is never killed
#  15. a commit a ref of any name holds (branch, renamed branch, tag, an orphan
#      HEAD), a stash with no branch in its message: refused; another worktree's
#      branch, and a commit dropped on purpose, are not
#  16. work written while it is closed: refused; in its last moment: ended, not
#      retired, told
#  18. the lane's other worktrees (path, branch or HEAD log carry the id): a
#      file, a commit, a stash there, or one it cannot read, is refused; a dry
#      run fetches nothing
#  17. a CLI its launcher starts again is ended too; a bot's id counts
#  10. agent-id-reap.sh names such a seat in a WARN with pid and command
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
# SPL-8491: every process this test starts carries T_STUB_OWNER; each stub
# sources T_STUB_GUARD first (it closes the fds of the test's caller, a gate's
# lock among them), and a detached watcher ends them all by pid once this test
# is gone, a SIGKILL that skips the EXIT trap included (fixtures/t-stub-guard.sh).
T_STUB_GUARD="$T_HERE/fixtures/t-stub-guard.sh"
T_STUB_OWNER="$$:$(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$$/stat")"
export T_STUB_GUARD T_STUB_OWNER
( t_close_fds; exec setsid env -u T_STUB_OWNER bash "$T_STUB_GUARD" --watch "$T_STUB_OWNER" </dev/null >/dev/null 2>&1 ) &
disown
SUT="$T_SCRIPTS/tmux-close-window.sh"
export CLOSE_LOG_DIR="$T_TMP/logs" SPOOL_BOX_TAG=tbox TCW_TREE_GRACE=2 RETIRE_LANE=0
PIDS="$T_TMP/pids"
mkdir -p "$CLOSE_LOG_DIR" "$SPOOL_ROOT/agents" "$PIDS"
# Ends every process the test started, by pid, launchers included, until none is
# left: killing a CLI before its launcher let the launcher start it again, and
# that one outlived even a green run (SPL-8491).
finish() {
  env -u T_STUB_OWNER bash "$T_STUB_GUARD" --reap "$T_STUB_OWNER"
  t_cleanup
}
trap finish EXIT

# The holder's note and the issue end, recorded instead of sent.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\n' "$T_TMP/sent" >"$T_TMP/send.sh"
printf '#!/usr/bin/env bash\necho "$AGENT_ID $LANE_ISSUE_OP $LANE_ISSUE_STATUS dry=$DRY_RUN dir=$([ -d "$SPOOL_ROOT/$AGENT_ID" ] && echo live)" >>"%s"\n' "$T_TMP/issue" >"$T_TMP/issue.sh"
export REAP_SEND_CMD="bash $T_TMP/send.sh" TCW_ISSUE_CMD="bash $T_TMP/issue.sh"

# restore-stub.sh ID TAG: the pane's launcher. Like restore-core.inc.sh it
# starts the CLI again when it ends on an error; it ignores HUP, and the CLI
# sits in its own session, as behind `su --pty`.
cat >"$T_TMP/restore-stub.sh" <<'SEAT'
#!/usr/bin/env bash
. "$T_STUB_GUARD"
trap "" HUP
echo "$$" >"$PIDS/$2.launcher"
for n in cli again; do
  setsid bash -c '
    . "$T_STUB_GUARD"
    ( echo "$BASHPID" >"$3/$1.$2-child"; exec -a claude-child sleep 600 ) &
    echo "$$" >"$3/$1.$2"; exec -a claude sleep 601' _ "$2" "$n" "$PIDS" && break
done
SEAT
cp "$T_TMP/restore-stub.sh" "$T_TMP/restore-claude.sh"
pid_of() { cat "$PIDS/$1"; }
runs() { ! pid_gone "$1"; }
start_of() { awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$1/stat"; }
record() {  # ID PID START WORKTREE
  printf '{\n "alive": true,\n "id": "%s",\n "kind": "claude",\n "pane_id": null,\n "pid": %s,\n "proc_start": "%s",\n "worktree": "%s"\n}\n' \
    "$1" "$2" "$3" "$4" >"$SPOOL_ROOT/agents/$1.json"
}
# A seat whose launcher runs under no pane: what is left once tmux died.
seat() {  # ID [WORKTREE]
  env PIDS="$PIDS" SPOOL_AGENT_ID="$1" setsid bash "$T_TMP/restore-stub.sh" "$1" "$1" </dev/null >/dev/null 2>&1 &
  disown
  wait_event 10 test -s "$PIDS/$1.cli-child" && wait_event 10 test -s "$PIDS/$1.cli"
  mkdir -p "$SPOOL_ROOT/$1/lifetime"
  record "$1" "$(pid_of "$1.cli")" "$(start_of "$(pid_of "$1.cli")")" "${2:-$T_TMP/plain}"
}
close() { bash "$SUT" --agent "$1" --retire "${@:2}" 2>&1; }
retired() { [ ! -e "$SPOOL_ROOT/$1" ] && [ ! -e "$SPOOL_ROOT/agents/$1.json" ] && compgen -G "$SPOOL_ROOT/.retired/$1.*" >/dev/null; }
mkdir -p "$T_TMP/plain"
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master -c commit.gpgsign=false)

# --- 1. the server dies, the seat runs on -----------------------------------------
t_tmux
t_window "tbox: c-501 work" "env PIDS='$PIDS' SPOOL_AGENT_ID=c-501 bash '$T_TMP/restore-stub.sh' c-501 c-501" >/dev/null
wait_event 10 test -s "$PIDS/c-501.cli-child"; wait_event 10 test -s "$PIDS/c-501.cli"
cli="$(pid_of c-501.cli)"
mkdir -p "$SPOOL_ROOT/c-501/lifetime"; echo SPL-1 >"$SPOOL_ROOT/c-501/lifetime/issue"
record c-501 "$cli" "$(start_of "$cli")" "$T_TMP/plain"
tmux -S "$SPOOL_TMUX_SOCKET" kill-server
seat c-502; seat c-503
check "1. the tmux server is gone, the CLI runs on" runs "$cli"
before="$(start_of "$cli")"

out="$(close c-501 --dry-run)"; eq "6. --dry-run exits 0" 0 "$?"
has "6. ...and prints pid and start" "pid $cli start $before" "$out"
check "6. ...the CLI runs on" runs "$cli"
check "6. ...nothing is retired, no done mark" test -e "$SPOOL_ROOT/agents/c-501.json" -a ! -e "$SPOOL_ROOT/c-501/lifetime/done"

out="$(close c-501)"; eq "1. --retire exits 0" 0 "$?"
check "1. the CLI is gone" wait_event 10 pid_gone "$cli"
check "1. its child is gone" wait_event 10 pid_gone "$(pid_of c-501.cli-child)"
check "1. its launcher is gone" wait_event 10 pid_gone "$(pid_of c-501.launcher)"
check "1. the launcher did not start the CLI again" test ! -e "$PIDS/c-501.again"
check "1. the id is retired" retired c-501
eq "1. its issue was ended onhold, before the retire" "c-501 end onhold dry=0 dir=live" "$(cat "$T_TMP/issue" 2>/dev/null)"

# --- 4. what must stay ---------------------------------------------------------------
check "4. the neighbour seat's CLI runs" runs "$(pid_of c-502.cli)"
check "4. the neighbour seat's launcher runs" runs "$(pid_of c-502.launcher)"
check "4. the neighbour is not retired" test -e "$SPOOL_ROOT/agents/c-502.json"
for id in c-001 c-684; do
  seat "$id"
  out="$(close "$id")"; eq "4. $id (role / desk) is refused (3)" 3 "$?"
  check "4. ...$id runs on" runs "$(pid_of "$id.cli")"
done

# --- 2. the same pid, another start ---------------------------------------------------
p="$(pid_of c-503.cli)"
record c-503 "$p" "$(( $(start_of "$p") - 1 ))" "$T_TMP/plain"
out="$(close c-503)"; eq "2. another start time is refused (3)" 3 "$?"
has "2. ...naming the pid" "pid $p" "$out"
check "2. ...the process runs on" runs "$p"
check "2. ...the id is not retired" test -e "$SPOOL_ROOT/agents/c-503.json"

# --- 3. no process, no window ------------------------------------------------------------
mkdir -p "$SPOOL_ROOT/c-504/lifetime"
( exec sleep 0 ) & dead=$!; wait "$dead"
record c-504 "$dead" 1 "$T_TMP/plain"
out="$(close c-504 --dry-run)"; eq "3. no process: --dry-run exits 0" 0 "$?"
check "3. ...retires nothing" test -e "$SPOOL_ROOT/agents/c-504.json"
out="$(close c-504)"; eq "3. no process: exits 0" 0 "$?"
check "3. ...the id is retired" retired c-504
close c-599 >/dev/null; eq "3. an id nothing on this box holds is refused (3)" 3 "$?"

# --- 5 and 7. the worktree ------------------------------------------------------------------
"${G[@]}" init -q --bare "$T_TMP/origin.git"
"${G[@]}" clone -q "$T_TMP/origin.git" "$T_TMP/c-505" 2>/dev/null
W="$T_TMP/c-505"
( cd "$W" && printf 'def f():\n    a\n' >f.py && "${G[@]}" add f.py && "${G[@]}" commit -qm base && "${G[@]}" push -q origin HEAD:master )
seat c-505 "$W"; p="$(pid_of c-505.cli)"
echo draft >"$W/notes draft.txt"
out="$(close c-505)"; eq "5. an uncommitted file is refused (6)" 6 "$?"
has "5. ...the file is named" "notes draft.txt" "$out"
check "5. ...the process runs on" runs "$p"
has "5. ...the holder is told" "c-505 on this box runs with no tmux window and was NOT ended" "$(cat "$T_TMP/sent" 2>/dev/null)"
rm "$W/notes draft.txt"; : >"$T_TMP/sent"

( cd "$W" && printf 'def f():\n    a\n    b\n' >f.py && "${G[@]}" commit -qam "lane work" )
sha="$(git -C "$W" rev-parse --short=12 HEAD)"
out="$(close c-505 --dry-run)"; eq "7. a commit on no remote branch is refused (6)" 6 "$?"
has "7. ...its sha is named" "$sha" "$out"
check "7. ...a dry run tells nobody" test ! -s "$T_TMP/sent"
"${G[@]}" clone -q "$T_TMP/origin.git" "$T_TMP/other" 2>/dev/null
( cd "$T_TMP/other" && printf 'def f():\n    a\nb\n' >f.py && "${G[@]}" commit -qam "other indent" && "${G[@]}" push -q origin HEAD:refs/heads/wip/indent )
git -C "$W" fetch -q origin
out="$(close c-505 --dry-run)"; eq "7. the same text at another indent is no twin: refused (6)" 6 "$?"
( cd "$T_TMP/other" && "${G[@]}" reset -q --hard origin/master && printf 'def f():\n    a\n    b\n' >f.py && "${G[@]}" commit -qam "reworded" && "${G[@]}" push -q origin HEAD:refs/heads/wip/twin )
git -C "$W" fetch -q origin
check "7. the twin has another sha" test "$(git -C "$W" rev-parse origin/wip/twin)" != "$(git -C "$W" rev-parse HEAD)"
out="$(close c-505)"; eq "7. its patch on a remote branch under another sha: ended (0)" 0 "$?"
check "7. ...the CLI is gone" wait_event 10 pid_gone "$p"
check "7. ...the id is retired" retired c-505

# --- 11. a process the record does not name (R7 W1) -----------------------------------------------
refused_alive() {  # CASE ID WANT-RC TEXT
  out="$(close "$2")"; eq "$1 is refused ($3)" "$3" "$?"
  has "$1: ...the reason" "$4" "$out"
  check "$1: ...its CLI runs on" runs "$(pid_of "$2.cli")"
  check "$1: ...the id is not retired" test -d "$SPOOL_ROOT/$2"
}
seat c-511; record c-511 "$dead" 1 "$T_TMP/plain"
refused_alive "11. a dead pid in the record, the CLI running" c-511 3 "pid $(pid_of c-511.cli) runs and carries c-511"
seat c-512; rm "$SPOOL_ROOT/agents/c-512.json"
refused_alive "11. no record, the CLI running" c-512 3 "pid $(pid_of c-512.cli) runs and carries c-512"
env PIDS="$PIDS" SPOOL_AGENT_ID=c-513 setsid bash "$T_TMP/restore-stub.sh" x c-513b </dev/null >/dev/null 2>&1 & disown
wait_event 10 test -s "$PIDS/c-513b.cli"; seat c-513
refused_alive "11. a second CLI under the id" c-513 3 "pid $(pid_of c-513b.cli) carries c-513 too"

# --- 12. work that is not at HEAD (R7 W2) ---------------------------------------------------------
tree() {  # ID [DIR BRANCH]: a clone on its own branch, at the remote's master
  "${G[@]}" clone -q "$T_TMP/origin.git" "$T_TMP/${2:-$1}" 2>/dev/null
  W="$T_TMP/${2:-$1}"; git -C "$W" config user.name t; git -C "$W" config user.email t@example.com
  git -C "$W" checkout -q -b "${3:-$1-work}"
}
work() { echo "$2" >>"$W/$1"; git -C "$W" add "$1"; git -C "$W" commit -qm "$2"; git -C "$W" rev-parse --short=12 HEAD; }
tree c-514; sha="$(work a.txt one)"; git -C "$W" checkout -q --detach origin/master; seat c-514 "$W"
refused_alive "12. a commit on the lane's branch, HEAD detached" c-514 6 "$sha"
tree c-515; sha="$(work a.txt two)"; git -C "$W" checkout -q -b elsewhere origin/master; seat c-515 "$W"
refused_alive "12. ...HEAD on another branch" c-515 6 "$sha"
tree c-516; git -C "$W" checkout -q --detach; sha="$(work a.txt three)"; git -C "$W" checkout -q c-516-work; seat c-516 "$W"
refused_alive "12. ...a detached commit that was left" c-516 6 "$sha"
tree c-517; sha="$(work a.txt four)"; seat c-517 "$W"
GIT_SEQUENCE_EDITOR="sed -i 1ibreak" git -C "$W" rebase -q -i origin/master >/dev/null 2>&1
refused_alive "12. a rebase stopped before its first pick" c-517 6 "$sha"
tree c-520; git -C "$W" merge -q --no-commit --no-ff -s ours origin/wip/indent >/dev/null 2>&1; seat c-520 "$W"
eq "12. a half-done merge shows no file in git status" "" "$(git -C "$W" status --porcelain)"
refused_alive "12. ...that merge" c-520 6 "half done"
tree c-518; echo more >>"$W/f.py"; git -C "$W" stash push -q -m mine; seat c-518 "$W"
refused_alive "12. a stash of the lane's branch" c-518 6 "stash@{0}"
tree c-519 lane-x lane-x-work; git -C "$W" branch old-lane origin/wip/indent; git -C "$W" checkout -q old-lane
echo x >>"$W/f.py"; git -C "$W" stash push -q -m theirs; git -C "$W" branch -q c-5190-x; git -C "$W" checkout -q lane-x-work
"${G[@]}" -C "$W" worktree add -q -b c-519-linked "$T_TMP/c-519-linked" origin/master; seat c-519 "$T_TMP/c-519-linked"
out="$(close c-519)"; eq "12. CONTROL: another worktree's stash does not hold this one: ended (0)" 0 "$?"

# --- 13. what the remote has now, and a tree git cannot read (R7 W3) -------------------------------
tree c-521; sha="$(work a.txt five)"; git -C "$W" push -q origin HEAD:refs/heads/wip/gone; git -C "$W" fetch -q
git -C "$T_TMP/origin.git" branch -q -D wip/gone; seat c-521 "$W"
check "13. the tracking ref of the deleted branch is still here" git -C "$W" rev-parse -q --verify origin/wip/gone
refused_alive "13. a commit whose remote branch was deleted" c-521 6 "$sha"
tree c-522; git -C "$W" remote set-url origin "$T_TMP/no-such.git"; seat c-522 "$W"
refused_alive "13. a remote that cannot be asked" c-522 6 "could not be asked"
tree c-523; "${G[@]}" -C "$W" worktree add -q -b c-523-linked "$T_TMP/c-523-linked" origin/master
echo draft >"$T_TMP/c-523-linked/draft.txt"; rm -rf "$W/.git/worktrees/c-523-linked"; seat c-523 "$T_TMP/c-523-linked"
refused_alive "13. a linked worktree whose admin dir is gone" c-523 6 "git cannot read its worktree"
mkdir -p "$T_TMP/shut/c-524"; seat c-524 "$T_TMP/shut/c-524"; chmod 000 "$T_TMP/shut"
[ "$(id -u)" = 0 ] || refused_alive "13. a worktree behind a directory it cannot enter" c-524 6 "cannot be read"
chmod 755 "$T_TMP/shut"
tree c-525; sha="$(work a.txt six)"; seat c-525 "$W"
( cd "$T_TMP/other" && "${G[@]}" fetch -q "$W" HEAD && "${G[@]}" push -q origin FETCH_HEAD:refs/heads/wip/new )
out="$(close c-525)"; eq "13. CONTROL: a branch pushed from elsewhere, not fetched here, counts: ended (0)" 0 "$?"
tree c-526; seat c-526 "$W"; REAL_GIT="$(command -v git)"; mkdir -p "$T_TMP/gitbin"
printf '#!/usr/bin/env bash\ncase " $* " in *" ls-remote "*) echo late >"%s/late.txt" ;; esac\nexec "%s" "$@"\n' "$W" "$REAL_GIT" >"$T_TMP/gitbin/git"; chmod +x "$T_TMP/gitbin/git"
out="$(PATH="$T_TMP/gitbin:$PATH" close c-526)"; eq "13. a file written while the remote is read is refused (6)" 6 "$?"
has "13. ...the file is named" "late.txt" "$out"

# --- 14. a tmux server is never the top of a seat (R7 W4) --------------------------------------------
S2="$T_TMP/second.sock"
( t_close_fds; exec tmux -S "$S2" -f /dev/null new-session -d -s one "env PIDS='$PIDS' SPOOL_AGENT_ID=c-531 bash '$T_TMP/restore-claude.sh' c-531 c-531" 2>/dev/null )
wait_event 10 test -s "$PIDS/c-531.cli"; tmux -S "$S2" new-window -d -t one "echo \$\$ >'$PIDS/unrelated'; exec sleep 600"
wait_event 10 test -s "$PIDS/unrelated"
srv="$(tmux -S "$S2" display-message -p '#{pid}')"; echo "$srv" >"$PIDS/srv2"
check "14. the server's argv names the seat's launcher" grep -qa 'restore-claude.sh' "/proc/$srv/cmdline"
mkdir -p "$SPOOL_ROOT/c-531/lifetime"; record c-531 "$(pid_of c-531.cli)" "$(start_of "$(pid_of c-531.cli)")" "$T_TMP/plain"
out="$(close c-531)"; eq "14. the seat is ended (0)" 0 "$?"
check "14. ...its CLI is gone" wait_event 10 pid_gone "$(pid_of c-531.cli)"
check "14. ...the tmux server runs on" runs "$srv"
check "14. ...and its unrelated window" runs "$(pid_of unrelated)"

# --- 15. whatever ref holds it (R7 round 2, W1) ------------------------------------------------------
tree c-541; sha="$(work a.txt p1)"; git -C "$W" branch parked-1; git -C "$W" reset -q --hard origin/master; seat c-541 "$W"
refused_alive "15. a commit only a branch of another name holds" c-541 6 "$sha"
tree c-542; sha="$(work a.txt p2)"; git -C "$W" checkout -q -b other origin/master; git -C "$W" branch -m c-542-work parked-2; seat c-542 "$W"
refused_alive "15. the lane's branch, left and renamed" c-542 6 "$sha"
tree c-543; sha="$(work a.txt p3)"; git -C "$W" tag keep-3; git -C "$W" reset -q --hard origin/master; seat c-543 "$W"
refused_alive "15. a commit only a tag holds" c-543 6 "$sha"
tree c-544; sha="$(work a.txt p4)"; git -C "$W" switch -q --orphan empty; seat c-544 "$W"
refused_alive "15. the lane's branch, HEAD on an orphan branch with no commit" c-544 6 "$sha"
tree c-545; echo x >>"$W/f.py"; st="$(git -C "$W" stash create)"; git -C "$W" stash store -m "my save" "$st"; git -C "$W" checkout -q -- .; seat c-545 "$W"
refused_alive "15. a stash whose message names no branch" c-545 6 "stash@{0}"
tree c-546; echo x >>"$W/f.py"; git -C "$W" stash push -q; git -C "$W" branch -m c-546-work renamed; seat c-546 "$W"
refused_alive "15. a stash of a branch renamed since" c-546 6 "stash@{0}"
tree c-547 lane-y lane-y-work; git -C "$W" checkout -q -b theirs; work a.txt p7 >/dev/null; git -C "$W" checkout -q lane-y-work
"${G[@]}" -C "$W" worktree add -q -b c-547-linked "$T_TMP/c-547-linked" origin/master; seat c-547 "$T_TMP/c-547-linked"
out="$(close c-547)"; eq "15. CONTROL: another worktree's unpushed branch does not hold this one: ended (0)" 0 "$?"
tree c-548; work a.txt p8 >/dev/null; git -C "$W" commit -q --amend -m "p8, reworded"; git -C "$W" push -q origin HEAD:refs/heads/wip/p8
work a.txt dropped >/dev/null; git -C "$W" reset -q --hard HEAD~1; seat c-548 "$W"
out="$(close c-548)"; eq "15. CONTROL: a commit amended or reset away, held by no ref, was dropped on purpose: ended (0)" 0 "$?"
tree c-549; seat c-549 "$W"; rm "$W/.git/logs/HEAD"
refused_alive "15. no HEAD log to tell what it worked on" c-549 6 "HEAD log"
tree c-550; mkdir "$W/sub"; echo x >"$W/sub/k"; git -C "$W" add sub; git -C "$W" commit -qm sub; git -C "$W" push -q origin HEAD:refs/heads/wip/sub; echo y >"$W/sub/new"; seat c-550 "$W/sub"
refused_alive "15. the recorded worktree is a subdirectory" c-550 6 "sub/new"

# --- 16. work written while it is closed (R7 round 2, W2) ----------------------------------------------
tree c-551; git -C "$W" checkout -q --detach; echo late >"$W/new.txt"; seat c-551 "$W"
cat >"$T_TMP/gitbin/git" <<X
#!/usr/bin/env bash
case " \$* " in *" stash list "*) [ -e "$T_TMP/late" ] || { : >"$T_TMP/late"; "$REAL_GIT" -C "$W" add new.txt; "$REAL_GIT" -C "$W" commit -qm late; } ;; esac
exec "$REAL_GIT" "\$@"
X
: >"$T_TMP/sent"
out="$(PATH="$T_TMP/gitbin:$PATH" close c-551)"; eq "16. a file committed after the commits were read is refused (6)" 6 "$?"
has "16. ...the commit is named" "$(git -C "$W" rev-parse --short=12 HEAD)" "$out"
check "16. ...its CLI runs on" runs "$(pid_of c-551.cli)"
# A CLI that writes in its last moment, on TERM.
tree c-552; cat >"$T_TMP/last.sh" <<'CLI'
. "$T_STUB_GUARD"
trap 'echo bye >"$1/last.txt"; exit 0' TERM
echo "$$" >"$2"; sleep 600 & wait
CLI
env SPOOL_AGENT_ID=c-552 setsid bash -c 'exec -a claude bash "$@"' _ "$T_TMP/last.sh" "$W" "$PIDS/c-552.cli" </dev/null >/dev/null 2>&1 & disown
wait_event 10 test -s "$PIDS/c-552.cli"; p="$(pid_of c-552.cli)"
mkdir -p "$SPOOL_ROOT/c-552/lifetime"; echo SPL-2 >"$SPOOL_ROOT/c-552/lifetime/issue"; record c-552 "$p" "$(start_of "$p")" "$W"; : >"$T_TMP/sent"; : >"$T_TMP/issue"
out="$(close c-552)"; eq "16. a file written at the very end: exit 6" 6 "$?"
check "16. ...the CLI is gone" wait_event 10 pid_gone "$p"
has "16. ...the file is named, the id not retired" "ended, NOT retired" "$out"; has "16. ...by name" "last.txt" "$out"
check "16. ...its mailbox and record stay" test -d "$SPOOL_ROOT/c-552" -a -e "$SPOOL_ROOT/agents/c-552.json"
check "16. ...its issue stays open" test ! -s "$T_TMP/issue"
has "16. ...the holder is told" "c-552 on this box ran with no tmux window and was ended, but is NOT retired" "$(cat "$T_TMP/sent")"

# --- 17. a launcher deaf to TERM starts the CLI again (note N2), and the bot's id (N3) --------------------
cat >"$T_TMP/restore-claude.sh" <<'SEAT'
#!/usr/bin/env bash
. "$T_STUB_GUARD"
trap "" HUP TERM
for n in cli again; do
  ( trap - TERM; exec setsid bash -c '. "$T_STUB_GUARD"; echo "$$" >"$3/$1.$2"; exec -a claude sleep 601' _ "$2" "$n" "$PIDS" ) && break
done
SEAT
env PIDS="$PIDS" SPOOL_AGENT_ID=c-553 setsid bash "$T_TMP/restore-claude.sh" c-553 c-553 </dev/null >/dev/null 2>&1 & disown
wait_event 10 test -s "$PIDS/c-553.cli"; p="$(pid_of c-553.cli)"; mkdir -p "$SPOOL_ROOT/c-553/lifetime"; record c-553 "$p" "$(start_of "$p")" "$T_TMP/plain"
out="$(close c-553)"; eq "17. the seat is ended (0)" 0 "$?"
check "17. ...the launcher did start the CLI again" test -s "$PIDS/c-553.again"
check "17. ...and that one is ended too" wait_event 10 pid_gone "$(pid_of c-553.again)"
env -u SPOOL_AGENT_ID PIDS="$PIDS" MCP_BOT_AGENT_ID=c-554 setsid bash "$T_TMP/restore-stub.sh" x c-554 </dev/null >/dev/null 2>&1 & disown
wait_event 10 test -s "$PIDS/c-554.cli"; mkdir -p "$SPOOL_ROOT/c-554/lifetime"; record c-554 "$dead" 1 "$T_TMP/plain"
refused_alive "17. a CLI that carries only the bot's id, not in the record" c-554 3 "runs and carries c-554"

# --- 18. the lane's other worktrees (R7 round 3, W1), a dry run writes no ref (N3) --------------------------
wt2() { "${G[@]}" -C "$W" worktree add -q -b "$2" "$T_TMP/$1" origin/master; W2="$T_TMP/$1"; git -C "$W2" config user.name t; git -C "$W2" config user.email t@example.com; }
tree c-561; wt2 elsewhere-1 c-561-p2; echo wip >"$W2/wip.txt"; seat c-561 "$W"
refused_alive "18. an uncommitted file in a second worktree on a branch of the id" c-561 6 "wip.txt"
tree c-562; wt2 c-562-b spl-fix; sha="$(W="$W2" work b.txt q2)"; seat c-562 "$W"
refused_alive "18. an unpushed commit in a second worktree whose path carries the id" c-562 6 "$sha"
tree c-563; wt2 elsewhere-3 c-563-p2; echo x >>"$W2/f.py"; git -C "$W2" stash -q; seat c-563 "$W"
refused_alive "18. a stash made in a second worktree" c-563 6 "stash@{0}"
tree c-564; wt2 elsewhere-4 c-564-p2; echo y >"$W2/y.txt"; git -C "$W2" branch -m c-564-p2 plain-4; seat c-564 "$W"
refused_alive "18. a second worktree whose branch was renamed: found by its HEAD log" c-564 6 "y.txt"
tree c-565; wt2 c-565-ro c-565-ro; chmod 000 "$W2"; seat c-565 "$W"
refused_alive "18. a second worktree it cannot read" c-565 6 "cannot be read"
chmod 755 "$W2"
tree c-566; wt2 c-566-p2 c-566-p2; sha="$(W="$W2" work c.txt q6)"; git -C "$W2" push -q origin HEAD:refs/heads/c-566-p2; seat c-566 "$W"
out="$(close c-566)"; eq "18. CONTROL: a second worktree whose work is on the remote: ended (0)" 0 "$?"
tree c-567; wt2 other-7 other-7; echo z >"$W2/z.txt"; rm -rf "$T_TMP/c-567-gone"; seat c-567 "$W"
out="$(close c-567)"; eq "18. CONTROL: another lane's worktree of the same repository does not hold this one: ended (0)" 0 "$?"
tree c-568; ( cd "$T_TMP/other" && "${G[@]}" commit -q --allow-empty -m "only there" && git push -q origin HEAD:refs/heads/wip/only-there )
seat c-568 "$W"; before="$(git -C "$W" for-each-ref refs/remotes | md5sum)"
out="$(close c-568 --dry-run)"; eq "18. a dry run with a remote head not here: rc 0" 0 "$?"
eq "18. ...writes no ref of the repository" "$before" "$(git -C "$W" for-each-ref refs/remotes | md5sum)"
has "18. ...and says what it did not fetch" "a dry run fetches nothing" "$out"
# The layouts in use on a box: a scratch folder that carries no id, with a branch
# of the id; a session folder named for the lane's worktree, detached; a land tree.
S1="$T_TMP/claude-1004/s/874432227746/scratchpad"; S2="$T_TMP/claude-1004/-opt-csi-csi-spl-wt-c-572/354d2dcc/scratchpad"; mkdir -p "$S1" "$S2"
tree c-571; "${G[@]}" -C "$W" worktree add -q -b c-571-spl1-close "$S1/p2" origin/master; sha="$(W="$S1/p2" work d.txt q71)"; seat c-571 "$W"
refused_alive "18. layout: a scratch folder with no id, a branch of the id, a commit" c-571 6 "$sha"
tree c-572; "${G[@]}" -C "$W" worktree add -q --detach "$S2/head2" origin/master; sha="$(W="$S2/head2" work d.txt q72)"; seat c-572 "$W"
refused_alive "18. layout: a detached tree in the session folder of the lane's worktree" c-572 6 "$sha"
tree c-573; "${G[@]}" -C "$W" worktree add -q -b c-573-spl2-land "$T_TMP/wt/c-573-land" origin/master; echo l >"$T_TMP/wt/c-573-land/l.txt"; seat c-573 "$W"
refused_alive "18. layout: a land tree" c-573 6 "l.txt"
tree c-574; "${G[@]}" -C "$W" worktree add -q -b c-5740-x "$T_TMP/c-5740-x" origin/master; echo n >"$T_TMP/c-5740-x/n.txt"; seat c-574 "$W"
out="$(close c-574)"; eq "18. CONTROL: c-5740's worktree is not c-574's: ended (0)" 0 "$?"

# --- 8. a window of another name, and 9. a tmux that cannot be asked ---------------------------
t_tmux
t_window "renamed by hand" "env PIDS='$PIDS' SPOOL_AGENT_ID=c-508 bash '$T_TMP/restore-stub.sh' c-508 c-508" >/dev/null
wait_event 10 test -s "$PIDS/c-508.cli"
mkdir -p "$SPOOL_ROOT/c-508"; record c-508 "$(pid_of c-508.cli)" "$(start_of "$(pid_of c-508.cli)")" "$T_TMP/plain"
out="$(close c-508)"; eq "8. a seat in a window of another name is refused (3)" 3 "$?"
has "8. ...the window is named" "renamed by hand" "$out"
check "8. ...it runs on" runs "$(pid_of c-508.cli)"
mkdir -p "$T_TMP/bin"; printf '#!/usr/bin/env bash\necho "sudo: a password is required" >&2; exit 1\n' >"$T_TMP/bin/tmux"; chmod +x "$T_TMP/bin/tmux"
out="$(PATH="$T_TMP/bin:$PATH" close c-502)"; eq "9. a tmux that cannot be asked is refused (3)" 3 "$?"
check "9. ...the seat runs on" runs "$(pid_of c-502.cli)"

# --- 10. the reaper names it ----------------------------------------------------------------------
out="$(bash "$T_SCRIPTS/agent-id-reap.sh" 2>&1)"
has "10. agent-id-reap.sh WARNs with the pid" "WARN c-502: runs with no tmux window (pid $(pid_of c-502.cli)" "$out"
has "10. ...and the command" "tmux-close-window.sh --agent c-502 --retire" "$out"
check "10. ...and ends nothing" runs "$(pid_of c-502.cli)"
t_done
