#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the fork cost of one watchdog tick (SPL-7550). Measured on the
# satellite box, 2026-12-08 (ftrace sched_process_fork, 60 s, n=3): the two
# do_spl_watchdog loops forked 779-848 times a second, half the box; per
# minute ~10.4k grep and ~10.1k sed, nearly all spl_lease_modal_line (S7
# reads every screen line against every dialog regex with a subshell, a
# grep and a sed). One tick of do_spl_watchdog runs here in a sandbox (as
# wd-situations.tst.sh does: a ps stub, a fake /proc, a tmux stub, DRY_RUN=1)
# over 8 agents on the dialog fixtures, with counting shims for the commands
# the per-agent path used to fork first on PATH:
#   1. grep + sed at most 20 per agent (was ~126: the modal line matcher)
#   2. no dirname or basename of the situation scripts: at most 2 per agent
#      (was 19: dirname per script + its lib, basename per script)
#   3. awk at most 25 per agent (was ~35: two per verdict code in the judge)
#   4. the same verdict lines as the shapes they replace: the S7 hits
#      modal=2, modal=1 and modal=0 still read
#   5. control: the shims count (a grep run under them is seen)
# RED on origin/master 7003380a84: grep+sed 1011, dirname+basename 165,
# awk 277 for the 8 agents.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
FX="$TEST_DIR/fixtures/wd-situations"
T0=1800000000
S="$T/spool"; D="$S/dispatch"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$S/peer" "$T/shims"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
printf '#!/usr/bin/env bash\ncat "%s/ps"\n' "$T" > "$T/bin/ps"
cat > "$T/bin/tmux" <<'STUB'
#!/usr/bin/env bash
cmd="$1"; shift; tgt=""
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -F) shift 2 ;; *) shift ;; esac; done
case "$cmd" in
  list-panes) cat "$T/tmux/panes" ;;
  list-clients) cat "$T/tmux/clients" 2>/dev/null ;;
  capture-pane) [ -f "$T/tmux/screen.$tgt" ] || exit 1; cat "$T/tmux/screen.$tgt" ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "send $*" >> "%s/sent"\n' "$T" > "$T/bin/send"
printf '#!/usr/bin/env bash\necho "takeover $ID" >> "%s/takeovers"\n' "$T" > "$T/bin/takeover"
printf '#!/usr/bin/env bash\ncat "%s/tr.$1" 2>/dev/null\n' "$T" > "$T/bin/tr"
chmod +x "$T/bin/"*
export T
: > "$T/ps"; : > "$T/tmux/panes"; : > "$T/tmux/clients"
n=0
for scr in idle working modal-default-mode modal-autocompact modal-mention trust limit-reset s9-unknown-dialog; do
  n=$((n + 1)); id="c-9$(printf %02d "$n")"; pid=$((4000 + n)); sh=$((5000 + n))
  mkdir -p "$S/$id/inbox" "$T/proc/$pid"
  printf '%%%s\t%s\t$1\t%s@box1 a lane\tclaude\t@%s\n' "$n" "$sh" "$id" "$n" >> "$T/tmux/panes"
  printf '%s 1 3600 sh\n%s %s 3600 claude\n' "$sh" "$pid" "$sh" >> "$T/ps"
  cp "$FX/$scr.pane" "$T/tmux/screen.%$n"
  printf 'SPOOL_AGENT_ID=%s\0' "$id" > "$T/proc/$pid/environ"
  echo '{"type":"assistant","timestamp":"2027-01-15T07:59:00Z","message":{"content":[{"type":"text","text":"done"}]}}' > "$T/tr.$pid"
done
# the real tools, not a box's own wrappers earlier on PATH
for b in grep sed awk dirname basename; do
  real="$(PATH=/usr/bin:/bin command -v "$b")" || { fail "no $b in /usr/bin:/bin"; continue; }
  printf '#!/bin/sh\necho %s >>"$FORK_SHIM_LOG"\nexec %s "$@"\n' "$b" "$real" > "$T/shims/$b"
  chmod +x "$T/shims/$b"
done
count() { local c=0 l; while IFS= read -r l; do [[ " $2 " == *" $l "* ]] && c=$((c + 1)); done < "$1"; echo "$c"; }

# 5. control first: a shim that does not count makes every budget below a lie
: > "$T/ctl.log"
echo x | FORK_SHIM_LOG="$T/ctl.log" PATH="$T/shims:$PATH" grep -q x
[[ "$(count "$T/ctl.log" grep)" == 1 ]] && pass "5 control: a grep run under the shims is counted" ||
  fail "5 control: the grep shim counted nothing: the budgets are blind"

wd() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" LOGIN_STATE_DIR="$T/no-login-check" \
    WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/send" WD_TAKEOVER_CMD="$T/bin/takeover" \
    LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_NOW="$1" WD_TICKS=1 WD_TICK=100 DRY_RUN=1 \
    FORK_SHIM_LOG="$2" PATH="$T/shims:$PATH" bash -c '
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    do_spl_watchdog' 2>&1
}
: > "$T/l1"; wd "$T0" "$T/l1" > /dev/null
: > "$T/l2"; out="$(wd "$((T0 + 30))" "$T/l2")"

gs="$(count "$T/l2" "grep sed")"
(( gs <= 20 * n )) && pass "1 grep + sed: $gs for $n agents (<= $((20 * n)))" ||
  fail "1 grep + sed: $gs for $n agents, want <= $((20 * n)) (spl_lease_modal_line forks per screen line?)"
db="$(count "$T/l2" "dirname basename")"
(( db <= 2 * n )) && pass "2 dirname + basename: $db for $n agents (<= $((2 * n)))" ||
  fail "2 dirname + basename: $db for $n agents, want <= $((2 * n)) (the situation scripts' dir and name)"
aw="$(count "$T/l2" awk)"
(( aw <= 25 * n )) && pass "3 awk: $aw for $n agents (<= $((25 * n)))" ||
  fail "3 awk: $aw for $n agents, want <= $((25 * n)) (the judge's two awk per code?)"
grep -q '^c-903 HIT S7 modal=2 cursor=yes Make auto mode your default permission mode?' <<<"$out" &&
  grep -q '^c-904 HIT S7 modal=1 We recommend compacting earlier' <<<"$out" &&
  grep -q '^c-906 HIT S7 modal=0 Do you trust the files' <<<"$out" &&
  [[ "$(grep -c '^c-9[0-9][0-9] ' <<<"$out")" == "$n" ]] &&
  pass "4 the verdicts: one line per agent, S7 modal=2, 1 and 0 still read" || fail "4 verdicts: $out"

[[ $fails -eq 0 ]] && echo "PASS: all wd-fork-budget.tst.sh assertions" || echo "FAIL: $fails wd-fork-budget.tst.sh assertion(s)"
exit $((fails > 0))
