#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: part of wd-situations.tst.sh (split SPL-9086, so no file costs
#          over ~120 s): the box watchdog of spec 093 section 6, cases 12..16
#          under their old numbers. The preamble, the context helpers of
#          sections 1 + 2 (ctx, hb, run_s, hit, nohit, MF, calls) and the
#          watchdog sandbox of section 3..7 (stubs, agent, wd, settle) are
#          copied from wd-situations.tst.sh, whose header says how the
#          sandbox works (stubs that log, the clock LEASE_NOW, the ERR trap).
#  12. a claude usage limit with no Stop (c-817 / c-001, 2026-10-10, n=2,
#      both taken over as S1 at the 12:20Z reset): (a) the fixture transcript
#      -> the hook's UserPromptSubmit sets api_error -> the verdict is S2
#      kind=limit with the reset 12:20Z, no restart, ONE blocker, also with no
#      banner on the pane; control: a good reply after it is OK; (b) a limit
#      read from the pane only, whose banner goes at the reset: S1 holds (no
#      ring before reset + 120 s, a ring after, no takeover before
#      2 x WD_JOB_WAIT past it); control: past that the takeover comes back
#  13. a stale limit stamp (SPL-5617, sat 2026-11-14, n=9 seats: stamps for
#      11-19, login-check's probe ok at 18:22Z): (a) a dead seat (shell, no
#      harness) with the old banner is restarted (S3) once the box's probe
#      says ok since the stamp; control: probe limited, it waits; (b) a
#      resumed session's old limit error before its SessionStart: no S2, no
#      stamp; control: no SessionStart, S2 + stamp; (c) S1: a stamp older
#      than the harness process, or one the probe said ok after, excuses
#      nothing; control: a stamp of this process, probe limited, excuses;
#      (d) the lease reads no limit from a stamp the probe said ok after;
#      control: probe limited. Red on origin/master: (a), (b), (c), (d)
#  15. the broadcast wave (SPL-8281, 2026-12-16 19:22Z: one kind=task sent to
#      69 lanes, S1 restarted 11 of one box): the owner's 7 cases, each a real
#      tick on a lane whose last progress is 3600 s old. (1) the wave copy
#      alone: no HIT; (2) a task to this lane alone, with and without a wave
#      copy beside it: HIT on that task; (3) 4 copies: HIT; (4) one opening
#      and task_id, 5 bodies: HIT; (5) the other 4 got it as a note: HIT;
#      (6) 5 different files: HIT on each lane; (7) the 5 sends on 5 days:
#      HIT, control: 480 s apart at most: no HIT; 1750 s in total, each send
#      within 900 s of this lane's copy: HIT, control: 900 s in total: no HIT.
#      Red on origin/master: (1), (2) beside a wave copy, (7) control; red on
#      82bc787b9: (7) 1750 s in total
#  16. a spawn-remote request (SPL-8883; deb 2026-12-13, c-001's inbox held a
#      kind=task "spawn-request v1" for spawn-remote.sh --serve, and S1 said
#      takeover every tick from age 610 s on): one dry tick on a lane whose
#      last progress is 3600 s old. (1) a spawn-request alone, 610 s unread:
#      no HIT; (2) the same behind a relayed "from_agent:" line, and each of
#      spawn-cancel, issue-request and restore-request v1: no HIT; (3) a task
#      to the lane beside an older spawn-request: HIT on the task; control:
#      a task whose body names "spawn-request v1" on its second line: HIT.
#      Red on origin/master: (1), (2), (3)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
SIT="$PROJ_ROOT/src/bash/features/watchdog/situations"
FX="$TEST_DIR/fixtures/wd-situations"
T0=1800000000   # 2027-01-15T08:00:00Z
iso() { date -u -d "@$1" +%FT%TZ; }

# ---- 1 + 2: the scripts on context dirs ---------------------------------------
# ctx <name>: a fresh context dir at T0; then write its files
ctx() { C="$T/ctx/$1"; rm -rf "$C"; mkdir -p "$C"; echo "$T0" > "$C/now"; }
hb() {  # hb <state> <progress age> [jq extra] [ts age]: a heartbeat.json in $C, pid = run_s's 4242
  jq -n --arg st "$1" --arg p "$(iso $((T0 - $2)))" --arg ts "$(iso $((T0 - ${4:-0})))" \
    "{v: 1, id: \"c-900\", pid: 4242, state: \$st, ts: \$ts, progress_ts: \$p, tool: null, tool_since: null, api_error: null, calls: []} ${3:-}" \
    > "$C/heartbeat"
}
run_s() { WD_CTX="$C" bash "$SIT/$1.sh" "${2:-c-900}" "${3:-4242}" "${4:-%9}"; }
hit() {  # hit <desc> <script> [args]: the script prints HIT
  local out; out="$(run_s "${@:2}")"
  if [[ "$out" == "HIT ${2^^} "* ]]; then pass "$1"; else fail "$1 (got: '$out')"; fi
}
nohit() {
  local out; out="$(run_s "${@:2}")"
  if [[ -z "$out" ]]; then pass "$1"; else fail "$1 (got: '$out')"; fi
}

calls() { jq -nc --argjson n "$1" --argjson m "$2" '[range(0; $m) | {sig: "aa11", res: "x1", ts: "2027-01-15T07:5\(.)"}] + [range(0; $n) | {sig: "bb22", res: "y2", ts: "2027-01-15T07:59:0\(.)"}]'; }

# ---- 3..7: the watchdog -----------------------------------------------------------
S="$T/spool"; D="$S/dispatch"
mkdir -p "$T/bin" "$T/proc" "$T/tmux" "$D" "$S/peer"
# login-check's probe of this sandbox (none unless a case writes one): never the box's
export LOGIN_STATE_DIR="$T/lc"
printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" > "$S/box.env"
# ps: "$T/ps" lines "pid ppid etimes comm"
printf '#!/usr/bin/env bash\ncat "%s/ps"\n' "$T" > "$T/bin/ps"
# tmux: panes "$T/tmux/panes" as "<pane>\t<pane_pid>\t<session>\t<window>\t<fg>";
# screens "$T/tmux/screen.<pane>"; input "$T/tmux/input.<pane>"; keys logged
cat > "$T/bin/tmux" <<'EOF'
#!/usr/bin/env bash
P="$T/tmux/panes"; cmd="$1"; shift; tgt="" esc=0
while [ $# -gt 0 ]; do case "$1" in -t) tgt="$2"; shift 2 ;; -e) esc=1; shift ;; -F) shift 2 ;; -a|-p) shift ;; *) a="$1"; shift ;; esac; done
case "$cmd" in
  list-panes) cat "$P" ;;
  list-clients) cat "$T/tmux/clients" 2>/dev/null ;;
  capture-pane) [ -f "$T/tmux/screen.$tgt" ] || exit 1; cat "$T/tmux/screen.$tgt"
    if [ "$esc" = 1 ]; then printf '────────\n❯ %s\n────────\n' "$(cat "$T/tmux/input.$tgt" 2>/dev/null)"; fi ;;
  send-keys) echo "keys $tgt $a" >> "$T/tmux/log"
    if [ -f "$T/tmux/screen.$tgt.$a" ]; then cp "$T/tmux/screen.$tgt.$a" "$T/tmux/screen.$tgt"; fi ;;
esac
EOF
cat > "$T/bin/send" <<'EOF'
#!/usr/bin/env bash
echo "send $*" >> "$T/sent"
EOF
# the pane tty's stty -a (ROTATE_TTY_MODE): tty.<pane> when set, else raw as
# the CLI sets it
cat > "$T/bin/ttymode" <<'EOF'
#!/usr/bin/env bash
cat "$T/tmux/tty.$1" 2>/dev/null || echo 'speed 38400 baud; line = 0; -isig -icanon -echo'
EOF
# the takeover: sleeps $T/takeover.slow s (default WD_TST_TAKEOVER_SLOW, 0),
# then its writes; the last line, takeovers.done, is the signal settle() waits
# on. WD_TST_TAKEOVER_SLOW=3 bash wd-situations.tst.sh: every takeover slow
cat > "$T/bin/takeover" <<'EOF'
#!/usr/bin/env bash
sleep "$(cat "$T/takeover.slow" 2>/dev/null || echo "${WD_TST_TAKEOVER_SLOW:-0}")"
echo "takeover $ID $REASON" >> "$T/takeovers"
mkdir -p "$SPOOL_ROOT/$ID/lifetime"; echo "$LEASE_NOW $CAUSE" >> "$SPOOL_ROOT/$ID/lifetime/restarts"
echo "$ID" >> "$T/takeovers.done"
EOF
chmod +x "$T/bin/"*
export T
proc() {  # proc <pid> <id> [comm]: a live process carrying SPOOL_AGENT_ID=<id>
  mkdir -p "$T/proc/$1"; printf 'SPOOL_AGENT_ID=%s\0' "$2" > "$T/proc/$1/environ"
}
# reset_box settles first: a takeover still in flight from the case before
# would write its lines into this case's fresh files (SPL-5341 R7 B1)
reset_box() {
  settle
  unset NOW
  rm -rf "$D" "$S"/c-* "$T/sent" "$T/takeovers" "$T/takeovers.done" "$T/takeover.slow" "$T/tmux/log" "$T/proc"; mkdir -p "$D" "$T/proc"; rm -f "$T/tmux/screen."*
  : > "$T/ps"; : > "$T/tmux/panes"; : > "$T/tmux/clients"
}
# agent <id> <pane> <pid|-> [comm] [age] [screen]: a window, maybe a process
agent() {
  local id="$1" pane="$2" pid="$3" comm="${4:-claude}" age="${5:-3600}" scr="${6:-$FX/idle.pane}" shellpid
  shellpid=$(( ${pane#%} + 5000 ))
  mkdir -p "$S/$id/inbox"
  printf '%s\t%s\t$1\t%s@box1 a lane\t%s\n' "$pane" "$shellpid" "$id" "sh" >> "$T/tmux/panes"
  echo "$shellpid 1 $age sh" >> "$T/ps"
  cp "$scr" "$T/tmux/screen.$pane"
  if [[ "$pid" != - ]]; then echo "$pid $shellpid $age $comm" >> "$T/ps"; proc "$pid" "$id"; fi
}
transcript_stub() { printf '#!/usr/bin/env bash\ncat "%s/tr.$1" 2>/dev/null\n' "$T" > "$T/bin/tr"; chmod +x "$T/bin/tr"; }
transcript_stub
# wd: one tick of do_spl_watchdog under ./run's set -E + ERR trap. Each
# situation script gets WD_SCRIPT_TIMEOUT 60 s here (live: 5): under load
# (~130) a killed s7.sh hit nothing, which ended the S7 episode and its flags
# (spl_wd_episodes_end), so "4 S7 60" read "c-915 OK" and "4 S7 310" took over
# again (SPL-5341). A case that tests the timeout sets its own.
wd() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" \
    WD_PS_CMD="$T/bin/ps" ROTATE_TMUX="$T/bin/tmux" ROTATE_TTY_MODE="$T/bin/ttymode" WD_SEND="$T/bin/send" WD_TAKEOVER_CMD="$T/bin/takeover" \
    LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_NOW="${NOW:-$T0}" WD_TICKS=1 WD_TICK="${TICK:-100}" DRY_RUN="${DRY:-0}" \
    WD_SCRIPT_TIMEOUT="${WD_SCRIPT_TIMEOUT:-60}" bash -c '
    set -E; trap "echo ERR-TRAP: \$BASH_COMMAND; exit 9" ERR
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-wd-hold.func.sh"
    do_spl_watchdog' 2>&1 | tee -a "$T/all.out"
}
# settle: wait until every takeover the watchdog started (a "TAKEOVER <id>"
# line in wd.log, written before the detached start) has finished (its line in
# takeovers.done), per id, not a fixed time: under load a takeover outlived the
# old 2 s cap (SPL-5341). No takeover started: returns at once (SETTLE_PASSES,
# the passes it waited, is 0). Hung: fails after SETTLE_MAX s (60).
settle() {
  local i id left started done_n
  for (( i = 0; i < ${SETTLE_MAX:-60} * 10; i++ )); do
    left=""
    for id in $(grep -o ' TAKEOVER [^ ]*' "$D/wd.log" 2>/dev/null | sort -u | cut -d' ' -f3); do
      started="$(grep -c " TAKEOVER $id " "$D/wd.log" 2>/dev/null)"; done_n="$(grep -cx -- "$id" "$T/takeovers.done" 2>/dev/null)"
      (( ${started:-0} > ${done_n:-0} )) && left+="$id "
    done
    # shellcheck disable=SC2034 # settle is copied whole; only wd-situations.tst.sh reads it
    SETTLE_PASSES=$i
    [[ -z "$left" ]] && return 0
    sleep 0.1
  done
  fail "settle: takeover(s) of ${left% } started, not finished after ${SETTLE_MAX:-60} s"
}


# limit_pane, at, wakes: from wd-situations-stuck.tst.sh case 11
limit_pane() { printf '● Routed.\n\n  ⎿  Usage limit reached · %s\n\n────\n❯ %s\n────\n' "$1" "${2:-}" > "$T/limit.pane"; }
# at <epoch>: a tick at <epoch> of a loop that ticked all along (no resume grace)
at() { mkdir -p "$D/wd"; echo $(( $1 - 30 )) > "$D/wd/last.tick"; NOW=$1 wd; }
wakes() { cat "$T/sent" 2>/dev/null | grep -c -- "--poke-only --from .* --to $1\$" || true; }

# 12. a claude usage limit (no Stop): wait for the reset, never restart
LIMTR="$FX/limit-session.jsonl"
U0="$(date -u -d 2026-10-10T12:20:00Z +%s)"; UJ="$(date -u -d 2026-10-10T11:24:18Z +%s)"
ujob() {  # ujob <id>: m-819's result, unread since 11:24:18Z (the c-817 inbox file)
  echo '{"v":1,"kind":"result","from":"m-819","to":"'"$1"'","body":"done"}' > "$S/$1/inbox/r.json"; touch -d "@$UJ" "$S/$1/inbox/r.json"
}
uhook() {  # uhook <id> <pid> <event> <epoch> <payload>: the real hook writes <id>'s heartbeat
  env SPOOL_ROOT="$S" SPOOL_AGENT_ID="$1" SPOOL_HARNESS=claude HOOK_PID="$2" HOOK_NOW="$4" SPOOL_TEST=1 \
    bash "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-agent-hook.sh" "$3" <<<"$5" >/dev/null
}
reset_box; rm -f "$T/tmux/input."*; agent c-983 %1 4083 claude 7200 "$FX/idle.pane"; cp "$LIMTR" "$T/tr.4083"; ujob c-983
uhook c-983 4083 PostToolUse "$(date -u -d 2026-10-10T11:23:40Z +%s)" '{"tool_name":"Bash"}'
uhook c-983 4083 UserPromptSubmit "$(date -u -d 2026-10-10T11:54:20Z +%s)" "{\"transcript_path\":\"$LIMTR\"}"
[[ "$(jq -r .api_error "$S/c-983/heartbeat.json")" == "You've hit your session limit · resets 3:20pm (Europe/Helsinki)" ]] &&
  pass "12 (a) the fixture transcript: the poke's UserPromptSubmit sets api_error (no Stop)" || fail "12 (a) hook: $(cat "$S/c-983/heartbeat.json")"
for n in $((UJ + 30)) $((UJ + 60)); do out="$(at "$n")"; done; settle
grep -q "c-983 HIT S2 kind=limit transcript: You've hit your session limit · resets 3:20pm (Europe/Helsinki) -> not able until the reset 2026-10-10T12:20:00Z + 120s; no restart; blocker$" <<<"$out" &&
  [[ "$(cat "$D/wd/c-983.ep.S2.reset")" == "$U0" ]] && pass "12 (a) verdict S2 kind=limit from the transcript, no banner on the pane: waits for the reset 12:20Z" || fail "12 (a) verdict: $out"
for n in $((UJ + 1800)) $((U0 + 60)); do out="$(at "$n")"; done; settle
[[ ! -s "$T/takeovers" ]] && [[ "$(wakes c-983)" == 0 ]] && grep -q 'c-983 HIT S2 kind=limit .*no restart; blocker done ' <<<"$out" &&
  [[ "$(grep -c -- '--kind note --ask blocker --task wd-c-983 --body WATCHDOG (093 S2 kind=limit): c-983 is on its usage limit until 2026-10-10T12:20:00Z' "$T/sent")" == 1 ]] &&
  pass "12 (a) 56 min on the limit with its job unread: no restart, no wake, ONE blocker naming the reset" || fail "12 (a) no restart: $out / $(cat "$T/takeovers" "$T/sent" 2>/dev/null)"
printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"back"}]}}\n' "$(iso $((U0 + 70)))" >> "$T/tr.4083"
uhook c-983 4083 Stop $((U0 + 71)) "{\"transcript_path\":\"$T/tr.4083\"}"
out="$(at $((U0 + 80)))"; settle
grep -q '^c-983 OK' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "12 (a) control: a good reply (and its Stop) after the reset: OK" || fail "12 (a) control: $out"
# (b) a limit read from the pane only (no transcript, no api_error): the banner goes at the reset
reset_box; limit_pane 'resets 3:20pm (Europe/Helsinki)'; agent c-984 %1 4084 claude 7200 "$T/limit.pane"; ujob c-984
uhook c-984 4084 PostToolUse "$(date -u -d 2026-10-10T11:23:40Z +%s)" '{"tool_name":"Bash"}'
for n in $((UJ + 30)) $((UJ + 60)) $((U0 - 30)); do out="$(at "$n")"; done
grep -q 'c-984 HIT S2 kind=limit pane: .*not able until the reset 2026-10-10T12:20:00Z' <<<"$out" || fail "12 (b) setup: $out"
cp "$FX/idle.pane" "$T/tmux/screen.%1"
out="$(at $((U0 + 60)))"; settle
[[ ! -s "$T/takeovers" ]] && [[ "$(wakes c-984)" == 0 ]] && grep -q 'c-984 HIT S1 age=.* -> on its usage limit until 2026-10-10T12:20:00Z + 120s: no ring, no restart$' <<<"$out" &&
  pass "12 (b) the banner gone at reset + 60 s, job aged across the limit: S1 holds (the 12:21Z takeovers)" || fail "12 (b) hold: $out / $(cat "$T/takeovers" 2>/dev/null)"
out="$(at $((U0 + 130)))"; settle
[[ ! -s "$T/takeovers" ]] && [[ "$(wakes c-984)" == 1 ]] && grep -q 'c-984 HIT S1 .*-> usage limit ended 10s ago, waits from then: ring, no takeover before 240s$' <<<"$out" &&
  pass "12 (b) reset + 130 s: one ring, no takeover" || fail "12 (b) ring: $out"
out="$(at $((U0 + 300)))"; settle
[[ ! -s "$T/takeovers" ]] && grep -q 'c-984 HIT S1 .*ring done ' <<<"$out" && pass "12 (b) reset + 300 s: still no takeover" || fail "12 (b) 300: $out"
out="$(at $((U0 + 361)))"; settle
grep -qx 'takeover c-984 S1' "$T/takeovers" && pass "12 (b) control: 2 x WD_JOB_WAIT past reset + grace, no progress: the takeover comes back" || fail "12 (b) control: $out / $(cat "$T/takeovers" 2>/dev/null)"

# 13. a stale limit marker (SPL-5617; sat 2026-11-14, n=9 seats): the S2
# stamps said 11-19, login-check's probe said ok at 18:22Z. The clock is T0
# + n (the probe is compared with the stamps' real mtime: T0 is after it).
LR13="$(date -u -d 2027-01-19T09:00:00Z +%s)"
lprobe() { mkdir -p "$LOGIN_STATE_DIR"; echo "$1 $2 probe" > "$LOGIN_STATE_DIR/probe"; }   # lprobe <epoch> <verdict>
wlimit_pane() { printf "● Waiting on the deploy.\n\n  ⎿  You've hit your weekly limit · resets Jan 19, 9am (UTC)\n\n────\n❯ \n────\n" > "$T/limit.pane"; }
# (a) a dead seat (its pane on a shell, no harness) with the old banner on
# screen: S3 and S2 kind=limit hit together. Control: the probe limited, the
# seat waits for the reset; then the probe ok since the stamp: S3 restarts it
reset_box; rm -f "$LOGIN_STATE_DIR/probe"; wlimit_pane; agent c-985 %1 - claude 3600 "$T/limit.pane"
for n in 0 30; do out="$(at $((T0 + n)))"; done; settle
grep -q 'c-985 HIT S2 kind=limit pane: .*not able until the reset 2027-01-19T09:00:00Z' <<<"$out" && [[ -e "$D/wd/c-985.ep.S2.reset" ]] ||
  fail "13 (a) setup: $out"
lprobe $((T0 + 40)) limited
out="$(at $((T0 + 60)))"; settle
[[ ! -s "$T/takeovers" ]] && grep -q 'c-985 HIT S2 kind=limit .*not able until the reset' <<<"$out" &&
  pass "13 (a) control: stale banner + no harness, the box's probe limited: S2 waits for the reset, no restart" || fail "13 (a) control: $out / $(cat "$T/takeovers" 2>/dev/null)"
lprobe $((T0 + 70)) ok
out="$(at $((T0 + 90)))"; settle
grep -qx 'takeover c-985 S3' "$T/takeovers" && grep -q 'c-985 HIT S3 limit over (login probe ok) and no harness: ' <<<"$out" &&
  pass "13 (a) the probe ok since the stamp, the reset 4 days away: the dead seat is restarted (S3)" || fail "13 (a): $out / $(cat "$T/takeovers" 2>/dev/null)"
# (b) a resumed session: its transcript's old limit error comes before its
# SessionStart, the resume prompt's UserPromptSubmit re-reads it into
# api_error, the old banner is still on the pane: no S2, no stamp. Control:
# the same without the SessionStart entry hits S2 and writes the stamp
for v in resumed plain; do
  reset_box; rm -f "$LOGIN_STATE_DIR/probe"; wlimit_pane; agent c-986 %1 4086 claude 600 "$T/limit.pane"
  if [[ "$v" == resumed ]]; then cp "$FX/limit-resumed.jsonl" "$T/tr.4086"; else grep -v SessionStart "$FX/limit-resumed.jsonl" > "$T/tr.4086"; fi
  uhook c-986 4086 UserPromptSubmit $((T0 - 5)) "{\"transcript_path\":\"$T/tr.4086\"}"
  [[ -n "$(jq -r '.api_error // empty' "$S/c-986/heartbeat.json")" ]] || fail "13 (b) $v setup: the hook set no api_error"
  for n in 0 30 60; do out="$(at $((T0 + n)))"; done; settle
  if [[ "$v" == resumed ]]; then
    ! grep -q 'c-986 HIT S2' <<<"$out" && [[ ! -e "$D/wd/c-986.limit" && ! -s "$D/wd/ctx/c-986/out.s2" ]] &&
      pass "13 (b) a resumed session's old limit error (before its SessionStart): no S2, no limit stamp" || fail "13 (b): $out / $(cat "$D/wd/c-986.limit" 2>/dev/null)"
  else
    grep -q "c-986 HIT S2 kind=limit transcript: You've hit your weekly limit" <<<"$out" && [[ -s "$D/wd/c-986.limit" ]] &&
      pass "13 (b) control: the same error with no SessionStart after it: S2 kind=limit, stamp written" || fail "13 (b) control: $out"
  fi
done
# (c) S1 and the stamp (the addendum, c-001@sat 2026-11-14 07:21Z): a job
# unread 300 s, the stamp's reset 4 days away. A stamp older than the harness
# process, or one the probe said ok after, excuses nothing (S1 takes over at
# 2 x WD_JOB_WAIT). Control: a stamp of this process, probe limited: excused
s1stamp() {  # s1stamp <id> <pid> <stamp age s>: a live idle seat, its job unread 300 s, a stamp
  reset_box; agent "$1" %1 "$2" claude 600 "$FX/idle.pane"
  uhook "$1" "$2" PostToolUse $((T0 - 900)) '{"tool_name":"Bash"}'
  echo '{"v":1,"kind":"task","from":"c-002","to":"'"$1"'","body":"go"}' > "$S/$1/inbox/r.json"; touch -d "@$((T0 - 300))" "$S/$1/inbox/r.json"
  mkdir -p "$D/wd"; echo "$LR13" > "$D/wd/$1.limit"; touch -d "@$((T0 - $3))" "$D/wd/$1.limit"
}
s1stamp c-987 4087 3600; lprobe $((T0 - 30)) limited
out="$(at "$T0")"; settle
grep -qx 'takeover c-987 S1' "$T/takeovers" && ! grep -q 'c-987 .*on its usage limit' <<<"$out" &&
  pass "13 (c) a stamp older than the harness process (restarted since): no S1 excuse, the takeover" || fail "13 (c) old stamp: $out / $(cat "$T/takeovers" 2>/dev/null)"
s1stamp c-988 4088 300; lprobe $((T0 - 30)) limited
out="$(at "$T0")"; settle
[[ ! -s "$T/takeovers" ]] && grep -q 'c-988 HIT S1 age=300 .*-> on its usage limit until 2027-01-19T09:00:00Z + 120s: no ring, no restart$' <<<"$out" &&
  pass "13 (c) control: a stamp of this session, the probe limited: S1 still excused" || fail "13 (c) control: $out / $(cat "$T/takeovers" 2>/dev/null)"
s1stamp c-989 4089 300; lprobe $((T0 - 30)) ok
out="$(at "$T0")"; settle
grep -qx 'takeover c-989 S1' "$T/takeovers" && ! grep -q 'c-989 .*on its usage limit' <<<"$out" &&
  pass "13 (c) the same stamp, the probe ok since it: no S1 excuse, the takeover" || fail "13 (c) probe ok: $out / $(cat "$T/takeovers" 2>/dev/null)"
# (d) the lease reads the same stamp (spl_fleet_seat_limit, the limit
# handoff): a stamp the probe said ok after is no limit. Control: probe limited
lease_limit() {
  env SPOOL_ROOT="$S" LEASE_DIR="$D" LEASE_NOW="$T0" LOGIN_STATE_DIR="$LOGIN_STATE_DIR" bash -c '
    source "'"$PROJ_ROOT"'/src/bash/run/spl-dispatch-lease.func.sh"
    spl_fleet_seat_limit c-990 "$LEASE_NOW"; echo "rc=$?"'
}
reset_box; mkdir -p "$D/wd"; echo "wd S2: HIT 5s ago" > "$D/able.c-990"; echo "$LR13" > "$D/wd/c-990.limit"; touch -d "@$((T0 - 600))" "$D/wd/c-990.limit"
lprobe $((T0 - 30)) limited
[[ "$(lease_limit)" == "$LR13"$'\n'"rc=0" ]] && pass "13 (d) control: the lease reads the stamp as a limit while the probe says limited" || fail "13 (d) control: $(lease_limit)"
lprobe $((T0 - 30)) ok
[[ "$(lease_limit)" == "rc=1" ]] && pass "13 (d) the probe ok since the stamp: the lease reads no limit (no handoff, no NO-LOCAL on it)" || fail "13 (d): $(lease_limit)"

# 14. SPL-7645: S6 clears a folded "[Pasted text #1 +2 lines]" from OUR own
# poke (matched via .poke-lock/pane-<key>.last) and re-pokes; never clears a
# human paste with no matching last_poke.
reset_box; rm -rf "$S/.poke-lock" "$T/tmux/input."*
agent c-991 %1 4091 claude 3600 "$FX/idle.pane"
jq -n --arg p "$(iso $((T0 - 400)))" '{v: 1, id: "c-991", pid: 4091, harness: "claude", state: "idle", ts: $p, progress_ts: $p, turn_since: $p, calls: []}' > "$S/c-991/heartbeat.json"
echo '[Pasted text #1 +2 lines]' > "$T/tmux/input.%1"
mkdir -p "$S/.poke-lock"
printf '%s\t%s\t%s\t%s\t%s\n' "$((T0 - 10))" c-991 %1 240 keys > "$S/.poke-lock/pane-_1.last"
at "$T0" >/dev/null
out="$(at $((T0 + 150)))"
grep -q '^c-991 HIT S6 poke=1 .*-> repoke$' <<<"$out" && grep -qx 'keys %1 C-c' "$T/tmux/log" && [[ "$(wakes c-991)" == 1 ]] &&
  pass "14 SPL-7645: S6 clears our folded paste (C-c) and re-pokes" || fail "14 folded repoke: $out / $(cat "$T/tmux/log" 2>/dev/null) / $(cat "$T/sent" 2>/dev/null)"
# Control: identical folded paste with NO matching last_poke (human) is left alone.
reset_box; rm -rf "$S/.poke-lock" "$T/tmux/input."*
agent c-992 %2 4092 claude 3600 "$FX/idle.pane"
jq -n --arg p "$(iso $((T0 - 400)))" '{v: 1, id: "c-992", pid: 4092, harness: "claude", state: "idle", ts: $p, progress_ts: $p, turn_since: $p, calls: []}' > "$S/c-992/heartbeat.json"
echo '[Pasted text #1 +2 lines]' > "$T/tmux/input.%2"
at "$T0" >/dev/null
out="$(at $((T0 + 150)))"
grep -q '^c-992 HIT S6 poke=0 .*-> not poke-shaped: left alone$' <<<"$out" && ! grep -q 'keys %2 C-c' "$T/tmux/log" 2>/dev/null && [[ "$(wakes c-992)" == 0 ]] &&
  pass "14 SPL-7645 control: human folded paste (no last_poke) is left alone, no C-c, no wake" || fail "14 human folded: $out / $(cat "$T/tmux/log" 2>/dev/null)"
rm -rf "$S/.poke-lock" "$T/tmux/input."*

# 15. SPL-8281: S1 and a broadcast wave, the 7 cases agreed with the owner
# (t1 db3b180a, msg d5d194a7). Every lane of a case is judged in one dry tick.
W15='c-001@box2: the owner orders a freeze, read R09 and hold your pushes'
lane15() {  # lane15 <n>...: lanes c-94<n>, idle, their last progress 3600 s ago
  local n
  reset_box
  for n in "$@"; do
    agent "c-94$n" "%$n" "409$n"
    echo '{"type":"assistant","timestamp":"2027-01-15T07:00:00Z","message":{"content":[{"type":"text","text":"done"}]}}' > "$T/tr.409$n"
  done
}
put15() {  # put15 <n> <inbox|archive> <age s> <body> [jq extra]: one copy in c-94<n>, named as msg.Filename does
  local d="$S/c-94$1/$2" at15=$((T0 - $3)) slug f
  slug="$(tr '[:upper:]' '[:lower:]' <<<"$4" | tr -cs 'a-z0-9' '-' | cut -c1-32)"
  N15=$((N15 + 1)); mkdir -p "$d"
  f="$(date -u -d "@$at15" +%Y%m%dT%H%M%SZ)--c-001@box2--$slug-$(printf '%08x' "$N15").json"
  jq -n --arg to "c-94$1" --arg b "$4" --arg ts "$(iso "$at15")" --arg id "id-$N15" \
    "{v: 1, msg_id: \$id, kind: \"task\", from: \"c-001@box2\", to: \$to, task_id: \"0ed4ee43-b483-5346-8872-04324ae7d2a4\", ts: \$ts, body: \$b, files: []} ${5:-}" > "$d/$f"
  touch -d "@$at15" "$d/$f"
  F15="$f"
}
N15=0
is_hit15() { grep -q "^c-94$1 HIT S1 age=$2 inbox ${3:-} *" <<<"$out"; }  # <n> <age> [file]
no_hit15() { grep -q "^c-94$1 OK" <<<"$out"; }
wave15() { local n; for n in 1 2 3 4; do put15 "$n" "$([[ $n == 1 ]] && echo archive || echo inbox)" $((${1:-250} + 60 * n)) "$W15"; done; put15 0 inbox "${1:-250}" "$W15"; }

lane15 0; wave15; out="$(DRY=1 wd)"
no_hit15 0 && pass "15 (1) the wave: one task on 5 lanes within 4 min, 250 s unread: no HIT" || fail "15 (1) wave: $out"

lane15 0; put15 0 inbox 250 'c-003@box2: QUEUE one row for you'; out="$(DRY=1 wd)"
is_hit15 0 250 "$F15" && pass "15 (2) a task to this lane alone, 250 s unread: HIT" || fail "15 (2) alone: $out"
lane15 0; wave15 400; put15 0 inbox 250 'c-003@box2: QUEUE one row for you'; out="$(DRY=1 wd)"
is_hit15 0 250 "$F15" && pass "15 (2) the same beside an older wave copy: HIT, naming the task, not the copy" || fail "15 (2) beside: $out"

lane15 0; for n in 1 2 3; do put15 "$n" inbox 300 "$W15"; done; put15 0 inbox 250 "$W15"; out="$(DRY=1 wd)"
is_hit15 0 250 "$F15" && pass "15 (3) 4 copies, one below the threshold: HIT" || fail "15 (3) 4 copies: $out"

lane15 0; for n in 1 2 3 4 0; do put15 "$n" inbox 1800 "c-002@box2 (dispatch holder): owner order for c-94$n only"; done; out="$(DRY=1 wd)"
[[ "$(find "$S" -name '*--c-001@box2--c-002-box2-dispatch-holder-owner*.json' | wc -l)" == 5 ]] || fail "15 (4) fixture: the 5 files must share one slug"
is_hit15 0 1800 "$F15" && pass "15 (4) one sender, task_id and opening, 5 bodies: HIT" || fail "15 (4) bodies: $out"

lane15 0; for n in 1 2 3 4; do put15 "$n" inbox 250 "$W15" '| .kind = "note"'; done; put15 0 inbox 250 "$W15"; out="$(DRY=1 wd)"
is_hit15 0 250 "$F15" && pass "15 (5) a task here, the same text as a note to 4 others: HIT" || fail "15 (5) notes: $out"

lane15 0 1 2 3 4; for n in 0 1 2 3 4; do put15 "$n" inbox 250 "$W15" "| .files = [{name: \"f$n.md\"}]"; done; out="$(DRY=1 wd)"
k=0; for n in 0 1 2 3 4; do is_hit15 "$n" 250 && k=$((k + 1)); done
[[ "$k" == 5 ]] && pass "15 (6) one body with 5 different files: HIT on each of the 5 lanes" || fail "15 (6) files: $k of 5: $out"

lane15 0; for n in 1 2 3 4; do put15 "$n" inbox $((250 + 86400 * n)) "$W15"; done; put15 0 inbox 250 "$W15"; out="$(DRY=1 wd)"
is_hit15 0 250 "$F15" && pass "15 (7) the same task sent singly on 5 days: HIT" || fail "15 (7) days: $out"
lane15 0; for n in 1 2 3 4; do put15 "$n" inbox $((250 + 120 * n)) "$W15"; done; put15 0 inbox 250 "$W15"; out="$(DRY=1 wd)"
no_hit15 0 && pass "15 (7) control: the 5 sends 480 s apart at most: no HIT" || fail "15 (7) control: $out"
lane15 0; a15=(0 1900 1850 200 150); for n in 1 2 3 4; do put15 "$n" inbox "${a15[$n]}" "$W15"; done; put15 0 inbox 1000 "$W15"; out="$(DRY=1 wd)"
is_hit15 0 1000 "$F15" && pass "15 (7) the 5 sends 1750 s apart, each within 900 s of this copy: HIT" || fail "15 (7) span: $out"
lane15 0; a15=(0 1000 700 300 100); for n in 1 2 3 4; do put15 "$n" inbox "${a15[$n]}" "$W15"; done; put15 0 inbox 1000 "$W15"; out="$(DRY=1 wd)"
no_hit15 0 && pass "15 (7) control: the 5 sends 900 s apart in total: no HIT" || fail "15 (7) 900 s span: $out"

# 16. SPL-8883: a spawn-remote request is for spawn-remote.sh --serve, not the agent.
R16=$'spawn-request v1\n(For spawn-remote.sh --serve on this machine, not for the agent reading it: do not act on it, ack it.)\nkind: grok\ntitle: auto\nworkdir: /srv/x\nslug: c003-spl7877-grok-review'
lane15 0; put15 0 inbox 610 "$R16"; out="$(DRY=1 wd)"
no_hit15 0 && pass "16 (1) a spawn-request alone, 610 s unread: no HIT" || fail "16 (1) spawn-request: $out"
k=0
for b in $'from_agent: c-001@box2\n'"$R16" $'spawn-cancel v1\ntask: x' $'issue-request v1\nid: c-940' $'restore-request v1\nid: c-940'; do
  lane15 0; put15 0 inbox 610 "$b"; out="$(DRY=1 wd)"
  no_hit15 0 && k=$((k + 1)) || echo "16 (2) HIT on: ${b%%$'\n'*}: $out"
done
[[ "$k" == 4 ]] && pass "16 (2) relayed spawn-request, spawn-cancel, issue-request, restore-request: no HIT" || fail "16 (2) $k of 4"
lane15 0; put15 0 inbox 900 "$R16"; put15 0 inbox 610 'c-003@box2: QUEUE one row for you'; out="$(DRY=1 wd)"
is_hit15 0 610 "$F15" && pass "16 (3) a task beside an older spawn-request: HIT on the task" || fail "16 (3) beside: $out"
lane15 0; put15 0 inbox 610 $'c-003@box2: please re-send\nspawn-request v1 for c003-x'; out="$(DRY=1 wd)"
is_hit15 0 610 "$F15" && pass "16 control: a task that names spawn-request v1 on line 2: HIT" || fail "16 control: $out"

grep -q ERR-TRAP "$T/all.out" && fail "no tick may fire ./run's ERR trap: $(grep -m3 ERR-TRAP "$T/all.out")" || pass "no tick fired ./run's ERR trap"

echo "wd-situations: $fails failure(s)"
exit $(( fails > 0 ))
