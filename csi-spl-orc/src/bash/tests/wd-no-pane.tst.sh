#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: S10 of spec 093 6.1 (SPL-9090): an agent outside tmux. c-993 on
#          the deb box (2026-12-22, n=1): its pane %2030 closed, its claude
#          pid lived on reparented to pid 1, and the watchdog logged
#          "c-993 OK" every 30 s until 18:21:29Z. Owner rule SPL-8335: no
#          agent runs where the admins cannot see it in tmux.
#   1. s10.sh on context dirs: a claude pid with no pane hits; controls: a
#      pane, no pid, a node job (no harness), a failed list-panes
#   2. one tick after another, in a sandbox (ps, tmux, /proc, spool-send.sh
#      and the takeover are stubs): a claude carrying the id, ppid 1, no
#      window. Tick 1 pending S10 1/2, tick 2 HIT S10 and ONE alarm to the
#      orchestrator (box, pid, id, the retire command), tick 3 no second
#      one; never a takeover, even with a job waiting in its inbox (S1).
#      Controls: the same agent in its window is OK and sends nothing; a
#      tmux list-panes that fails judges no missing pane.
#   Red on origin/master (no s10.sh): 1 "a claude pid with no pane hits",
#   2 "tick 2 HIT S10", "ONE alarm", "wd.c-993 reads HIT S10".
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="$PROJ_ROOT/src/bash/features/watchdog/situations"
T0=1800000000   # 2027-01-15T08:00:00Z

# ---- 1. the script on context dirs -------------------------------------------
ctx() { C="$T/ctx/$1"; rm -rf "$C"; mkdir -p "$C"; echo "$T0" > "$C/now"; echo "${2:-claude}" > "$C/proc_comm"; echo 3600 > "$C/proc_age"; }
run_s() { WD_CTX="$C" bash "$SIT/s10.sh" c-993 "$1" "$2"; }
ctx hit
out="$(run_s 184345 -)"
[[ "$out" == "HIT S10 pid 184345 (claude) carries c-993 and runs in no tmux pane of this box (OS user unknown, up 3600s)" ]] &&
  pass "1 a claude pid with no pane hits S10" || fail "1 a claude pid with no pane hits: '$out'"
out="$(run_s 184345 %2030)"
[[ -z "$out" ]] && pass "1 control: the same pid in a pane is no S10" || fail "1 control pane: '$out'"
out="$(run_s - -)"
[[ -z "$out" ]] && pass "1 control: no pid (a dead seat is S3's) is no S10" || fail "1 control no pid: '$out'"
ctx node node
out="$(run_s 184345 -)"
[[ -z "$out" ]] && pass "1 control: a node job a session left behind is no agent" || fail "1 control node: '$out'"
for c in grok agy qwen vibe; do
  ctx "h-$c" "$c"
  [[ "$(run_s 184345 -)" == "HIT S10 pid 184345 ($c) "* ]] && pass "1 a $c pid with no pane hits S10" || fail "1 $c: '$(run_s 184345 -)'"
done
ctx down; echo 1 > "$C/tmux_down"
out="$(run_s 184345 -)"
[[ -z "$out" ]] && pass "1 control: list-panes failed this tick, no S10" || fail "1 control tmux_down: '$out'"

# ---- 2. ticks ----------------------------------------------------------------
S="$T/spool"; D="$S/dispatch"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$S/peer"
export LOGIN_STATE_DIR="$T/lc"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
printf '#!/usr/bin/env bash\ncat "%s/ps"\n' "$T" > "$T/bin/ps"
cat > "$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
cmd="$1"
[ -e "$T/tmux/down" ] && exit 1
case "$cmd" in
  list-panes) cat "$T/tmux/panes" ;;
  list-clients) : ;;
  capture-pane) cat "$T/tmux/screen" 2>/dev/null ;;
  send-keys) echo "keys $*" >> "$T/tmux/log" ;;
esac
EOF
printf '#!/usr/bin/env bash\necho "send $*" >> "$T/sent"\n' > "$T/bin/send"
printf '#!/usr/bin/env bash\necho "takeover $ID $REASON" >> "$T/takeovers"\n' > "$T/bin/takeover"
printf '#!/usr/bin/env bash\n:\n' > "$T/bin/tr"
chmod +x "$T/bin/"*
export T
reset_box() {
  rm -rf "$D" "$S"/c-* "$T/sent" "$T/takeovers" "$T/proc" "$T/tmux/down"; mkdir -p "$D" "$T/proc" "$S/c-993/inbox"
  : > "$T/tmux/panes"; printf 'idle\n❯ \n' > "$T/tmux/screen"
  # the claude carrying c-993, reparented to pid 1, and its environ
  echo "184345 1 3600 claude" > "$T/ps"
  mkdir -p "$T/proc/184345"; printf 'SPOOL_AGENT_ID=c-993\0' > "$T/proc/184345/environ"
}
wd() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" \
    WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/send" WD_TAKEOVER_CMD="$T/bin/takeover" \
    LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_NOW="$1" WD_TICKS=1 WD_TICK=100 DRY_RUN=0 WD_SCRIPT_TIMEOUT=60 bash -c '
    set -E; trap "echo ERR-TRAP: \$BASH_COMMAND; exit 9" ERR
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    do_spl_watchdog' 2>&1
}
alarms() { cat "$T/sent" 2>/dev/null | grep -c -- "--to orchestrator --kind note --ask blocker --task wd-c-993 " || true; }

reset_box
# a job waits in its inbox 3000 s: S1 would ring and take it over
echo '{"v":1,"kind":"task","from":"c-002","to":"c-993","body":"x"}' > "$S/c-993/inbox/j.json"
touch -d "@$((T0 - 3000))" "$S/c-993/inbox/j.json"
out1="$(wd "$T0")"; s1="$(cat "$T/sent" 2>/dev/null)"; out2="$(wd $((T0 + 30)))"; wd2="$(cat "$D/wd.c-993" 2>/dev/null)"; out3="$(wd $((T0 + 60)))"
grep -q '^c-993 OK (pending S10 1/2: pid 184345 (claude) carries c-993' <<<"$out1" && [[ -z "$s1" ]] &&
  pass "2 tick 1: S10 pending 1/2 holds S1 (no ring, nothing sent)" || fail "2 tick 1: $out1 / sent: $s1"
grep -q '^c-993 HIT S10 pid 184345 (claude) carries c-993 and runs in no tmux pane of this box .* -> report$' <<<"$out2" &&
  pass "2 tick 2 HIT S10, reported" || fail "2 tick 2 HIT S10: $out2"
[[ "$wd2" == "HIT S10 $((T0 + 30))" ]] && pass "2 wd.c-993 reads HIT S10" || fail "2 wd.c-993 reads HIT S10: $wd2"
[[ "$(alarms)" == 1 ]] && grep -q 'WATCHDOG (093 S10): c-993 runs outside tmux on box .*pid 184345.*tmux-close-window.sh --agent c-993 --retire' <<<"$(grep -- "--to orchestrator" "$T/sent")" &&
  pass "2 ONE alarm to the orchestrator names the box, the pid, the id and the retire" || fail "2 ONE alarm: $(cat "$T/sent" 2>/dev/null)"
grep -q '^c-993 HIT S10 .* -> report done 30s ago$' <<<"$out3" && pass "2 tick 3: no second alarm in the episode" || fail "2 tick 3: $out3"
[[ ! -s "$T/takeovers" && ! -s "$T/tmux/log" ]] && pass "2 never a takeover or a key, a job waiting or not" || fail "2 takeover/keys: $(cat "$T/takeovers" "$T/tmux/log" 2>/dev/null)"
grep -q ERR-TRAP <<<"$out1$out2$out3" && fail "2 the ERR trap fired: $out1$out2$out3" || pass "2 the ticks run clean under set -E + ERR trap"

# control: the same claude in its window
reset_box
printf '%%2030\t5000\t$1\tc-993@box1 a lane\tclaude\t@1\n' > "$T/tmux/panes"
echo "5000 1 3600 sh" >> "$T/ps"; sed -i 's/^184345 1 /184345 5000 /' "$T/ps"
out1="$(wd "$T0")"; out2="$(wd $((T0 + 30)))"
grep -q '^c-993 OK' <<<"$out2" && ! grep -q S10 <<<"$out1$out2" && [[ "$(alarms)" == 0 ]] &&
  pass "2 control: the same claude in its pane is OK, nothing sent" || fail "2 control pane: $out1 / $out2 / $(cat "$T/sent" 2>/dev/null)"

# control: list-panes fails (a hung server): no pane is proven gone
reset_box; touch "$T/tmux/down"
out1="$(wd "$T0")"; out2="$(wd $((T0 + 30)))"
! grep -q S10 <<<"$out1$out2" && [[ "$(alarms)" == 0 ]] &&
  pass "2 control: a failed list-panes reports no agent outside tmux" || fail "2 control tmux down: $out1 / $out2"

echo "wd-no-pane: $fails failure(s)"
exit $(( fails > 0 ))
