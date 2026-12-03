#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: an orc test that starts a stub hub (a python3 hub.py on loopback)
# leaves no stub running once it ends (SPL-7136). Dozens of orphan
# "python3 -u /tmp/tmp.*/hub.py" stubs ran on with ppid 1 after their tests:
# a SIGKILLed test shell runs no EXIT trap, so its stub outlived it.
# Each test below runs in its own session (setsid, its pid = its process
# group), then the group must hold no stub, on three paths:
#   end   the test runs to its end (its own verdict is not judged here)
#   term  SIGTERM to the test shell once its stub is up (the EXIT trap path)
#   kill  SIGKILL to the test shell once its stub is up (no trap runs: the
#         stub must die with its parent, setpriv --pdeathsig)
# Whatever a case finds left is killed through that case's own group.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
STUB_TESTS="${STUB_LEAK_TESTS:-dev-password-reset invite-e2e join-check peer-poll spl-fleet-desk-box spl-issue-epic-close-probe}"
STUB_RE='/(fake)?hubd?\.py( |$)'

stub_gone() { ! pgrep -g "$1" -f "$STUB_RE" >/dev/null; }
stub_up() { pgrep -g "$1" -f "$STUB_RE" >/dev/null; }

# probe <test> <end|term|kill>: writes "<stubs left> [note]" to $T/res/<test>.<mode>
probe() {
  local t="$1" mode="$2" d="$T/run/$1.$2" pg left note=""
  mkdir -p "$d"
  TMPDIR="$d" setsid bash "$TEST_DIR/$t.tst.sh" </dev/null >"$d.out" 2>&1 &
  pg=$!
  echo "$pg" >"$d.pg"
  if [[ "$mode" != end ]]; then
    if wait_event 60 stub_up "$pg"; then
      kill "-${mode^^}" "$pg" 2>/dev/null
    else
      note="the stub was never seen up"
    fi
  fi
  wait "$pg" 2>/dev/null
  wait_event 5 stub_gone "$pg"
  left=$(pgrep -g "$pg" -f "$STUB_RE" | wc -l)
  kill -KILL -- "-$pg" 2>/dev/null
  echo "$left $note" >"$T/res/$t.$mode"
}
cleanup() {
  local f
  for f in "$T"/run/*.pg; do [[ -f "$f" ]] && kill -KILL -- "-$(cat "$f")" 2>/dev/null; done
  rm -rf "$T"
}
trap cleanup EXIT
mkdir -p "$T/res" "$T/run"

for t in $STUB_TESTS; do
  for mode in end term kill; do probe "$t" "$mode" & done
done
wait

for t in $STUB_TESTS; do
  for mode in end term kill; do
    read -r left note <"$T/res/$t.$mode" || { fail "$t $mode: no result"; continue; }
    if [[ -n "$note" ]]; then fail "$t $mode: $note"
    elif (( left == 0 )); then pass "$t $mode: no stub left"
    else fail "$t $mode: $left stub(s) still running after the test ended"
    fi
  done
done

echo "--- $fails failure(s)"
[[ $fails -eq 0 ]]
