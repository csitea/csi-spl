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
#   1. grep + sed at most 15 per agent (was ~126: the modal line matcher; 20
#      until SPL-9424: 108 for the 8 agents now)
#   2. no dirname or basename of the situation scripts: at most 2 per agent
#      (was 19: dirname per script + its lib, basename per script)
#   3. awk at most 8 per agent (was ~35: two per verdict code in the judge;
#      25 until the Go gather, SPL-8806: 195 for the 8 agents on the bash
#      path, 107 with `spool watchdog gather` doing the file reads; 15 until
#      s9.sh read its three files in one awk, SPL-9424: 51)
#   4. the same verdict lines as the shapes they replace: the S7 hits
#      modal=2, modal=1 and modal=0 still read
#   5. control: the shims count (a grep run under them is seen)
#   6. no cp and no find in the tick: the agents' file reads are the Go
#      gather's (SPL-8806; 24 for the 8 agents on the bash path)
#   7. control: the same tick on the bash path (WD_GO_GATHER=0) breaks 3 and 6
#   8. bash + jq at most 12 per agent: the situation scripts share one bash and
#      one read of the heartbeat and transcript (run-situations.sh, SPL-9424:
#      85 for the 8 agents, 164 with one bash per script)
#   9. control: the same tick with WD_ONE_PROC=0 breaks 8
# RED on origin/master 7003380a84: grep+sed 1011, dirname+basename 165,
# awk 277 for the 8 agents. 3 and 6 RED on f1dea2eff0 (no Go gather): awk
# 195, cp + find 24.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
export GOFLAGS=-mod=mod GOPROXY=off GOSUMDB=off GOTOOLCHAIN=local
# shellcheck source=../../../../csi-spl-api/src/bash/use-go-toolchain.sh
source "$APP_ROOT/csi-spl-api/src/bash/use-go-toolchain.sh"
spl_export_go_path || { echo "FAIL: no go toolchain"; exit 1; }
(cd "$APP_ROOT/csi-spl-api/src/go/spool-hub-api" && go build -o "$T/spool-bin" ./cmd/spool) || { echo "FAIL: spool build"; exit 1; }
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
for b in grep sed awk dirname basename cp find bash jq; do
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
    SPOOL_BIN="$T/spool-bin" WD_GO_GATHER="${WD_GO_GATHER:-1}" WD_ONE_PROC="${WD_ONE_PROC:-1}" \
    FORK_SHIM_LOG="$2" PATH="$T/shims:$PATH" bash -c '
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    do_spl_watchdog' 2>&1
}
: > "$T/l1"; wd "$T0" "$T/l1" > /dev/null
: > "$T/l2"; out="$(wd "$((T0 + 30))" "$T/l2")"

gs="$(count "$T/l2" "grep sed")"
(( gs <= 15 * n )) && pass "1 grep + sed: $gs for $n agents (<= $((15 * n)))" ||
  fail "1 grep + sed: $gs for $n agents, want <= $((15 * n)) (spl_lease_modal_line forks per screen line?)"
db="$(count "$T/l2" "dirname basename")"
(( db <= 2 * n )) && pass "2 dirname + basename: $db for $n agents (<= $((2 * n)))" ||
  fail "2 dirname + basename: $db for $n agents, want <= $((2 * n)) (the situation scripts' dir and name)"
aw="$(count "$T/l2" awk)"
(( aw <= 8 * n )) && pass "3 awk: $aw for $n agents (<= $((8 * n)))" ||
  fail "3 awk: $aw for $n agents, want <= $((8 * n)) (the judge's two awk per code? the bash gather?)"
grep -q '^c-903 HIT S7 modal=2 cursor=yes Make auto mode your default permission mode?' <<<"$out" &&
  grep -q '^c-904 HIT S7 modal=1 We recommend compacting earlier' <<<"$out" &&
  grep -q '^c-906 HIT S7 modal=0 Do you trust the files' <<<"$out" &&
  [[ "$(grep -c '^c-9[0-9][0-9] ' <<<"$out")" == "$n" ]] &&
  pass "4 the verdicts: one line per agent, S7 modal=2, 1 and 0 still read" || fail "4 verdicts: $out"

cf="$(count "$T/l2" "cp find")"
(( cf == 0 )) && pass "6 cp + find: 0 for $n agents (the Go gather reads the files)" ||
  fail "6 cp + find: $cf for $n agents, want 0 (spl_wd_gather_files ran in bash: no spool watchdog gather?)"

# 7. control: the bash path breaks budgets 3 and 6, so they measure the Go gather
: > "$T/l3"; WD_GO_GATHER=0 wd "$((T0 + 60))" "$T/l3" > /dev/null
aw3="$(count "$T/l3" awk)"; cf3="$(count "$T/l3" "cp find")"
(( aw3 > 8 * n && cf3 > 0 )) && pass "7 control: the bash path breaks them (awk $aw3, cp + find $cf3)" ||
  fail "7 control: the bash path passes the budgets (awk $aw3, cp + find $cf3): they do not see the Go gather"

bj="$(count "$T/l2" "bash jq")"
(( bj <= 12 * n )) && pass "8 bash + jq: $bj for $n agents (<= $((12 * n)))" ||
  fail "8 bash + jq: $bj for $n agents, want <= $((12 * n)) (one bash per situation script? run-situations.sh not used?)"
: > "$T/l4"; WD_ONE_PROC=0 wd "$((T0 + 90))" "$T/l4" > /dev/null
bj4="$(count "$T/l4" "bash jq")"
(( bj4 > 12 * n )) && pass "9 control: one bash per script breaks it ($bj4)" ||
  fail "9 control: one bash per script passes budget 8 ($bj4): it does not see the scripts' processes"

[[ $fails -eq 0 ]] && echo "PASS: all wd-fork-budget.tst.sh assertions" || echo "FAIL: $fails wd-fork-budget.tst.sh assertion(s)"
exit $((fails > 0))
