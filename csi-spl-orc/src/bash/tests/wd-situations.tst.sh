#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the box watchdog of spec 093 section 6 (T004): the situation
#          scripts s1..s9 (S9: spec 102 8), do_spl_watchdog and do_spl_wd_hold, in a sandbox.
#          Every fixture has a control that flips one input and DOES fire
#          (FR-011), so no case passes vacuously. Nothing real is touched:
#          processes are a ps stub + a fake /proc (LEASE_PROC_ROOT), tmux is a
#          stub keeping panes in files, spool-send.sh and the takeover are
#          stubs that log, the clock is LEASE_NOW. The action runs under
#          ./run's `set -E` + an ERR trap that ends the run.
#   1. S1..S8: one fixture that hits and one control that does not, per
#      situation of 6.1 (the scripts read only their context dir)
#      S3 of spec 102 4.3 (T005): a done marker, a stale one, a rebirth
#      marker, a gone pane with an open registry row, each with its control
#      S3 left behind (SPL-2511): the wrapper's ended screen while a job of
#      the ended session carries the id; red control: no ended screen
#      Never left behind (SPL-4248): the pid is a harness by its comm, or
#      runs under another pane; control: a node job in no pane still hits
#      S1 holds while a tool call runs (heartbeat tool + tool_since) under
#      WD_S1_TOOL_CAP while its pid is the live harness (heartbeat ts 216 s
#      old: c-545 2026-10-08); controls: past the cap, no live harness, the
#      pid of another session, idle, none
#   2. the false positives of 6.2, each with its control: a 14 min Bash call,
#      a 50 min Monitor, a 16 min grok get_command_or_subagent_output, an in-tool heartbeat with no open tool_use in the
#      transcript (c-486, idle after a Stop) and an interrupted call, an idle agent with an empty inbox, a stale stub on a
#      seat, a long turn with a moving spinner, a stale login banner after
#      /login, a lane that finished (its workdir gone)
#   3. a tick: one verdict line per agent, wd.<id> written, windows of
#      another box and of a retiring session skipped; WD_ONLY + WD_STATE_DIR
#      (a drill on scratch ids beside the live loop)
#   4. debounce + actions: S3 pending on tick 1, takeover on tick 2; a dry run
#      only says "would"; S2 never takes over and sends ONE blocker; S1 rings
#      at 120 s and takes over at 240 s; S4 Escape, then takeover 60 s later;
#      the dry-run false positives of 2026-10-06: a note, an id's own
#      re-raise, and a wait with no progress signal (ring only); S7 on the
#      default-mode offer: the agent user's settings back to bypass, then a
#      takeover; "No, keep bypass permissions" (Down, the cursor read on No,
#      Enter) only when the takeover is refused or the dialog outlives it by
#      300 s; never Escape or Yes; no Enter while the cursor is not on No
#   5. the guards of 6.2 at tick level, each with its control: a human client
#      active, do_spl_wd_hold (and MIN=0 lifting it), an id under rotation,
#      a fresh session in its grace, a box back from a 2 h gap
#   6p. SPL-7358: a lane of a paused discussion is never restarted (S3, S9),
#      logged once; control: the topic live, it is (6q); red control 6r
#   6. the limits of 102 6.1: ONE counter <id>/lifetime/restarts (the restart
#      writes it, the stub here too); three restarts per id per hour, the
#      fourth is not done, the id is held out (no expiry: still held 2 h
#      later) and ONE blocker goes to the orchestrator; control: the hour of
#      a hold do_spl_wd_takeover wrote still expires
#   7. FR-014: a situation script that sleeps 60 s costs the tick at most its
#      timeout; the other scripts' verdicts are written
#   8. S9 stuck (spec 102 8.3): the hit fixture (an unknown dialog that
#      swallowed a poke) and controls 1-6 - today's S7 misses it, a
#      UserPromptSubmit after the poke, a pane that changed, an idle agent, an
#      unpoked inbox file (poked once), a ticking status row + a second poke
#      echo (still a hit); grok's 2 x stuck_min; spool-send.sh's input.log
#   9. a dead seat is restored (sat 2026-10-06, 13 h): the expected seats
#      (lease.conf, peer/seats, this box's seat records) are checked with no
#      window and no process, S3 alone; a lane with an open row is not, nor
#      another box's seat record; an S3 takeover whose session is dead again
#      is retried in the episode after WD_TAKEOVER_RETRY, the hourly cap
#      holds it out with ONE blocker to the orchestrator
#  10. mistral (spec 110 T013b, measured on m-595, the main box, vibe 2.26.0, n=1):
#      vibe's process reads "Vibe CLI" (S3 and the pid lookup count it); a
#      dead key (the real 401 pane) is S2 kind=auth: no restart, ONE blocker
#      to the dispatch lease holder; vibe's 429 text is S2 kind=limit; an
#      idle m- lane with an unread job rings, and is not taken over while a
#      tool runs (its heartbeat's pid the Vibe CLI pid). Each with a control
#      An idle m- lane with its vibe plan open after a Stop (m-617 / m-618,
#      sat 2026-10-09, n=2), inbox empty: S1 wakes it at 130 s and takes it
#      over at 250 s when the wake starts no turn; controls: progress after
#      the wake, the list complete, a working heartbeat, a moving spinner
#  S2 agy (spec 132 section 7): agy 1.3.3's "You are currently not signed in"
#      screen and agy -p's "authentication required" are kind=auth; controls:
#      the pre-132 patterns, the login picker alone, a moving spinner.
#      The tick-level blocker says "login required (agy)", not a refused key.
#  11. S2 kind=limit wakes after its reset (2026-10-08, a seat 2.5 h
#      idle past "resets 1:50am (Europe/Helsinki)"): the reset read once per
#      episode (1:50am Helsinki on a summer date = 22:50Z), no wake before
#      reset + WD_LIMIT_GRACE, ONE wake after it and none on the next tick,
#      a box holding text cleared first (S6's shape), an unreadable reset a
#      bounded back-off (3600 s) then the one wake + one wd.log line, the
#      stored reset gone with the episode, ONE blocker naming the reset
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
FL="$TEST_DIR/fixtures/fleet-lease"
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

# S1: lanes - an inbox file newer than the last progress, waiting > 120 s
ctx s1; hb idle 600; echo "$((T0 - 130)) m1.json" > "$C/inbox"
hit "S1 a lane's message waits 130 s past its last progress" s1
grep -q 'age=130' <<<"$(run_s s1)" && pass "S1 reports the wait (age=130)" || fail "S1 age"
ctx s1c; hb idle 600; echo "$((T0 - 90)) m1.json" > "$C/inbox"
nohit "S1 control: the message waits 90 s only" s1
# 6.2: an idle agent with an empty inbox; control: one message waits
ctx s1e; hb idle 7200
nohit "6.2 idle agent with an empty inbox: no S1 (2 h silent)" s1
echo "$((T0 - 300)) m2.json" > "$C/inbox"
hit "6.2 control: the same idle agent with a waiting message" s1
# 6.2: a message older than the last progress (read and handled) is not waiting
ctx s1r; hb idle 200; echo "$((T0 - 900)) old.json" > "$C/inbox"
nohit "S1: an inbox file older than the last progress is handled, not waiting" s1
# 6.2: a stale stub on an idle seat; control: the seat holds a job and is stale
ctx s1s; hb idle 3600; echo c-001 > "$C/seat"; echo "$((T0 - 900)) stub.json" > "$C/inbox"
nohit "6.2 stale stub in an idle seat's inbox: no S1 (seats read the held set)" s1 c-001
printf 'm9 3\n' > "$C/held"
hit "6.2 control: the seat holds a job while stale" s1 c-001
# 6.2: a long turn whose spinner moves; control: the spinner is frozen
ctx s1t; hb working 200; echo "$((T0 - 150)) m3.json" > "$C/inbox"; echo 3 > "$C/spin_age"
nohit "6.2 long turn, spinner moving, progress 200 s ago: fresh, no S1" s1
echo 300 > "$C/spin_age"
hit "6.2 control: the same turn with a spinner frozen 300 s" s1
# 6.2: the spinner extends fresh by ONE extra 120 s only
ctx s1u; hb working 260; echo "$((T0 - 150)) m3.json" > "$C/inbox"; echo 3 > "$C/spin_age"
hit "5.3: a moving spinner 260 s after the last progress is no longer fresh" s1
# dry-run triage 2026-10-06 (drill-20261006.md 1): what S1 must not count.
# A kind=note is FYI, not a job (g-343); control: the same message as a task
ctx s1n; hb idle 600; echo "$((T0 - 300)) n.json note c-002" > "$C/inbox"
nohit "S1 a note (FYI) waiting 300 s is not a job" s1
echo "$((T0 - 300)) n.json task c-002" > "$C/inbox"
hit "S1 control: the same message as a task is a job" s1
# a message the id sent itself (the asks journal re-raise, c-001); control: a peer's
ctx s1m; hb idle 600; echo "$((T0 - 300)) r.json blocker c-900" > "$C/inbox"
nohit "S1 a blocker the agent's own id sent itself is not a job" s1
echo "$((T0 - 300)) r.json blocker c-900@box1" > "$C/inbox"
out="$(WD_BOX=box1 run_s s1)"
[[ -z "$out" ]] && pass "S1 the same from <id>@<this box> is not a job" || fail "S1 self@box: $out"
echo "$((T0 - 300)) r.json blocker c-900@box2" > "$C/inbox"
out="$(WD_BOX=box1 run_s s1)"
[[ "$out" == "HIT S1 "* ]] && pass "S1 control: the same id on ANOTHER box is a peer, a job" || fail "S1 other box: $out"
echo "$((T0 - 300)) r.json blocker c-002" > "$C/inbox"
hit "S1 control: the same blocker from a peer is a job" s1
# no heartbeat and no transcript progress (grok today, g-366): prog=unknown
ctx s1x; echo "$((T0 - 300)) s.json task c-002" > "$C/inbox"
grep -q '^HIT S1 age=300 prog=unknown ' <<<"$(run_s s1)" && pass "S1 with no progress signal says prog=unknown" || fail "S1 unknown: $(run_s s1)"
hb idle 600
grep -q 'prog=unknown' <<<"$(run_s s1)" && fail "S1 control: a known progress still says prog=unknown" || pass "S1 control: a known progress is not prog=unknown"

# S1 tool hold (c-001 2026-10-07 18:35): a Bash call since 330 s, prompts
# queued behind it (state working, ts fresh), an inbox file unread 265 s: held
ctx s1h; hb working 330 '| .tool = "Bash" | .tool_since = .progress_ts' 5
echo "$((T0 - 265)) r.json result c-507@box2" > "$C/inbox"
[[ "$(run_s s1)" != HIT* ]] && pass "S1 held: Bash running 330 s, a message unread 265 s, no HIT" || fail "S1 held: $(run_s s1)"
[[ "$(run_s s1)" == "S1 HELD tool=Bash since=330" ]] && pass "S1 held prints 'S1 HELD tool=Bash since=330'" || fail "S1 held line: $(run_s s1)"
hb working 1000 '| .tool = "Bash" | .tool_since = .progress_ts' 5
hit "S1 hold control: the same call since 1000 s is past WD_S1_TOOL_CAP" s1
out="$(WD_S1_TOOL_CAP=1200 run_s s1)"
[[ "$out" == "S1 HELD "* ]] && pass "S1 WD_S1_TOOL_CAP=1200 holds the 1000 s call" || fail "S1 cap knob: $out"
# c-545@sat 2026-10-08 13:33Z: one Bash since 420 s, the heartbeat's ts 216 s
# old (nothing writes it mid-call): the live harness holds it, ts does not
hb working 420 '| .tool = "Bash" | .tool_since = .progress_ts' 216
[[ "$(run_s s1)" == "S1 HELD tool=Bash since=420" ]] && pass "S1 held: Bash 420 s, heartbeat ts 216 s old, its pid the live harness" || fail "S1 c-545: $(run_s s1)"
out="$(run_s s1 c-900 -)"
[[ "$out" == "HIT S1 "* ]] && pass "S1 hold control: the same with no live harness (pid -) hits" || fail "S1 dead pid: $out"
out="$(run_s s1 c-900 4243)"
[[ "$out" == "HIT S1 "* ]] && pass "S1 hold control: the heartbeat's pid is another session's, hits" || fail "S1 other pid: $out"
hb working 900 '| .tool = "Bash" | .tool_since = .progress_ts' 216
hit "S1 hold control: the same at 900 s, the cap, hits" s1
hb idle 330 '' 5
hit "S1 hold control: heartbeat idle, the message unread 265 s" s1
rm -f "$C/heartbeat"
hit "S1 hold control: no heartbeat, the message unread 265 s" s1
# S2: the login screen of 2026-10-05 (T001's fixture)
ctx s2; cp "$FL/login-expired-2026-10-05.pane" "$C/pane"; cp "$FL/login-expired.jsonl" "$C/transcript"
hit "S2 the 2026-10-05 login screen (transcript's last entry an API error)" s2
grep -q 'kind=login' <<<"$(run_s s2)" && pass "S2 names it a login (owner DM path)" || fail "S2 kind"
# 6.2 stale banner after /login: the transcript's last entry is a good turn
ctx s2c; cp "$FL/login-expired-2026-10-05.pane" "$C/pane"; cp "$FL/good-turn.jsonl" "$C/transcript"
nohit "6.2 stale Login banner after a good turn: no S2" s2
ctx s2h; hb idle 900 '| .api_error = "Login expired · Please run /login"'
hit "S2 from the heartbeat's api_error (no pane)" s2
ctx s2l; cp "$FX/limit-reset.pane" "$C/pane"
hit "S2 a usage-limit banner, no spinner, no transcript" s2
grep -q 'kind=limit.*resets' <<<"$(run_s s2)" && pass "S2 names a limit with its reset (no DM)" || fail "S2 limit kind"
ctx s2w; cp "$FX/limit-reset.pane" "$C/pane"; echo 2 > "$C/spin_age"
nohit "S2 control: the same banner under a moving spinner (working)" s2
ctx s2o; echo '{"type":"assistant","timestamp":"2027-01-15T07:59:00Z","isApiErrorMessage":true,"message":{"content":[{"type":"text","text":"API Error: 529 overloaded"}]}}' > "$C/transcript"
nohit "S2 control: an API error that is not a login or a limit" s2
# T029: grok's full-screen weekly-limit panel (g-460 2026-10-07; n=9 grok DOA)
ctx s2g; cp "$FX/s2-grok-weekly-limit.pane" "$C/pane"
hit "S2 grok's weekly-limit panel, no transcript (T029)" s2
grep -q '^HIT S2 kind=limit pane: You hit your weekly limit' <<<"$(run_s s2)" && pass "S2 names grok's weekly limit kind=limit (no DM)" || fail "S2 grok kind: $(run_s s2)"
# control: a normal grok prompt whose footer reads "Weekly limit left: 1%"
ctx s2n; cp "$FX/s2-grok-normal.pane" "$C/pane"
nohit "S2 control: a normal grok prompt showing its weekly limit left" s2
# spec 110 T013b: vibe's dead key, the real 401 pane (c-585): kind=auth
MF="$PROJ_ROOT/src/bash/features/spawn-agents/tests/fixtures"
ctx s2ma; cp "$MF/pane-mistral-auth.txt" "$C/pane"
hit "S2 vibe's 401 pane (Invalid API key from env var MISTRAL_API_KEY)" s2 m-900
grep -q '^HIT S2 kind=auth pane: Invalid API key' <<<"$(run_s s2 m-900)" && pass "S2 names vibe's dead key kind=auth" || fail "S2 auth kind: $(run_s s2 m-900)"
ctx s2mh; hb idle 900 '| .api_error = "Error: Invalid API key (from env var MISTRAL_API_KEY). Please check your API key and try again."'
grep -q '^HIT S2 kind=auth heartbeat: ' <<<"$(run_s s2 m-900)" && pass "S2 kind=auth from a heartbeat api_error too" || fail "S2 auth hb: $(run_s s2 m-900)"
# control: claude's own "Invalid API key · Please run /login" stays a login
ctx s2mc; printf '> hi\n  ⎿  Invalid API key · Please run /login\n' > "$C/pane"
grep -q '^HIT S2 kind=login ' <<<"$(run_s s2)" && pass "S2 control: claude's Invalid API key + /login stays kind=login" || fail "S2 login control: $(run_s s2)"
# vibe's 429 text. The fixture is vibe SOURCE text (2.26.0), NOT a recorded pane
ctx s2ml; cp "$MF/pane-mistral-limit.txt" "$C/pane"
grep -q '^HIT S2 kind=limit pane: Rate limits exceeded' <<<"$(run_s s2 m-900)" && pass "S2 vibe's 'Rate limits exceeded' (source text, not a real pane) is kind=limit" || fail "S2 vibe limit: $(run_s s2 m-900)"
WD_STALL_RE='usage limit reached' nohit "S2 control: without the vibe pattern the same pane is no hit" s2 m-900
# spec 132 section 7: agy with no login, its first screen (agy 1.3.3, n=2):
# kind=auth, as the dispatcher's one blocker, no restart
ctx s2aa; cp "$FX/s2-agy-login.pane" "$C/pane"
[[ "$(run_s s2 a-900)" == "HIT S2 kind=auth pane: You are currently not signed in" ]] && pass "S2 agy's not-signed-in screen is kind=auth" || fail "S2 agy auth: $(run_s s2 a-900)"
# red control: the patterns before spec 132 read the same screen as no S2 (S7 modal=0 only)
WD_STALL_RE='usage limit reached|limit reached[[:space:]]*·|limit resets|(you[^[:space:]]* )?hit your ([a-z]+ )?limit|rate limits exceeded|please run /login|login expired|invalid api key|oauth token (has )?expired|organization has disabled' \
  WD_AUTH_RE='invalid api key \(from env var|please check your api key' nohit "S2 red control: the pre-132 patterns miss agy's screen" s2 a-900
# control: the login picker alone (claude's onboarding has one too) is S7's, not S2
grep -v 'not signed in' "$FX/s2-agy-login.pane" > "$C/pane"
nohit "S2 control: 'Select login method' without agy's not-signed-in line is no S2" s2 a-900
# agy -p with no login (spec 127 B0, b0-cli-measure.md 4.2, n=4)
ctx s2ap; printf "authentication required. Run 'agy' to log in.\n" > "$C/pane"
grep -q "^HIT S2 kind=auth pane: authentication required. Run 'agy' to log in" <<<"$(run_s s2 a-900)" && pass "S2 agy -p's 'authentication required' is kind=auth" || fail "S2 agy -p: $(run_s s2 a-900)"
# the same screen under a moving spinner is still a working agent
ctx s2as; cp "$FX/s2-agy-login.pane" "$C/pane"; echo 3 > "$C/spin_age"
nohit "S2 control: agy's screen under a moving spinner is no hit" s2 a-900
# agy's quota banner (a-860@sat 2026-10-23, SPL-3022, the banner line copied
# from its pane capture): "Individual quota reached ... Resets in 13h53m38s."
# is kind=limit with its reset, no login and no auth
ctx s2aq; cp "$FX/s2-agy-quota.pane" "$C/pane"
grep -qE '^HIT S2 kind=limit pane: Individual quota reached, Resets in 13h53m38s\.[[:space:]]*$' <<<"$(run_s s2 a-900)" &&
  pass "S2 agy's 'Individual quota reached' banner is kind=limit with its reset" || fail "S2 agy quota: '$(run_s s2 a-900)'"
# red control: the patterns before SPL-3022 read the same screen as no S2
WD_STALL_RE='usage limit reached|limit reached[[:space:]]*·|limit resets|(you[^[:space:]]* )?hit your ([a-z]+ )?limit|rate limits exceeded|please run /login|login expired|invalid api key|oauth token (has )?expired|organization has disabled' \
  nohit "S2 red control: the pre-3022 patterns miss agy's quota banner" s2 a-900
grep -v 'quota reached' "$FX/s2-agy-quota.pane" > "$C/pane"
nohit "S2 control: the same agy screen without the banner line is no S2" s2 a-900
cp "$FX/s2-agy-quota.pane" "$C/pane"; echo 3 > "$C/spin_age"
nohit "S2 control: agy's quota banner under a moving spinner is no hit" s2 a-900
ctx s2at; cp "$FX/agy-task-row.pane" "$C/pane"
nohit "S2 control: agy's normal screen with its timer row is no S2" s2 a-849
# SPL-8380: SPOOL poke lines in wd_foot and Claude auth/login regexes in agy panes
ctx s2ap1; printf '> : '\''SPOOL a-900: note from c-001 task dispatch-123 msg 456 :: login-check: login expired / OAuth token has expired / please run /login :: run: spool recv --as a-900'\''\n\n>\n' > "$C/pane"
nohit "S2 agy: single-line SPOOL poke carrying login/oauth text is no S2" s2 a-900
ctx s2ap2; printf '> : '\''SPOOL a-900: note from c-001 task dispatch-123 msg 456 :: login-check:\n  login expired on sat; OAuth token has expired; please run /login\n  :: run: spool recv --as a-900'\''\n\n>\n' > "$C/pane"
nohit "S2 agy: wrapped SPOOL poke carrying login/oauth text is no S2" s2 a-900
ctx s2ap3; printf '  Login expired · Please run /login\n  OAuth token has expired\n  Invalid API key\n  Organization has disabled\n  Usage limit reached\n>\n' > "$C/pane"
nohit "S2 agy: Claude auth/login/limit wording outside a poke is no S2 on a-*" s2 a-900
ctx s2ap4; echo agy > "$C/proc_comm"; cp "$T/ctx/s2ap3/pane" "$C/pane"
nohit "S2 agy: Claude auth/login wording is no S2 when proc_comm is agy" s2 x-900
ctx s2ac1; printf '> : '\''SPOOL a-900: note from c-001 :: login expired :: run: spool recv --as a-900'\''\n\n' > "$C/pane"
cat "$FX/s2-agy-quota.pane" >> "$C/pane"
grep -qE '^HIT S2 kind=limit pane: Individual quota reached, Resets in 13h53m38s\.[[:space:]]*$' <<<"$(run_s s2 a-900)" &&
  pass "S2 agy control: real agy quota banner after a SPOOL poke still hits" || fail "S2 agy quota after poke: '$(run_s s2 a-900)'"
ctx s2ac2; printf '> : '\''SPOOL a-900: note from c-001 :: login expired :: run: spool recv --as a-900'\''\n\n' > "$C/pane"
cat "$FX/s2-agy-login.pane" >> "$C/pane"
[[ "$(run_s s2 a-900)" == "HIT S2 kind=auth pane: You are currently not signed in" ]] &&
  pass "S2 agy control: real agy login screen after a SPOOL poke still hits" || fail "S2 agy login after poke: '$(run_s s2 a-900)'"
ctx s2cp; printf '❯ : '\''SPOOL c-900: note from c-001 task dispatch-123 msg 456 :: login-check:\n  Login expired · Please run /login; OAuth token has expired :: run: spool recv --as c-900'\''\n\n❯\n' > "$C/pane"
nohit "S2 claude: wrapped SPOOL poke carrying login/oauth text is no S2" s2 c-900
ctx s2cc; cp "$FL/login-expired-2026-10-05.pane" "$C/pane"
grep -q '^HIT S2 kind=login pane: Login expired' <<<"$(run_s s2 c-900)" &&
  pass "S2 claude control: real Login expired line below SPOOL poke still hits" || fail "S2 claude after poke: '$(run_s s2 c-900)'"

# S1 on vibe's unfinished plan (c-001@sat 2026-10-09, m-617 / m-618 idle
# mid-plan after a Stop, inbox empty, n=2): a job of its own
ctx s1v; hb idle 600; cp "$FX/vibe-idle-plan.pane" "$C/pane"
hit "S1 an idle vibe lane with its plan open (▶ 1/7), no inbox, progress 600 s ago" s1 m-900
grep -q '^HIT S1 age=600 plan ▶ 1/7 · Implement ' <<<"$(run_s s1 m-900)" && pass "S1 plan: age is the time since the last progress, the step named" || fail "S1 plan line: $(run_s s1 m-900)"
cp "$FX/vibe-idle-done.pane" "$C/pane"
nohit "S1 plan control: the same lane with its list complete (☑ 7/7)" s1 m-900
cp "$FX/vibe-idle-plan.pane" "$C/pane"; hb working 600
nohit "S1 plan control: the turn has not ended (heartbeat working, not idle)" s1 m-900
hb idle 90
nohit "S1 plan control: progress 90 s ago (under WD_JOB_WAIT)" s1 m-900
hb idle 600; echo 3 > "$C/spin_age"
nohit "S1 plan control: a moving spinner" s1 m-900
rm -f "$C/spin_age"; { cat "$FX/vibe-idle-plan.pane"; printf 'later\nlines\nbelow\nit\n'; } > "$C/pane"
nohit "S1 plan control: the todo line quoted higher up the screen, not the summary row" s1 m-900
cp "$FX/vibe-idle-plan.pane" "$C/pane"
out="$(LC_ALL=C run_s s1 m-900)"; [[ "$out" == "HIT S1 age=600 plan "* ]] && pass "S1 plan under LC_ALL=C" || fail "S1 plan LC_ALL=C: $out"
# S1 on a standing seat idle by design (SPL-3737; c-001 msg 1c76e2c8, n=2: a
# standing #development seat taken over twice in 19 min on "plan Monitor ...",
# its inbox empty): the gathered lifetime/standing marker holds the plan hit
ctx s1st; hb idle 600; cp "$FX/vibe-idle-monitor.pane" "$C/pane"; : > "$C/standing"
idle1() {  # idle1 <desc> <why>: s1 prints its "S1 IDLE <why>" line, no HIT
  local out; out="$(run_s s1 m-900)"
  if [[ "$out" == "S1 IDLE $2"* ]]; then pass "$1"; else fail "$1 (got: '$out')"; fi
}
idle1 "S1 a standing seat idle with an empty inbox, its monitor plan open: S1 IDLE, no hit" "standing seat, inbox empty: plan ▶ 1/2 · Monitor "
echo "$((T0 - 30)) j.json task c-002" > "$C/inbox"
hit "S1 standing control: a job waits in its inbox, the plan hits as before" s1 m-900
echo "$((T0 - 30)) n.json note c-002" > "$C/inbox"
idle1 "S1 standing: a note in its inbox is no job" "standing seat"
rm -f "$C/standing" "$C/inbox"
hit "S1 standing red control: the same seat without the marker hits" s1 m-900
# a lane idling for its verdict (SPL-3737; c-001 msg 86512295, n=1: "plan 1/2
# Wait for ACCEPTED ..."): its result is out (the gathered result_wait) and no
# job came after it
ctx s1rw; hb idle 600; cp "$FX/vibe-idle-plan.pane" "$C/pane"; echo "$((T0 - 500)) dispatch-1d76d339 c-001" > "$C/result_wait"
idle1 "S1 a lane whose result is out, no later job, inbox empty: S1 IDLE, no hit" "result sent 500s ago on dispatch-1d76d339 to c-001, no job since: plan ▶ 1/7"
echo "$((T0 - 30)) j.json reject c-001" > "$C/inbox"
hit "S1 result-wait control: a send-back waits in its inbox, the plan hits" s1 m-900
rm -f "$C/result_wait" "$C/inbox"
hit "S1 result-wait red control: no result out, the plan hits" s1 m-900
# spec 033 K.3 (T024): a kind that routes as a note (SPOOL_NOTE_KINDS, exported
# by spool-env.inc.sh) is no job, a msg still is; spl_wd_job_after loads the list
NK="$(bash -c '. "$1/src/bash/features/spawn-agents/lib/spool-env.inc.sh" >/dev/null 2>&1; printf %s "$SPOOL_NOTE_KINDS"' _ "$PROJ_ROOT")"
ctx s1k; hb idle 600; echo "$((T0 - 300)) b.json bug c-002" > "$C/inbox"
out="$(SPOOL_NOTE_KINDS="$NK" run_s s1)"
[[ -z "$out" ]] && pass "S1 a bug from another agent waiting 300 s is not a job (SPOOL_NOTE_KINDS)" || fail "S1 bug: $out"
echo "$((T0 - 300)) b.json msg c-002" > "$C/inbox"
out="$(SPOOL_NOTE_KINDS="$NK" run_s s1)"
[[ "$out" == "HIT S1 "* ]] && pass "S1 control: the same message as a msg is a job" || fail "S1 msg: $out"
J="$T/jobafter"; mkdir -p "$J/c-990/inbox" "$J/c-990/archive"; echo '{}' > "$J/r.json"; touch -d '-60 sec' "$J/r.json"
ja() { env -u SPOOL_NOTE_KINDS SPOOL_ROOT="$J" PROJ_PATH="$PROJ_ROOT" bash -c 'do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"; spl_wd_job_after c-990 "$1"' _ "$J/r.json"; }
echo '{"v":1,"kind":"bug","from":"c-002","to":"c-990","body":"x"}' > "$J/c-990/inbox/b.json"
ja && fail "spl_wd_job_after: a bug from another agent read as a job" || pass "spl_wd_job_after: a bug from another agent is not a job"
echo '{"v":1,"kind":"msg","from":"c-002","to":"c-990","body":"x"}' > "$J/c-990/inbox/m.json"
ja && pass "spl_wd_job_after control: a msg after it is a job" || fail "spl_wd_job_after: a msg read as no job"

# S3: a bare shell in the agent's window
ctx s3; cp "$FX/idle.pane" "$C/pane"; echo bash > "$C/fg"; printf 'bash\n' > "$C/tree"
hit "S3 the window runs only bash, no harness process" s3 c-900 -
ctx s3c; cp "$FX/idle.pane" "$C/pane"; echo sh > "$C/fg"; printf 'sh\nsudo\nclaude\n' > "$C/tree"
nohit "S3 control: a claude runs under the pane (its environ unreadable)" s3 c-900 -
nohit "S3 control: a live pid carries the id" s3 c-900 4242
# spec 110 T013b: vibe renames itself "Vibe CLI" (m-595 on the main box: pgrep -x vibe = 0)
ctx s3v; cp "$FX/idle.pane" "$C/pane"; echo bash > "$C/fg"; printf 'bash\nVibe CLI\n' > "$C/tree"
nohit "S3 a 'Vibe CLI' under the pane is a harness" s3 m-900 -
printf 'bash\nvibe\n' > "$C/tree"
nohit "S3 the dump's normalized 'vibe' is a harness" s3 m-900 -
printf 'bash\nVibe\n' > "$C/tree"
hit "S3 control: a bare 'Vibe' (the old \$4 cut) is no harness" s3 m-900 -
ctx s3f; cp "$FX/idle.pane" "$C/pane"; echo bash > "$C/fg"; echo /opt/x/c-900 > "$C/rundir_gone"
nohit "S3 control: a lane that tore down its workdir and exited (finished)" s3 c-900 -
# S3 left behind (SPL-2511): the session ended (the wrapper's own screen),
# a `pnpm dev &` it started still carries the id (m-419 sat 2026-10-18, n=1)
s3end() {  # s3end <name> <kind> <id>: the restore wrapper's end screen + a bare bash
  ctx "$1"; cp "$FX/idle.pane" "$C/pane"; echo bash > "$C/fg"; printf 'bash\n' > "$C/tree"
  printf '%s\n' '════' " Restored $2 session '$3' ended. Pane kept open so the" \
    ' window stays visible. Up-arrow recalls: sudo su - x' '════' 'bash-5.2$' >> "$C/pane"
}
s3end s3l agy a-900
grep -q '^HIT S3 left behind: pane %9 shows a-900.s session ended and runs only .bash.; pid 4242 carrying a-900 is no harness$' <<<"$(run_s s3 a-900 4242)" &&
  pass "S3 left behind: the ended screen, bash in front, a pid outside the pane carries the id" || fail "S3 left behind: $(run_s s3 a-900 4242)"
s3end s3lm mistral m-900
hit "S3 left behind: mistral's ended screen too" s3 m-900 4242
ctx s3ls; cp "$FX/idle.pane" "$C/pane"; echo bash > "$C/fg"; printf 'bash\n' > "$C/tree"
printf '%s\n' " claude session 'c-900' ended. Pane kept open so the window stays" ' visible. Press Ctrl-b & to close this window, or scroll back to read.' \
  "$(seq -f ' line %g of the spawn block, wrapped' 1 20)" 'bash-5.2$' >> "$C/pane"
hit "S3 left behind: spawn-core's ended block, 22 lines above the prompt" s3 c-900 4242
s3end s3lr agy a-900; sed -i '/ended\. Pane kept open/d' "$C/pane"
nohit "S3 left behind red control: no ended screen, a pid carries the id (the old rule)" s3 a-900 4242
s3end s3lo agy a-901
nohit "S3 left behind control: the ended screen names another id" s3 a-900 4242
s3end s3lh agy a-900; printf 'bash\nnode\n' > "$C/tree"
nohit "S3 left behind control: a node runs under the pane (a harness)" s3 a-900 4242
s3end s3lf agy a-900; echo vim > "$C/fg"
nohit "S3 left behind control: no shell in front" s3 a-900 4242
s3end s3lp agy a-900; { cat "$C/pane"; seq -f 'later %g' 1 41; } > "$C/pane.n"; mv "$C/pane.n" "$C/pane"
nohit "S3 left behind control: the ended line scrolled 41 lines up (WD_ENDED_TAIL 40)" s3 a-900 4242
s3end s3lg agy a-900
nohit "S3 left behind control: a pid and no pane" s3 a-900 4242 -
s3end s3ld agy a-900; echo $((T0 - 60)) > "$C/done"
nohit "S3 left behind control: a done marker (finished)" s3 a-900 4242
# SPL-4248 (g-523 main box 2026-10-29, n=1): the ended screen is a stale window of
# the id; the pid carrying it is the live harness of another pane
s3end s3lw grok g-900; echo grok > "$C/proc_comm"; echo %2178 > "$C/proc_pane"
nohit "S3 left behind (SPL-4248): the pid is a grok harness under another pane: live, no hit" s3 g-900 4242
echo node > "$C/proc_comm"
nohit "S3 left behind (SPL-4248): a node pid under another pane is that pane's session: no hit" s3 g-900 4242
echo grok > "$C/proc_comm"; : > "$C/proc_pane"
nohit "S3 left behind (SPL-4248): a grok pid in no pane is still a harness: no hit" s3 g-900 4242
echo node > "$C/proc_comm"
hit "S3 left behind control (SPL-4248): a node job in no pane is left behind, as before" s3 g-900 4242
# S3 (spec 102 4.3, T005): done and rebirth markers, a gone pane
s3ctx() { ctx "$1"; cp "$FX/idle.pane" "$C/pane"; echo bash > "$C/fg"; printf 'bash\n' > "$C/tree"; echo "%9" > "$C/registry_open"; }
s3ctx s3d; echo $((T0 - 60)) > "$C/done"; echo $((T0 - 600)) > "$C/session_start"
nohit "S3 a done marker newer than the session, bare bash, window open: finished" s3 c-900 -
s3ctx s3d0; echo $((T0 - 60)) > "$C/done"
nohit "S3 a done marker and no session.json yet: finished" s3 c-900 -
s3ctx s3dc
hit "S3 control: the same pane with no done marker hits" s3 c-900 -
s3ctx s3ds; echo $((T0 - 900)) > "$C/done"; echo $((T0 - 600)) > "$C/session_start"
hit "S3 a stale done older than the session (a reused id) is ignored" s3 c-900 -
s3ctx s3r; echo $((T0 - 30)) > "$C/rebirth"
grep -q '^HIT S3 rebirth: lifetime/rebirth ' <<<"$(run_s s3 c-900 -)" && pass "S3 a rebirth marker: verdict rebirth" || fail "S3 rebirth: $(run_s s3 c-900 -)"
s3ctx s3rc
grep -q 'rebirth' <<<"$(run_s s3 c-900 -)" && fail "S3 control: no rebirth marker read as a rebirth" || pass "S3 control: no rebirth marker, a plain S3 (a crash)"
ctx s3g; echo "%9" > "$C/registry_open"
hit "S3 the pane is gone, the registry row open, no process (widened)" s3 c-900 - -
ctx s3gc
nohit "S3 control: the pane is gone and no registry row is open" s3 c-900 - -
ctx s3gd; echo "%9" > "$C/registry_open"; echo $((T0 - 60)) > "$C/done"
nohit "S3 control: the pane is gone after a done marker (finished)" s3 c-900 - -
ctx s3gr; echo "%9" > "$C/registry_open"; echo /opt/x/c-900 > "$C/rundir_gone"
nohit "S3 control: the pane is gone and the rundir too (finished)" s3 c-900 - -

# S4: one tool call over its cap; 6.2 the 14 min Bash call and the 50 min Monitor
ctx s4; hb in-tool 0 "| .tool = \"Bash\" | .tool_since = \"$(iso $((T0 - 960)))\""
hit "S4 a Bash call 16 min long (cap 15)" s4
ctx s4b; hb in-tool 0 "| .tool = \"Bash\" | .tool_since = \"$(iso $((T0 - 840)))\""
nohit "6.2 a 14 min Bash call is not stuck" s4
WD_CTX="$C" WD_NOW="$T0" bash -c ". '$SIT/lib.inc.sh' c-900 1 -; WD_NOW=$T0; wd_fresh" && pass "5.3 the 14 min Bash call is fresh (in-tool within its cap)" || fail "14 min Bash fresh"
ctx s4m; hb in-tool 0 "| .tool = \"Monitor\" | .tool_since = \"$(iso $((T0 - 3000)))\""
nohit "6.2 a 50 min Monitor is not stuck" s4
ctx s4n; hb in-tool 0 "| .tool = \"Monitor\" | .tool_since = \"$(iso $((T0 - 3700)))\""
hit "6.2 control: a Monitor past its 60 min cap" s4
ctx s4w; hb in-tool 0 "| .tool = \"WebFetch\" | .tool_since = \"$(iso $((T0 - 400)))\""
hit "S4 a WebFetch over its 5 min cap" s4
# grok's wait tool waits on a background job like Monitor (g-416 2026-11-29:
# an 18 min wait on a pre-push was restarted as S4 at 16 min).
ctx s4g; hb in-tool 0 "| .tool = \"get_command_or_subagent_output\" | .tool_since = \"$(iso $((T0 - 960)))\""
nohit "6.2 a grok get_command_or_subagent_output 16 min long is a wait, not stuck" s4 g-900
ctx s4gc; hb in-tool 0 "| .tool = \"get_command_or_subagent_output\" | .tool_since = \"$(iso $((T0 - 3660)))\""
hit "6.2 control: a grok get_command_or_subagent_output past its 60 min cap" s4 g-900
# m-801@sat 2026-10-11 (n=2, 10:37Z + 11:17Z): an idle vibe seat in its
# deliberate self.sleep was restarted as S4 every 16 min; a sleep is idle, S1
# still catches its unread mail
ctx s4s; hb in-tool 0 "| .tool = \"self.sleep\" | .tool_since = \"$(iso $((T0 - 960)))\""
nohit "S4 a vibe self.sleep 16 min long is idle, not a stuck call" s4 m-900
ctx s4sc; hb in-tool 0 "| .tool = \"file_system.bash\" | .tool_since = \"$(iso $((T0 - 960)))\""
hit "S4 control: a vibe file_system.bash 16 min long is still stuck" s4 m-900
# 6.2 c-486 2026-10-07: Stop at 11:00:11, then a PreToolUse at 11:00:14
# with no PostToolUse and NO tool_use in the transcript; the session idle at
# its prompt (2 background shells) was Escaped 15 min later. The transcript
# structure is c-486's (types, order, offsets), the call at T0 - 960.
s4tu() { printf '{"type":"assistant","timestamp":"%s.352Z","message":{"content":[{"type":"tool_use","id":"%s","name":"Bash"}]}}\n' "$(iso "$1" | tr -d Z)" "$2"; }
s4tr() { printf '{"type":"user","timestamp":"%s.730Z","message":{"content":[{"type":"tool_result","tool_use_id":"%s","content":"%s"}]}}\n' "$(iso "$1" | tr -d Z)" "$2" "${3:-ok}"; }
s4txt() { printf '{"type":"assistant","timestamp":"%s.063Z","message":{"content":[{"type":"text","text":"done 14.00"}]}}\n' "$(iso "$1" | tr -d Z)"; }
s4c486() {
  s4tu $((T0 - 965)) toolu_a; s4tr $((T0 - 965)) toolu_a
  printf '{"type":"attachment","timestamp":"%s.807Z"}\n' "$(iso $((T0 - 965)) | tr -d Z)"
  s4txt $((T0 - 963))
  printf '{"type":"system","subtype":"stop_hook_summary","timestamp":"%s.445Z"}\n' "$(iso $((T0 - 963)) | tr -d Z)"
}
s4hb() { hb in-tool "$1" "| .tool = \"Bash\" | .tool_since = \"$(iso $((T0 - $1)))\"" "$1"; }
ctx s4i; s4hb 960; s4c486 > "$C/transcript"
nohit "6.2 c-486: an in-tool heartbeat with no open tool_use (idle after a Stop) is not S4" s4
ctx s4j; s4hb 960; { s4tu $((T0 - 960)) toolu_b; s4tr $((T0 - 955)) toolu_b "[Request interrupted by user for tool use]"; } > "$C/transcript"
nohit "6.2 an interrupted call (its tool_result written, no PostToolUse) is not S4" s4
ctx s4k; s4hb 960; { s4c486; s4tu $((T0 - 960)) toolu_c; } > "$C/transcript"
hit "6.2 control: the same transcript plus the call's open tool_use (a stuck foreground Bash)" s4
ctx s4l; s4hb 960; { s4tu $((T0 - 990)) toolu_d; s4tu $((T0 - 960)) toolu_e; s4tr $((T0 - 980)) toolu_d; } > "$C/transcript"
hit "6.2 control: two parallel calls, one answered and one still open" s4
ctx s4u; s4hb 960; echo '{"type":"message","role":"assistant","ts":"2027-01-15T07:44:00Z"}' > "$C/transcript"
hit "6.2 control: a transcript with no claude entries (another harness) falls back to the heartbeat" s4
# SPL-8956, c-269@sat 2026-12-21: every hook cancelled from 22:58Z froze the
# heartbeat "in-tool Bash since 22:59:15Z"; the seat went idle, was woken at
# 23:30Z and a fresh foreground Bash at 23:32:32Z was timed from 22:59 (HIT at
# "35 min"). S4 times the oldest OPEN transcript tool_use, not tool_since.
s4bg() {  # a run_in_background Bash: its tool_result (the background id) comes at once
  printf '{"type":"assistant","timestamp":"%s.231Z","message":{"content":[{"type":"tool_use","id":"toolu_bg","name":"Bash","input":{"command":"nuxt generate","run_in_background":true}}]}}\n' "$(iso $((T0 - 2085)) | tr -d Z)"
  s4tr $((T0 - 2084)) toolu_bg "Command running in background with ID: b1"
  s4txt $((T0 - 2000))
}
ctx s4f; s4hb 2085; { s4bg; s4tu $((T0 - 88)) toolu_f; } > "$C/transcript"
nohit "SPL-8956: a heartbeat frozen in-tool 34 min, the open foreground Bash 88 s old, is not S4" s4
ctx s4bgc; s4hb 2085; s4bg > "$C/transcript"
nohit "SPL-8956: a run_in_background Bash whose result came back, then later turns, is not S4" s4
ctx s4fc; s4hb 2085; { s4bg; s4tu $((T0 - 960)) toolu_f; } > "$C/transcript"
hit "SPL-8956 control: the same frozen heartbeat, the open Bash 16 min old (cap 15)" s4

# S5: the same call with the same result 5 times in the last 8
calls() { jq -nc --argjson n "$1" --argjson m "$2" '[range(0; $m) | {sig: "aa11", res: "x1", ts: "2027-01-15T07:5\(.)"}] + [range(0; $n) | {sig: "bb22", res: "y2", ts: "2027-01-15T07:59:0\(.)"}]'; }
ctx s5; hb working 10 "| .calls = $(calls 5 3)"
hit "S5 five repeats of the newest call in the last 8" s5
ctx s5c; hb working 10 "| .calls = $(calls 4 4)"
nohit "S5 control: four repeats" s5
# SPL-5335 (a topic seat, 2026-11-11, n=1): 8 pokes, each answered in its own turn
# by the same `spool recv ... >/dev/null; echo ok`: the same call and result 8
# times, but a user prompt (heartbeat turn_since) before the last one
ccalls() { jq -nc --argjson n "$1" --arg t0 "$T0" '[range(0; $n) | {sig: "cc33", res: "z3", ts: ((($t0 | tonumber) - 10 * ($n - .)) | todate)}]'; }
ctx s5t; hb working 5 "| .calls = $(ccalls 8) | .turn_since = \"$(iso $((T0 - 15)))\""
nohit "S5 8 identical calls, a new turn before the last: counts the current turn only" s5
ctx s5tc; hb working 5 "| .calls = $(ccalls 8) | .turn_since = \"$(iso $((T0 - 90)))\""
hit "S5 control: the same 8 calls inside ONE turn (a real loop)" s5
# the edges (R7 N2): a call in the prompt's own second is in the turn; a ts
# the filter cannot read counts, so a malformed stamp never hides a loop
ctx s5te; hb working 5 "| .calls = $(ccalls 5) | .turn_since = \"$(iso $((T0 - 50)))\""
hit "S5 the oldest of 5 calls in the same second as turn_since: counted" s5
ctx s5tu; hb working 5 "| .calls = ($(ccalls 5) | map(.ts = \"not-a-time\")) | .turn_since = \"$(iso $((T0 - 15)))\""
hit "S5 turn_since set, an unreadable call ts: the call counts" s5

# S6: unsent text in the input box
ctx s6; hb idle 900; echo ": 'SPOOL c-900: 1 new message (task 9b3e7d10)'" > "$C/input"; echo 150 > "$C/input_age"
hit "S6 a poke line sat 150 s in an idle agent's box" s6
grep -q 'poke=1' <<<"$(run_s s6)" && pass "S6 names it poke-shaped" || fail "S6 poke=1"
echo 30 > "$C/client_age"
nohit "6.2 a human client active 30 s ago: no S6" s6
ctx s6h; hb idle 900; echo "please also check the wui" > "$C/input"; echo 400 > "$C/input_age"
grep -q 'poke=0' <<<"$(run_s s6)" && pass "S6 other text is poke=0 (never cleared)" || fail "S6 poke=0"
ctx s6c; hb idle 900; echo "x" > "$C/input"; echo 60 > "$C/input_age"
nohit "S6 control: text held 60 s" s6
# agy's empty prompt reads back as ">" (a-323/a-324: 34000 s of noise); control: text after it
ctx s6g; hb idle 900; echo ">" > "$C/input"; echo 34000 > "$C/input_age"
nohit "S6 a bare prompt glyph '>' is an empty box" s6
echo "> fix the wui" > "$C/input"
hit "S6 control: text after the glyph is text" s6
# SPL-7645: a composer holding ONLY "[Pasted text #N +k lines]" (or #N) from OUR
# own poke (matched against per-pane last_poke) is poke=1; any human paste or
# mixed draft stays poke=0 and is never cleared.
ctx s6fp; hb idle 900 "| .turn_since = \"$(iso $((T0 - 400)))\""
echo '[Pasted text #1 +2 lines]' > "$C/input"; echo 150 > "$C/input_age"
printf '%s\t%s\t%s\t%s\t%s\n' "$((T0 - 160))" c-900 %9 240 keys > "$C/last_poke"
grep -q '^HIT S6 poke=1 ' <<<"$(run_s s6)" && pass "S6 SPL-7645: folded paste matching our last_poke is poke=1" || fail "S6 folded poke=1: $(run_s s6)"
echo '[Pasted text #2 +1 line]' > "$C/input"
grep -q '^HIT S6 poke=1 ' <<<"$(run_s s6)" && pass "S6 SPL-7645: singular '+1 line' placeholder is poke=1" || fail "S6 +1 line: $(run_s s6)"
echo '[Pasted text #9]' > "$C/input"
grep -q '^HIT S6 poke=1 ' <<<"$(run_s s6)" && pass "S6 SPL-7645: bare '[Pasted text #N]' placeholder is poke=1" || fail "S6 bare #N: $(run_s s6)"
echo '[Pasted text #1 +2 lines] plus my own note' > "$C/input"
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: placeholder plus human text is poke=0" || fail "S6 mixed text: $(run_s s6)"
printf '[Pasted text #1 +2 lines]\nmy second line\n' > "$C/input"
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: placeholder plus second line is poke=0" || fail "S6 multiline: $(run_s s6)"
echo '[Pasted text #1 +2 lines]' > "$C/input"
rm -f "$C/last_poke"
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: folded paste with no last_poke (human) is poke=0" || fail "S6 no last_poke: $(run_s s6)"
hb idle 900 "| .turn_since = \"$(iso $((T0 - 900)))\""
printf '%s\t%s\t%s\t%s\t%s\n' "$((T0 - 600))" c-900 %9 240 keys > "$C/last_poke"
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: stale last_poke (outside window) is poke=0" || fail "S6 stale last_poke: $(run_s s6)"
hb idle 900 "| .turn_since = \"$(iso $((T0 - 400)))\""
printf '%s\t%s\t%s\t%s\t%s\n' "$((T0 - 160))" c-901 %9 240 keys > "$C/last_poke"
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: last_poke for another id is poke=0" || fail "S6 wrong id: $(run_s s6)"
printf '%s\t%s\t%s\t%s\t%s\n' "$((T0 - 160))" c-900 %8 240 keys > "$C/last_poke"
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: last_poke for another pane is poke=0" || fail "S6 wrong pane: $(run_s s6)"
printf '%s\t%s\t%s\t%s\t%s\n' "$((T0 - 160))" c-900 %9 240 keys > "$C/last_poke"
hb idle 900 "| .turn_since = \"$(iso $((T0 - 155)))\""
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: a turn started after last_poke (submitted) is poke=0" || fail "S6 turn after poke: $(run_s s6)"
hb idle 900 "| .turn_since = \"$(iso $((T0 - 400)))\""
echo 155 > "$C/client_age"
grep -q '^HIT S6 poke=0 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: human client active at/after last_poke is poke=0" || fail "S6 client active: $(run_s s6)"
echo 600 > "$C/client_age"
grep -q '^HIT S6 poke=1 ' <<<"$(run_s s6)" && pass "S6 SPL-7645 control: human client idle long before last_poke is poke=1" || fail "S6 client old: $(run_s s6)"

# S7: a modal dialog
ctx s7; cp "$FX/modal-auto-mode.pane" "$C/pane"
hit "S7 the auto-mode offer as a dialog" s7
grep -q 'modal=1' <<<"$(run_s s7)" && pass "S7 the offer is dismissable (modal=1)" || fail "S7 modal=1"
ctx s7c; cp "$FX/modal-mention.pane" "$C/pane"
nohit "S7 control: the same words quoted in the transcript above the prompt" s7
# the autocompact offer (SPL-5427, c-001@sat 2026-11-13): modal=1, so one
# Escape ("not now"); its unnumbered "❯ Keep auto" is no composer
ctx s7a; cp "$FX/modal-autocompact.pane" "$C/pane"
grep -q '^HIT S7 modal=1 We recommend compacting earlier' <<<"$(run_s s7)" && pass "S7 the autocompact offer is dismissable (modal=1)" || fail "S7 autocompact: $(run_s s7)"
ctx s7al; cp "$FX/modal-autocompact-lower.pane" "$C/pane"
grep -q '^HIT S7 modal=1 We recommend compacting earlier' <<<"$(run_s s7)" && pass "S7 the autocompact offer, cursor on 400k: still modal=1" || fail "S7 autocompact lower: $(run_s s7)"
# the same offer in a vertical split (c-660@sat ~10:00Z, n=2): every line ends in │
ctx s7as; cp "$FX/modal-autocompact-split.pane" "$C/pane"
grep -q '^HIT S7 modal=1 We recommend compacting earlier' <<<"$(run_s s7)" && pass "S7 the autocompact offer in a split pane: modal=1" || fail "S7 autocompact split: $(run_s s7)"
ctx s7aq; cp "$FX/modal-autocompact-quote.pane" "$C/pane"
nohit "S7 control: the autocompact offer quoted in a reply above the prompt" s7
ctx s7t; cp "$FX/trust.pane" "$C/pane"
grep -q '^HIT S7 modal=0' <<<"$(run_s s7)" && pass "S7 the trust screen blocks (modal=0: no Escape)" || fail "S7 trust"
# the default-mode offer of 2026-10-06/07 (five seats frozen for hours)
ctx s7d; cp "$FX/modal-default-mode.pane" "$C/pane"
grep -q '^HIT S7 modal=2 cursor=yes ' <<<"$(run_s s7)" && pass "S7 the default-mode offer: modal=2, cursor on Yes" || fail "S7 offer: $(run_s s7)"
cp "$FX/modal-default-mode-no.pane" "$C/pane"
grep -q '^HIT S7 modal=2 cursor=no ' <<<"$(run_s s7)" && pass "S7 the offer with the cursor on No: cursor=no" || fail "S7 offer no: $(run_s s7)"
sed 's/^\( *\)❯ 2\. No, keep bypass permissions/\1❯ No, keep bypass permissions/; s/^\( *\)1\. Yes/\1Yes/' "$FX/modal-default-mode-no.pane" > "$C/pane"
grep -q '^HIT S7 modal=2 cursor=no ' <<<"$(run_s s7)" && pass "S7 unnumbered options: the No cursor is not a composer" || fail "S7 unnumbered: $(run_s s7)"
ctx s7q; cp "$FX/modal-default-quote.pane" "$C/pane"
nohit "S7 control: the offer quoted in a reply above the prompt" s7
{ cat "$FX/modal-default-quote.pane"; printf '\n%.0s' 1 2 3; tail -n 9 "$FX/modal-default-mode.pane"; } > "$C/pane"
grep -q '^HIT S7 modal=2 ' <<<"$(run_s s7)" && pass "S7 control: the same screen with the live dialog at the bottom hits" || fail "S7 quote control: $(run_s s7)"

# S8: the hook is silent
tr_ok() { printf '{"type":"assistant","timestamp":"%s","message":{"content":[{"type":"text","text":"ok"}]}}\n' "$(iso $((T0 - $1)))"; }
ctx s8; tr_ok 60 > "$C/transcript"
hit "S8 transcript progress 60 s ago, no heartbeat.json" s8
ctx s8c; tr_ok 60 > "$C/transcript"; hb working 60
nohit "S8 control: the heartbeat moved with it" s8
ctx s8o; tr_ok 60 > "$C/transcript"; hb working 900 "" 900
hit "S8 a heartbeat 900 s old while the transcript progresses" s8
ctx s8i; tr_ok 3600 > "$C/transcript"
nohit "S8 control: an idle agent (no progress for an hour) is not a gap" s8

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
    SETTLE_PASSES=$i
    [[ -z "$left" ]] && return 0
    sleep 0.1
  done
  fail "settle: takeover(s) of ${left% } started, not finished after ${SETTLE_MAX:-60} s"
}

# 3. a tick: one line per agent, wd.<id>, other boxes and retiring windows skipped
reset_box
agent c-901 %1 4001; agent c-902 %2 4002
printf '%%3\t6003\t$1\tc-903@box2 remote lane\tssh\n%%4\t6004\t$1\tc-901-2009Z-retiring\tsh\n' >> "$T/tmux/panes"
out="$(wd)"
[[ "$(grep -c '^c-90[12] OK' <<<"$out")" == 2 ]] && pass "3 one OK line per live agent" || fail "3 lines: $out"
grep -q 'c-903\|retiring' <<<"$out" && fail "3 a window of another box or a retiring one was checked: $out" || pass "3 another box's window and a retiring window are not checked"
[[ "$(cut -f1 "$D/wd/tick/agents" | tr '\n' ' ')" == "c-901 c-902 " ]] && pass "3 the agent list is exactly the two local agents" || fail "3 agents: $(cat "$D/wd/tick/agents")"
grep -q 'ERR-TRAP' <<<"$out" && fail "3 the ERR trap fired: $out" || pass "3 the tick runs clean under set -E + ERR trap"
[[ "$(cat "$D/wd.c-901")" == "OK $T0" ]] && pass "3 wd.c-901 reads 'OK <epoch>'" || fail "3 wd file: $(cat "$D/wd.c-901" 2>/dev/null)"
grep -q "c-901 OK" "$D/wd.log" && pass "3 the verdict line is in wd.log" || fail "3 wd.log"

# 3. an agent outside any agent window is found by its process, its pane by
# the process tree; the tick does not wait for ./run's tee process substitution
reset_box; agent c-905 %5 4005
printf '%%5\t5005\t$1\tbash\tsh\n' > "$T/tmux/panes"
out="$(wd)"
grep -qx "c-905	4005	%5" "$D/wd/tick/agents" && grep -q '^c-905 OK' <<<"$out" && pass "3 a process-only agent is checked in its pane (ppid chain)" || fail "3 proc-only: $(cat "$D/wd/tick/agents") / $out"
# The event, not a stopwatch (SPL-5525): the tick has returned while the
# process substitution (its pid in subst.pid) still runs, so it did not wait
# for it. A tick that waited returns only once that sleep has ended.
rm -f "$T/subst.pid"
env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" LEASE_PROC_ROOT="$T/proc" WD_PS_CMD="$T/bin/ps" \
  ROTATE_TMUX="$T/bin/tmux" WD_SEND="$T/bin/send" LEASE_TRANSCRIPT_CMD="$T/bin/tr" LEASE_NOW="$T0" WD_TICKS=1 SUBST_PID="$T/subst.pid" bash -c '
  do_log() { echo "$*"; }
  exec > >(cat) 2> >(echo "$BASHPID" > "$SUBST_PID"; exec sleep 60)
  source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"; do_spl_watchdog' >/dev/null 2>&1
wait_event 5 test -s "$T/subst.pid"; sp="$(cat "$T/subst.pid" 2>/dev/null)"
[[ "$sp" =~ ^[0-9]+$ ]] && kill -0 "$sp" 2>/dev/null && pass "3 a tick under a long-lived process substitution ends while it still runs" || fail "3 the tick waited for a process substitution (pid '${sp}' gone)"
[[ "$sp" =~ ^[0-9]+$ ]] && kill "$sp" 2>/dev/null

# 3. a drill beside the live loop: WD_ONLY checks the named ids only, and
# WD_STATE_DIR keeps its own lock; control: without WD_ONLY every agent
reset_box; agent c-906 %1 4006; agent c-907 %2 4007
out="$(WD_ONLY="c-907" WD_STATE_DIR="$T/drill" wd)"
grep -q '^c-907 OK' <<<"$out" && ! grep -q 'c-906' <<<"$out" && [[ -e "$T/drill/run.lock" && ! -e "$D/wd/run.lock" ]] &&
  pass "3 WD_ONLY=c-907 checks c-907 only, in WD_STATE_DIR" || fail "3 WD_ONLY: $out"
exec 8>>"$D/wd/run.lock"; flock -n 8
out="$(WD_ONLY="c-906 c-907" WD_STATE_DIR="$T/drill" wd)"
exec 8>&-
grep -q '^c-906 OK' <<<"$out" && grep -q '^c-907 OK' <<<"$out" && pass "3 a drill runs while the live loop holds its lock" || fail "3 drill beside the loop: $out"
out="$(wd)"
grep -q '^c-906 OK' <<<"$out" && grep -q '^c-907 OK' <<<"$out" && pass "3 control: without WD_ONLY both are checked" || fail "3 WD_ONLY control: $out"

# 4. S3: pending on tick 1, takeover on tick 2; a dry run only says would
reset_box; agent c-911 %1 -
NOW=$T0 out1="$(wd)"; NOW=$((T0 + 30)) out2="$(DRY=1 wd)"
grep -q 'c-911 OK (pending S3 1/2' <<<"$out1" && pass "4 S3 is pending on its first tick (debounce 2)" || fail "4 pending: $out1"
grep -q 'c-911 HIT S3 .*would takeover (dry run)' <<<"$out2" && pass "4 tick 2: HIT S3, a dry run only says 'would takeover'" || fail "4 dry: $out2"
[[ ! -s "$T/takeovers" ]] && pass "4 the dry run took nobody over" || fail "4 dry run took over"
[[ "$(cat "$D/wd.c-911")" == "HIT S3 $((T0 + 30))" ]] && pass "4 wd.c-911 reads 'HIT S3 <epoch>'" || fail "4 wd: $(cat "$D/wd.c-911")"
NOW=$((T0 + 60)) out3="$(wd)"; settle
grep -q 'c-911 HIT S3 .*-> takeover$' <<<"$out3" && grep -qx 'takeover c-911 S3' "$T/takeovers" && pass "4 DRY_RUN=0: S3 takes over (ID + REASON)" || fail "4 takeover: $out3 / $(cat "$T/takeovers" 2>/dev/null)"
NOW=$((T0 + 90)) wd >/dev/null
[[ "$(grep -c . "$T/takeovers")" == 1 ]] && pass "4 one takeover per episode" || fail "4 twice: $(cat "$T/takeovers")"

# 4. the box going down (SPL-7374): a bare shell for two ticks while systemd
# reports `stopping` (the weekly restart's reboot, 2026-12-06 02:36Z, 8 lanes
# taken over mid power-off): one SKIP line per tick, nothing judged, no
# takeover, no send; control: the same box running again takes it over
reset_box; agent c-914 %1 -
NOW=$T0 out1="$(WD_SYSTEM_STATE_CMD="echo stopping" wd)"; NOW=$((T0 + 30)) out2="$(WD_SYSTEM_STATE_CMD="echo stopping" wd)"; settle
[[ "$(grep -c 'SKIP shutdown in progress (systemctl is-system-running: stopping)' "$D/wd.log")" == 2 ]] && ! grep -q 'c-914' <<<"$out1$out2" &&
  [[ ! -s "$T/takeovers" && ! -s "$T/sent" ]] && ! grep -q ' TAKEOVER ' "$D/wd.log" &&
  pass "4 stopping: 2 ticks of a bare shell, one SKIP line each, no takeover, no send" || fail "4 stopping: $out1 / $out2 / $(cat "$D/wd.log") / $(cat "$T/takeovers" 2>/dev/null)"
NOW=$((T0 + 60)) wd >/dev/null; NOW=$((T0 + 90)) out="$(wd)"; settle
grep -q 'c-914 HIT S3 .*-> takeover$' <<<"$out" && grep -qx 'takeover c-914 S3' "$T/takeovers" &&
  pass "4 control: running again, S3 takes c-914 over on its second tick" || fail "4 stopping control: $out / $(cat "$T/takeovers" 2>/dev/null)"

# 4. S3 (spec 102 4.3, T005): an agent that ran /exit-clean (lifetime/done)
# and left a bare shell is never taken over (a-479, a-480); control: the
# same window without the marker is
reset_box; agent c-912 %1 -; agent c-913 %2 -
printf 'c-912\tclaude\t%%1\t/tmp\t20270115T070000Z\nc-913\tclaude\t%%2\t/tmp\t20270115T070000Z\n' > "$S/registry.tsv"
mkdir -p "$S/c-912/lifetime"; touch -d "@$((T0 - 60))" "$S/c-912/lifetime/done"
NOW=$T0 wd >/dev/null; NOW=$((T0 + 30)) out="$(wd)"; settle
grep -q '^c-912 OK' <<<"$out" && ! grep -q 'takeover c-912' "$T/takeovers" 2>/dev/null && pass "4 a done marker: 2 ticks of a bare shell, no takeover" || fail "4 done: $out"
grep -q 'c-913 HIT S3 .*-> takeover$' <<<"$out" && grep -qx 'takeover c-913 S3' "$T/takeovers" && pass "4 control: no done marker -> HIT S3, takeover" || fail "4 done control: $out"
rm -f "$S/registry.tsv"

# S2 never takes over; ONE blocker to the orchestrator
reset_box; agent c-912 %1 4012 claude 3600 "$FL/login-expired-2026-10-05.pane"; cp "$FL/login-expired.jsonl" "$T/tr.4012"
for k in 0 1 2 3; do NOW=$((T0 + 30 * k)) out="$(wd)"; done
grep -q 'c-912 HIT S2 kind=login' <<<"$out" && pass "4 S2 on the login screen" || fail "4 S2: $out"
[[ ! -s "$T/takeovers" ]] && pass "4 S2 never takes over (4 ticks)" || fail "4 S2 took over"
[[ "$(grep -c -- '--to orchestrator --kind note --ask blocker --task wd-c-912' "$T/sent")" == 1 ]] && pass "4 S2 sends ONE blocker to the orchestrator" || fail "4 S2 sends: $(cat "$T/sent" 2>/dev/null)"
grep -q 'box box1, pane %1' "$T/sent" && pass "4 the blocker names the box and the pane" || fail "4 blocker text"

# S1 rings at 120 s, takes over at 240 s (control: 90 s does nothing)
reset_box; agent c-913 %1 4013
echo '{"type":"assistant","timestamp":"2027-01-15T07:00:00Z","message":{"content":[{"type":"text","text":"done"}]}}' > "$T/tr.4013"
touch -d "@$((T0 - 90))" "$S/c-913/inbox/m.json"
out="$(wd)"
grep -q 'c-913 OK' <<<"$out" && [[ ! -s "$T/sent" ]] && pass "4 S1 control: a message 90 s old, no ring" || fail "4 S1 90: $out"
NOW=$((T0 + 40)) out="$(wd)"
grep -q 'c-913 HIT S1 age=130 .*-> ring' <<<"$out" && grep -q -- '--poke-only --from .* --to c-913' "$T/sent" && pass "4 S1 rings at 130 s" || fail "4 S1 ring: $out"
NOW=$((T0 + 160)) out="$(wd)"; settle
grep -qx 'takeover c-913 S1' "$T/takeovers" && pass "4 S1 takes over at 250 s" || fail "4 S1 takeover: $out"
# the dry-run false positives at tick level, on real inbox JSON (spl_wd_inbox)
# g-343: a note waits 250 s: no ring, no takeover; control: the same as a task rings
reset_box; agent c-916 %1 4016
echo '{"type":"assistant","timestamp":"2027-01-15T07:00:00Z","message":{"content":[{"type":"text","text":"done"}]}}' > "$T/tr.4016"
echo '{"v":1,"kind":"note","from":"c-002","to":"c-916","body":"fyi"}' > "$S/c-916/inbox/n.json"
touch -d "@$((T0 - 250))" "$S/c-916/inbox/n.json"
out="$(wd)"
grep -q 'c-916 OK' <<<"$out" && [[ ! -s "$T/sent" && ! -s "$T/takeovers" ]] && pass "4 a note 250 s unread: OK, no ring, no takeover" || fail "4 note: $out"
grep -q '^[0-9]* n.json note c-002$' "$D/wd/ctx/c-916/inbox" && pass "4 the ctx inbox carries kind and from" || fail "4 ctx inbox: $(cat "$D/wd/ctx/c-916/inbox")"
echo '{"v":1,"kind":"task","from":"c-002","to":"c-916","body":"do"}' > "$S/c-916/inbox/n.json"
touch -d "@$((T0 - 250))" "$S/c-916/inbox/n.json"
out="$(wd)"; settle
grep -qx 'takeover c-916 S1' "$T/takeovers" && pass "4 control: the same as a task 250 s unread is taken over" || fail "4 task control: $out"
# c-001: its own asks re-raise (from == to) waits 1400 s while idle: not a job
reset_box; agent c-917 %1 4017
echo '{"type":"assistant","timestamp":"2027-01-15T07:00:00Z","message":{"content":[{"type":"text","text":"done"}]}}' > "$T/tr.4017"
echo '{"v":1,"kind":"blocker","from":"c-917","to":"c-917","body":"ASKS STILL OPEN"}' > "$S/c-917/inbox/r.json"
touch -d "@$((T0 - 1400))" "$S/c-917/inbox/r.json"
out="$(wd)"
grep -q 'c-917 OK' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "4 an id's own re-raise 1400 s unread: OK, no takeover" || fail "4 self: $out"
# g-366: a task waits 375 s, no heartbeat, no transcript: ring only, never takeover
reset_box; agent c-918 %1 4018
echo '{"v":1,"kind":"task","from":"c-002","to":"c-918","body":"stop"}' > "$S/c-918/inbox/s.json"
touch -d "@$((T0 - 375))" "$S/c-918/inbox/s.json"
out="$(wd)"; NOW=$((T0 + 30)) out2="$(wd)"; settle
grep -q 'c-918 HIT S1 age=375 prog=unknown .*-> ring$' <<<"$out" && grep -q -- '--poke-only --from .* --to c-918' "$T/sent" &&
  [[ ! -s "$T/takeovers" ]] && grep -q 'c-918 HIT S1 .*ring done' <<<"$out2" &&
  pass "4 progress unknown: S1 rings once, no takeover at 375 s and 405 s" || fail "4 unknown: $out / $out2 / $(cat "$T/takeovers" 2>/dev/null)"
echo '{"type":"assistant","timestamp":"2027-01-15T07:00:00Z","message":{"content":[{"type":"text","text":"done"}]}}' > "$T/tr.4018"
NOW=$((T0 + 60)) out="$(wd)"; settle
grep -qx 'takeover c-918 S1' "$T/takeovers" && pass "4 control: with a known stale progress the same wait is taken over" || fail "4 unknown control: $out"

# S4: Escape, then takeover 60 s later
reset_box; agent c-914 %1 4014
jq -n --arg s "$(iso $((T0 - 1000)))" '{v: 1, id: "c-914", pid: 4014, state: "in-tool", ts: $s, progress_ts: $s, tool: "Bash", tool_since: $s, calls: []}' > "$S/c-914/heartbeat.json"
out="$(wd)"
grep -q 'c-914 HIT S4 .*-> esc$' <<<"$out" && grep -qx 'keys %1 Escape' "$T/tmux/log" && pass "4 S4 sends Escape once" || fail "4 S4 esc: $out"
NOW=$((T0 + 30)) out="$(wd)"
[[ "$(grep -c Escape "$T/tmux/log")" == 1 && ! -s "$T/takeovers" ]] && pass "4 S4 30 s later: no second Escape, no takeover yet" || fail "4 S4 30: $out"
NOW=$((T0 + 60)) out="$(wd)"; settle
grep -qx 'takeover c-914 S4' "$T/takeovers" && pass "4 S4 still in the call 60 s later: takeover" || fail "4 S4 takeover: $out"
# SPL-4015 (orch panel row B2): a heartbeat is read only when its .id and .pid
# are the process judged. RED CONTROL: before SPL-4015 a g-914 beat in
# c-914's dir (a letter link) was read as c-914's and S4 fired on it
reset_box; agent c-914 %1 4014
jq -n --arg s "$(iso $((T0 - 1000)))" '{v: 1, id: "g-914", pid: 4014, state: "in-tool", ts: $s, progress_ts: $s, tool: "Bash", tool_since: $s, calls: []}' > "$S/c-914/heartbeat.json"
out="$(wd)"
[[ ! -e "$D/wd/ctx/c-914/heartbeat" ]] && ! grep -q 'c-914 HIT S4' <<<"$out" &&
  pass "4 a heartbeat whose .id is another letter (g-914) is not read: no S4" || fail "4 id mismatch: $out"
reset_box; agent c-914 %1 4014
jq -n --arg s "$(iso $((T0 - 1000)))" '{v: 1, id: "c-914", pid: 4014, state: "in-tool", ts: $s, progress_ts: $s, tool: "Bash", tool_since: $s, calls: []}' > "$S/c-914/heartbeat.json"
out="$(wd)"
[[ -s "$D/wd/ctx/c-914/heartbeat" ]] && grep -q 'c-914 HIT S4' <<<"$out" &&
  pass "4 control: .id c-914 and .pid 4014 match: read, S4 fires" || fail "4 id control: $out"

# S7 the default-mode offer: settings back to bypass + takeover; No as the fallback
s7home() { rm -rf "${T:?}/home"; mkdir -p "$T/home/.claude"; echo '{"permissions":{"defaultMode":"auto","allow":["Bash"]},"model":"x"}' > "$T/home/.claude/settings.json"; }
export WD_SETTINGS_HOME="$T/home"
reset_box; s7home; agent c-915 %1 4015 claude 3600 "$FX/modal-default-mode.pane"
cp "$FX/modal-default-mode-no.pane" "$T/tmux/screen.%1.Down"
out="$(WD_KEY_WAIT=0 wd)"; settle
grep -q 'c-915 HIT S7 modal=2 cursor=yes .*-> settings;takeover$' <<<"$out" && grep -qx 'takeover c-915 S7' "$T/takeovers" && [[ ! -s "$T/tmux/log" ]] &&
  pass "4 S7 offer: a takeover, no key pressed" || fail "4 S7 takeover: $out / $(cat "$T/tmux/log" 2>/dev/null)"
jq -e '.permissions.defaultMode == "bypassPermissions" and .skipDangerousModePermissionPrompt == true and .model == "x" and .permissions.allow == ["Bash"]' "$T/home/.claude/settings.json" >/dev/null &&
  ls "$T/home/.claude/settings.json.bak-wd-"* >/dev/null 2>&1 && pass "4 S7 offer: settings.json back to bypass, other keys kept, a backup" || fail "4 S7 settings: $(cat "$T/home/.claude/settings.json")"
out="$(NOW=$((T0 + 60)) WD_KEY_WAIT=0 wd)"
[[ ! -s "$T/tmux/log" ]] && grep -q 'takeover started 60s ago' <<<"$out" && pass "4 S7 60 s into the takeover: no key" || fail "4 S7 60: $out"
out="$(NOW=$((T0 + 310)) WD_KEY_WAIT=0 wd)"
[[ "$(cat "$T/tmux/log")" == $'keys %1 Down\nkeys %1 Enter' ]] && pass "4 S7 the dialog outlives the takeover by 300 s: Down, the cursor on No, Enter" || fail "4 S7 310: $out / $(cat "$T/tmux/log" 2>/dev/null)"
# the takeover refused (held out: 3 restarts this hour): No at once, never Escape
reset_box; s7home; agent c-916 %1 4016 claude 3600 "$FX/modal-default-mode.pane"
cp "$FX/modal-default-mode-no.pane" "$T/tmux/screen.%1.Down"
mkdir -p "$S/c-916/lifetime"; printf '%s S3\n' $((T0 - 30)) $((T0 - 20)) $((T0 - 10)) > "$S/c-916/lifetime/restarts"
out="$(WD_KEY_WAIT=0 wd)"
grep -q 'c-916 HIT S7 .*takeover not done: held out.*;no$' <<<"$out" && [[ "$(cat "$T/tmux/log")" == $'keys %1 Down\nkeys %1 Enter' ]] &&
  pass "4 S7 takeover refused: Down, the cursor read on No, then Enter (no Escape)" || fail "4 S7 no: $out / $(cat "$T/tmux/log" 2>/dev/null)"
reset_box; s7home; agent c-920 %1 4020 claude 3600 "$FX/modal-default-mode.pane"
mkdir -p "$S/c-920/lifetime"; printf '%s S3\n' $((T0 - 30)) $((T0 - 20)) $((T0 - 10)) > "$S/c-920/lifetime/restarts"
out="$(WD_KEY_WAIT=0 wd)"
! grep -qE 'Enter|Escape' "$T/tmux/log" && grep -q 'c-920 HIT S7 .*no not done: cursor never reached No' <<<"$out" &&
  pass "4 S7 control: the cursor stays on Yes, no Enter is pressed" || fail "4 S7 stuck: $out / $(cat "$T/tmux/log" 2>/dev/null)"
reset_box; s7home; agent c-919 %1 4019 claude 3600 "$FX/modal-default-quote.pane"
out="$(WD_KEY_WAIT=0 wd)"; settle
[[ ! -s "$T/tmux/log" && ! -s "$T/takeovers" ]] && ! grep -q 'c-919 HIT S7' <<<"$out" &&
  jq -e '.permissions.defaultMode == "auto"' "$T/home/.claude/settings.json" >/dev/null &&
  pass "4 S7 control: a quoted offer gets no key, no takeover, no settings write" || fail "4 S7 quote: $out"
unset WD_SETTINGS_HOME

# S7 the autocompact offer (SPL-5427): one Escape, never Enter, no takeover,
# whichever option the cursor is on
for scr in modal-autocompact modal-autocompact-lower modal-autocompact-split; do
  reset_box; agent c-917 %1 4017 claude 3600 "$FX/$scr.pane"
  out="$(WD_KEY_WAIT=0 wd)"; settle
  [[ "$(cat "$T/tmux/log" 2>/dev/null)" == 'keys %1 Escape' && ! -s "$T/takeovers" ]] && grep -q 'c-917 HIT S7 modal=1 .*-> esc' <<<"$out" &&
    pass "4 S7 $scr: one Escape, no Enter, no takeover" || fail "4 S7 $scr: $out / $(cat "$T/tmux/log" 2>/dev/null)"
done
reset_box; agent c-918 %1 4018 claude 3600 "$FX/modal-autocompact-quote.pane"
out="$(WD_KEY_WAIT=0 wd)"; settle
[[ ! -s "$T/tmux/log" ]] && ! grep -q 'c-918 HIT S7' <<<"$out" &&
  pass "4 S7 control: a quoted autocompact offer gets no key" || fail "4 S7 autocompact quote: $out"

# settle() waits on the takeover's own done line, not a fixed 2 s (SPL-5341:
# under load a takeover outlived the cap); a tick that started none returns at once
reset_box; agent c-911 %1 -; echo 3 > "$T/takeover.slow"
NOW=$T0 wd >/dev/null; s0=$SECONDS; NOW=$((T0 + 30)) out="$(wd)"; settle; el=$((SECONDS - s0))
grep -qx 'takeover c-911 S3' "$T/takeovers" && [[ "$(cat "$S/c-911/lifetime/restarts" 2>/dev/null)" == "$((T0 + 30)) S3" ]] && (( el >= 2 )) &&
  pass "4 settle: a takeover that takes 3 s is waited for, all its writes done (${el}s)" || fail "4 settle slow: $out / $(cat "$T/takeovers" 2>/dev/null) / ${el}s"
reset_box; agent c-912 %1 4012
NOW=$T0 out="$(wd)"; SETTLE_PASSES=x; settle
grep -q '^c-912 OK' <<<"$out" && [[ ! -s "$T/takeovers" ]] && [[ "$SETTLE_PASSES" == 0 ]] &&
  pass "4 settle control: no takeover started, settle returns at once (no wait pass)" || fail "4 settle fast: $out / passes=$SETTLE_PASSES"

# 5. guards, each with its control
reset_box; agent c-921 %1 -
echo "\$1 $((T0 - 20))" > "$T/tmux/clients"
NOW=$T0 wd >/dev/null; out="$(NOW=$((T0 + 30)) wd)"
grep -q 'c-921 HIT S3 .*would takeover (a human client was active' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "5 a human client active: no takeover" || fail "5 human: $out"
: > "$T/tmux/clients"
out="$(NOW=$((T0 + 60)) WD_NOW=$((T0 + 60)) ID=c-921 MIN=10 bash -c "source '$PROJ_ROOT/src/bash/run/spl-wd-hold.func.sh'; do_log() { echo \"\$*\"; }; SPOOL_ROOT='$S' do_spl_wd_hold")"
[[ "$(cat "$S/c-921/.human-hold")" == "$((T0 + 660))" ]] && pass "5 do_spl_wd_hold writes the hold's end" || fail "5 hold file: $out"
out="$(NOW=$((T0 + 60)) wd)"
grep -q 'would takeover (human hold for 10 min)' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "5 a human hold: no takeover" || fail "5 hold: $out"
ID=c-921 MIN=0 bash -c "source '$PROJ_ROOT/src/bash/run/spl-wd-hold.func.sh'; do_log() { :; }; SPOOL_ROOT='$S' do_spl_wd_hold"
out="$(NOW=$((T0 + 90)) wd)"; settle
[[ ! -e "$S/c-921/.human-hold" ]] && grep -qx 'takeover c-921 S3' "$T/takeovers" && pass "5 control: hold lifted (MIN=0), the takeover runs" || fail "5 lifted: $out"
# rotation: rotate.hold names the id; control: it names another id
reset_box; agent c-922 %1 -
echo "c-922 $((T0 - 60)) r1" > "$D/rotate.hold"
out="$(wd)"
grep -q 'c-922 SKIP rotation' <<<"$out" && pass "5 an id under rotation is skipped" || fail "5 rotation: $out"
echo "c-999 $((T0 - 60)) r1" > "$D/rotate.hold"
out="$(wd)"
grep -q 'c-922 OK (pending S3' <<<"$out" && pass "5 control: rotate.hold naming another id checks it" || fail "5 rotation control: $out"
echo "$(iso $((T0 - 120))) 20270115T0758Z-wd-c-922 SPAWN OK new pane" >> "$D/rotate.log"
out="$(wd)"
grep -q 'c-922 SKIP rotation: .*-wd-c-922 SPAWN' <<<"$out" && pass "5 a takeover in flight in rotate.log is skipped" || fail "5 rotate.log: $out"
echo "$(iso $((T0 - 100))) 20270115T0758Z-wd-c-922 DONE OK" >> "$D/rotate.log"; rm -f "$D/rotate.hold"
wd >/dev/null; out="$(wd)"
grep -q 'c-922 HIT S3' <<<"$out" && pass "5 control: its final DONE line ends the skip" || fail "5 done: $out"
# start grace: a session 60 s old; control: 200 s old
reset_box; agent c-923 %1 4023 claude 60 "$FX/trust.pane"
out="$(wd)"
grep -q 'c-923 SKIP start grace' <<<"$out" && pass "5 a session 60 s old is in its start grace" || fail "5 grace: $out"
reset_box; agent c-923 %1 4023 claude 200 "$FX/trust.pane"
out="$(wd)"
grep -q 'c-923 HIT S7 modal=0' <<<"$out" && pass "5 control: 200 s old, S7 fires" || fail "5 grace control: $out"
# a box back from a 2 h gap: debounces and graces reset; control: no gap
reset_box; agent c-924 %1 -
NOW=$T0 wd >/dev/null
out="$(NOW=$((T0 + 7200)) wd)"
grep -q 'c-924 SKIP resume grace' <<<"$out" && grep -q 'RESUME tick gap 7200s' "$D/wd.log" && pass "5 a 2 h tick gap: resume grace, logged" || fail "5 gap: $out"
NOW=$((T0 + 7290)) wd >/dev/null; NOW=$((T0 + 7380)) wd >/dev/null; out="$(NOW=$((T0 + 7410)) wd)"
grep -q 'c-924 HIT S3' <<<"$out" && pass "5 control: after the grace the debounce runs again (2 ticks)" || fail "5 gap control: $out"

# 6. limits (102 6.1): 3 restarts per id per hour; the fourth is held out
# (no expiry) + ONE blocker
settle; reset_box
lim() {
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" WD_SEND="$T/bin/send" \
    WD_TAKEOVER_CMD="$T/bin/takeover" LEASE_NOW="$1" bash -c '
    do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"; spl_wd_init >/dev/null
    spl_wd_takeover c-931 S3 "evidence"; echo "rc=$?"'
}
# cnt N: wait (60 s at most) until N takeovers of c-931 finished (its takeovers.done lines)
done_is() { [[ "$(grep -cx c-931 "$T/takeovers.done" 2>/dev/null)" == "$1" ]]; }
done_is_id() { [[ "$(grep -cx "$1" "$T/takeovers.done" 2>/dev/null)" == "$2" ]]; }
cnt() { wait_event 60 done_is "$1"; }
r1="$(lim "$T0")"; cnt 1; r2="$(lim $((T0 + 600)))"; cnt 2; r3="$(lim $((T0 + 900)))"; cnt 3; r4="$(lim $((T0 + 1200)))"; settle
[[ "$r1" == rc=0 && "$r2" == rc=0 && "$r3" == rc=0 ]] && pass "6 control: three restarts in an hour run (the third is under the limit)" || fail "6 first three: $r1 / $r2 / $r3"
[[ "$r4" == *"held out: 3 restarts"*"rc=1" ]] && [[ "$(grep -c . "$T/takeovers")" == 3 ]] && pass "6 the fourth is not done: held out" || fail "6 fourth: $r4 / $(cat "$T/takeovers")"
[[ "$(grep -c -- '--kind note --ask blocker --task wd-c-931' "$T/sent")" == 1 ]] && [[ -s "$S/c-931/lifetime/heldout" && -s "$D/wd/c-931.heldout" ]] &&
  pass "6 held out (lifetime/heldout) + ONE blocker to the orchestrator" || fail "6 blocker: $(cat "$T/sent" 2>/dev/null)"
reset_box; agent c-931 %1 -; mkdir -p "$S/c-931/lifetime"; echo "x 3 restarts" > "$S/c-931/lifetime/heldout"
TICK=9000 NOW=$T0 wd >/dev/null; out="$(TICK=9000 NOW=$((T0 + 7200)) wd)"
grep -q 'would takeover (held out until the admin clears it' <<<"$out" && pass "6 the hold does not expire: still held 2 h later" || fail "6 heldout 2 h: $out"
rm -f "$S/c-931/lifetime/heldout"; mkdir -p "$D/wd"; echo "$T0" > "$D/wd/c-931.heldout"
TICK=2000 NOW=$T0 wd >/dev/null; out="$(TICK=2000 NOW=$((T0 + 30)) wd)"
grep -q 'would takeover (held out after 2 takeovers' <<<"$out" && pass "6 a takeover's own hold (do_spl_wd_takeover) bars it for an hour" || fail "6 legacy gate: $out"
out="$(TICK=2000 NOW=$((T0 + 3630)) wd)"
grep -q 'c-931 HIT S3 .*-> takeover$' <<<"$out" && pass "6 control: an hour later that hold has expired" || fail "6 legacy control: $out"

# 6p (SPL-7358): a lane whose discussion the owner paused is never restarted,
# whatever the code (c-693 2026-12-04: S3 at 08:32Z, 4 min after the
# 08:28Z pause; c-752: S9 at 20:22Z): logged once, the pause's
# do_spl_paused_seats_free closes it. Control 6q: the topic live again, the
# restart runs. RED CONTROL 6r: without the check the paused lane restarts.
PT="aaaaaaaa-0000-4000-8000-000000000a01"
cat > "$T/bin/topic-paused" <<'EOF_TP'
#!/usr/bin/env bash
if [ -e "$T/topic.paused" ]; then echo '{"lanes":[],"topic_paused_at":"2026-12-04T08:28:00Z","topic_paused_by":"HUM-10"}'
else echo '{"lanes":[]}'; fi
EOF_TP
chmod +x "$T/bin/topic-paused"
ptk() {  # LEASE_NOW CODE [SNIPPET]
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" SPOOL_BOX_ENV="$S/box.env" WD_SEND="$T/bin/send" \
    WD_TAKEOVER_CMD="$T/bin/takeover" TOPIC_PAUSED_CMD="$T/bin/topic-paused" LEASE_NOW="$1" CODE="$2" SNIP="${3:-}" bash -c '
    do_log() { :; }; source "$PROJ_PATH/src/bash/run/spl-watchdog.func.sh"; spl_wd_init >/dev/null; eval "$SNIP"
    spl_wd_takeover c-935 "$CODE" "evidence"; echo "rc=$?"'
}
settle; reset_box; mkdir -p "$S/c-935/lifetime"; printf '# Lane\n\nAsk-Topic: %s\n' "$PT" > "$S/c-935/lifetime/brief.md"
touch "$T/topic.paused"
r1="$(ptk "$T0" S3)"; r2="$(ptk $((T0 + 90)) S3)"; r3="$(ptk $((T0 + 120)) S9)"
[[ "$r1" == *"paused: topic aaaaaaaa paused by HUM-10 since 2026-12-04T08:28:00Z: not restarted, the pause closes it"*"rc=1" && "$r3" == *"paused: "*"rc=1" ]] &&
  [[ ! -s "$T/takeovers" && "$(grep -c ' PAUSED-NO-RESTART c-935 S3: ' "$D/wd.log")" == 1 && "$(grep -c ' PAUSED-NO-RESTART c-935 S9: ' "$D/wd.log")" == 1 ]] &&
  pass "6p a paused lane: S3 and S9 restart nothing, logged once per code" || fail "6p: $r1 / $r2 / $r3 / $(cat "$T/takeovers" 2>/dev/null) / $(grep c-935 "$D/wd.log")"
rm -f "$T/topic.paused"
r4="$(ptk $((T0 + 150)) S3)"; wait_event 60 done_is_id c-935 1
[[ "$r4" == rc=0 && "$(grep -c '^takeover c-935 S3$' "$T/takeovers")" == 1 ]] && pass "6q control: the topic live again, the S3 restart runs" || fail "6q: $r4 / $(cat "$T/takeovers" 2>/dev/null)"
touch "$T/topic.paused"
r5="$(ptk $((T0 + 200)) S9 'spl_wd_paused_refuse() { return 1; }')"; wait_event 60 done_is_id c-935 2
[[ "$r5" == rc=0 && "$(grep -c '^takeover c-935 S9$' "$T/takeovers")" == 1 ]] && pass "6r RED CONTROL: without the check the paused lane is restarted (S9)" || fail "6r: $r5 / $(cat "$T/takeovers" 2>/dev/null)"
rm -f "$T/topic.paused"; settle

# 7. FR-014: a script that never ends costs the tick its timeout only
reset_box; agent c-941 %1 -; agent c-942 %2 -
# a script that runs until released (300 s at most, then it marks s9.capped):
# the tick has ended before the script could, or it waited for it (SPL-5525:
# the event, not a "< 30 s" stopwatch)
cp -r "$SIT" "$T/sit"; rm -f "$T/s9.release" "$T/s9.capped"
printf '#!/usr/bin/env bash\nfor _ in $(seq 3000); do [[ -e "$T/s9.release" ]] && exit 0; sleep 0.1; done\ntouch "$T/s9.capped"\n' > "$T/sit/s9.sh"
out="$(export WD_SITUATIONS="$T/sit" WD_SCRIPT_TIMEOUT=2; wd)"
[[ ! -e "$T/s9.capped" ]] && pass "7 FR-014: the tick ends (WD_SCRIPT_TIMEOUT=2) before a script that never finishes" || fail "7 the tick waited for the script to end"
touch "$T/s9.release"
grep -q 'c-941 OK (pending S3' <<<"$out" && grep -q 'c-942 OK (pending S3' <<<"$out" && [[ -s "$D/wd.c-941" && -s "$D/wd.c-942" ]] &&
  pass "7 the other scripts' verdicts are written" || fail "7 verdicts: $out"

# 8. S9 stuck (spec 102 8.3): the 2026-10-06 frozen pane with words no list
# knows. Every case below is a control of the hit: one input flipped.
s9ctx() {  # s9ctx <name> [poke age] [progress age] [pane age]: the hit, flipped by its args
  ctx "$1"; cp "$FX/s9-unknown-dialog.pane" "$C/pane"
  hb idle "${3:-660}" "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 3600)))\""
  echo "$(iso $((T0 - ${2:-600}))) note" > "$C/input_log"
  echo "${4:-600}" > "$C/pane_age"
}
s9ctx s9
hit "8 S9 hit: unknown dialog, progress 11 min old, a poke 10 min ago, no UserPromptSubmit after it" s9
grep -q '^HIT S9 input=600s prog=660s pane=600s rule=ups$' <<<"$(run_s s9)" && pass "8 S9 names its evidence" || fail "8 S9 evidence: $(run_s s9)"
nohit "8 control 1: today's S7 misses the same pane (the list-based guard)" s7
echo "$(iso $((T0 - 600))) refused-note" > "$C/input_log"
hit "8 S9 a poke refused on the dialog's cursor row (refused-note) counts as input that never reached the model" s9
# c-003 2026-10-14 (n=1): a note refused while the seat was mid-turn, read
# and archived by spool recv 20 s later, then an idle empty prompt
s9ctx s9r 645 625 601; hb idle 625 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 650)))\""
echo "$(iso $((T0 - 650))) task" > "$C/input_log"; echo "$(iso $((T0 - 645))) refused-note" >> "$C/input_log"
nohit "8 S9 c-003: a refused poke with progress after it and its file read is no input" s9
echo "$((T0 - 646)) m9.json note c-001" > "$C/inbox"
hit "8 S9 control: the same refusal with its file still unread counts" s9
rm -f "$C/inbox"; hb idle 660 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 650)))\""
hit "8 S9 control: a refusal on a dialog, no progress after it, inbox empty: still a hit" s9
echo "$(iso $((T0 - 600))) note" > "$C/input_log"
echo "$(iso $((T0 - 3600))) SessionStart starting" > "$C/hblog"
hit "8 S9 an old UserPromptSubmit before the poke does not answer it" s9
s9ctx s9c2; hb idle 660 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 500)))\""
nohit "8 control 2: a UserPromptSubmit after the poke (heartbeat turn_since)" s9
s9ctx s9c2l; echo "$(iso $((T0 - 590))) UserPromptSubmit working" > "$C/hblog"
nohit "8 control 2: a UserPromptSubmit after the poke (heartbeat.log)" s9
# SPL-7531 (c-105, restarted by S9 at 2026-12-07T18:09:35Z, n=1): the poke's
# input.log line is written AFTER its keystroke, so a model that takes the
# prompt at once logs its UserPromptSubmit at or before the stamp. An input
# within WD_S9_UPS_SLACK s (5) after the last UserPromptSubmit was taken.
for s9d in 1 0; do
  s9ctx "s9ups$s9d" $((628 - s9d)) 616 625; echo "$(iso $((T0 - 628))) UserPromptSubmit working" > "$C/hblog"
  nohit "8 S9 SPL-7531: a UserPromptSubmit ${s9d} s before the poke's stamp took it (no later progress, pane frozen 11 min)" s9
done
s9ctx s9upsc 618 616 625; echo "$(iso $((T0 - 628))) UserPromptSubmit working" > "$C/hblog"
grep -q '^HIT S9 input=618s ' <<<"$(run_s s9)" && pass "8 S9 SPL-7531 control: a poke 10 s after the last UserPromptSubmit (past the slack) still hits" ||
  fail "8 S9 SPL-7531 control: '$(run_s s9)'"
s9ctx s9upsr 627 660 625; echo "$(iso $((T0 - 628))) UserPromptSubmit working" > "$C/hblog"
echo "$(iso $((T0 - 627))) refused-note" > "$C/input_log"
hit "8 S9 SPL-7531 control: a REFUSED poke 1 s after the last UserPromptSubmit (no progress after it) typed nothing, gets no slack: still a hit" s9
s9ctx s9c3 600 660 300
nohit "8 control 3: the pane body changed after the poke (pane_age 300 s)" s9
ctx s9c4; cp "$FX/idle.pane" "$C/pane"; hb idle 10800 '| .harness = "claude"'; echo 10800 > "$C/pane_age"
out="$(run_s s9)"
[[ -z "$out" ]] && pass "8 control 4: idle pane, empty inbox, nothing typed, progress 3 h old: nothing" || fail "8 control 4: '$out'"
echo "$((T0 - 300)) m5.json note c-002" > "$C/inbox"
out="$(run_s s9)"
[[ -z "$out" ]] && pass "8 control 5 rollout guard: no input.log yet (no sender of this tree poked it): no POKE" || fail "8 rollout guard: '$out'"
echo "$(iso $((T0 - 7200))) note" > "$C/input_log"; hb idle 10800 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 7190)))\""
out="$(run_s s9)"
[[ "$out" == "POKE m5.json" ]] && pass "8 control 5: an unread file nobody poked: no hit, one POKE line" || fail "8 control 5: '$out'"
echo "$(iso $((T0 - 200))) note" > "$C/input_log"
out="$(run_s s9)"
[[ "$out" != *POKE* && "$out" != HIT* ]] && pass "8 control 5: the same file poked after it arrived: no POKE" || fail "8 control 5 poked: '$out'"
# SPL-7173 (c-326 2026-12-03 12:36Z, n=1): idle at its prompt, a poke
# refused 10 min ago, the pane frozen, but the footer counts "· 1 shell": its
# 56 min orc suite ran in the background. S9 waits for the shell, capped.
s9ctx s9bg; cp "$FX/s9-bg-shell.pane" "$C/pane"; echo "$(iso $((T0 - 600))) refused-note" > "$C/input_log"
nohit "8 S9 SPL-7173: an idle seat whose footer counts a running background shell is waiting, not stuck" s9
s9ctx s9bgc 7260 7260 7260; cp "$FX/s9-bg-shell.pane" "$C/pane"
hb idle 7260 "| .harness = \"claude\" | .turn_since = \"$(iso $((T0 - 7300)))\""
grep -q '^HIT S9 input=7260s prog=7260s pane=7260s rule=ups shells=1$' <<<"$(run_s s9)" &&
  pass "8 S9 SPL-7173 control: past WD_S9_BG_SHELL_MAX (7200 s) the same seat is a hit, naming its shells" ||
  fail "8 S9 SPL-7173 cap control: '$(run_s s9)'"
s9ctx s9bge; sed '$ s/ · 1 shell$//' "$FX/s9-bg-shell.pane" > "$C/pane"
grep -q '^HIT S9 input=600s prog=660s pane=600s rule=ups$' <<<"$(run_s s9)" &&
  pass "8 S9 SPL-7173 control: the shell ended (footer without it, the old 'still running' line kept): a hit" ||
  fail "8 S9 SPL-7173 ended control: '$(run_s s9)'"
s9ctx s9bg0; sed '$ s/ · 1 shell$/ · 0 shells/' "$FX/s9-bg-shell.pane" > "$C/pane"
grep -q '^HIT S9 input=600s prog=660s pane=600s rule=ups$' <<<"$(run_s s9)" &&
  pass "8 S9 R7 a-440 N1: a footer reading '· 0 shells' holds nothing: a hit" ||
  fail "8 S9 R7 N1: '$(run_s s9)'"
s9ctx s9w 500 660 500
nohit "8 S9 control: the poke is 500 s old, inside stuck_min" s9
s9ctx s9p 600 300 600
nohit "8 S9 control: progress 300 s ago" s9
s9ctx s9t; hb in-tool 660 "| .harness = \"claude\" | .tool = \"Bash\" | .tool_since = \"$(iso $((T0 - 700)))\""
nohit "8 S9 control: in a Bash call within its cap" s9
hb in-tool 960 "| .harness = \"claude\" | .tool = \"Bash\" | .tool_since = \"$(iso $((T0 - 960)))\""
hit "8 S9 past the tool cap counts as not in a tool" s9
s9ctx s9n
nohit "8 S9 control: no harness process (S3's case)" s9 c-900 -
# a harness with no UserPromptSubmit (grok): conditions 1-4 at 2 x stuck_min
s9ctx s9g; hb idle 660 '| .harness = "grok"'
nohit "8 S9 grok: 10 min is not enough (2 x stuck_min)" s9
s9ctx s9g2 1260 1300 1260; hb idle 1300 '| .harness = "grok"'
grep -q '^HIT S9 .*rule=2x$' <<<"$(run_s s9)" && pass "8 S9 grok: a poke 21 min ago, progress 21 min old, pane frozen: hit (rule=2x)" || fail "8 S9 grok: $(run_s s9)"
hb idle 1000 '| .harness = "grok"'
nohit "8 S9 grok control: progress after the poke" s9
# a NUL-damaged input.log line (SPL-5316; c-545 / c-528 restarted by
# S9 at 2026-11-11T00:10:18Z, input=605s, n=2): GNU date read 26 NULs +
# "<ts> note" as today 00:00:00Z, a keystroke after a base from yesterday.
# The context sits 605 s past the real midnight, since that is what date reads.
s9mid="$(date -u -d 'today 00:00' +%s)"; s9t0="$T0"; T0=$((s9mid + 605))
s9ctx s9nul 605 660 605; echo "$T0" > "$C/now"
{ printf '\0%.0s' {1..26}; printf '2026-11-10T10:08:14Z note\n'; } > "$C/input_log"
nohit "8 S9 an input.log line of 26 NULs + a ts is no keystroke at 00:00:00Z" s9
echo "$(iso "$s9mid") note" > "$C/input_log"
grep -q '^HIT S9 input=605s ' <<<"$(run_s s9)" && pass "8 S9 control: the same context with a real poke at 00:00:00Z hits" ||
  fail "8 S9 NUL control: '$(run_s s9)'"
T0="$s9t0"
# agy idle on its own timer after answering a poke (a-849 2026-10-10, n=1):
# the timer row "● [17:34:10] Wait for c-844 running" below the prompt read as
# held input (S6) and the frozen pane as stuck (S9, no heartbeat: rule 2x). The
# input file is what the watchdog parses from that screen (spl_rotate_input).
# shellcheck source=../features/spawn-agents/lib/start-check.inc.sh
source "$PROJ_ROOT/src/bash/features/spawn-agents/lib/start-check.inc.sh"
agyctx() {  # agyctx <name> <pane>: the a-849 context, with its input parsed from <pane>
  ctx "$1"; cp "$2" "$C/pane"
  spool_screen_input_box < "$C/pane" > "$C/input" || : > "$C/input"
  echo 1177 > "$C/input_age"; echo 1144 > "$C/pane_age"
  echo "$(iso $((T0 - 1200))) msg" > "$C/input_log"
}
agyctx s9agy "$FX/agy-task-row.pane"
[[ "$(cat "$C/input")" == ">" ]] && pass "8 agy: the timer row below the prompt is not input (the box reads '>')" || fail "8 agy input: '$(cat "$C/input")'"
nohit "8 agy idle on its timer, empty prompt: no S6" s6 a-849
nohit "8 agy idle on its timer, empty prompt, poke 20 min ago: no S9" s9 a-849
sed 's/^>$/> please also fix the wui/' "$FX/agy-task-row.pane" > "$T/agy-typed.pane"
agyctx s9agyt "$T/agy-typed.pane"
hit "8 agy control: a typed line on the prompt above the timer row is held input (S6)" s6 a-849
grep -q '^HIT S9 input=1200s prog=unknown pane=1144s rule=2x$' <<<"$(run_s s9 a-849)" &&
  pass "8 agy control: the same pane with a typed line still trips S9" || fail "8 agy control S9: '$(run_s s9 a-849)'"
sed 's/^\( *● \)\[17:34:10\] /\1/' "$FX/agy-task-row.pane" > "$T/agy-row.pane"
agyctx s9agyr "$T/agy-row.pane"
hit "8 agy control: only the timer row's exact shape is skipped (no clock: still held text)" s6 a-849
# --norm drops poke lines and the bottom status row; --scrub hides secrets
a="$(printf 'body\n\nstatus 08:00:01\n\n' | bash "$SIT/s9.sh" --norm)"
b="$(printf 'body\n%s\n\nstatus 08:00:31\n' ": 'SPOOL c-900: note from c-002'" | bash "$SIT/s9.sh" --norm)"
[[ "$a" == "$b" && "$a" == body* ]] && pass "8 --norm: a ticking status row and a poke echo hash the same" || fail "8 --norm: '$a' / '$b'"
b="$(printf 'body changed\n\nstatus 08:00:01\n' | bash "$SIT/s9.sh" --norm)"
[[ "$a" != "$b" ]] && pass "8 --norm control: a changed body hashes differently" || fail "8 --norm control"
# the planted values are built here, so no secret-shaped literal is in the tree
s9tok="$(printf '%s=%s' tok"en" "PLANTED$((40 + 2))x")"; s9gh="$(printf 'gh%s_%s' p PLANTEDabcdefgh12)"
out="$(printf '%s\n%s\nplain words\n' "$s9tok" "$s9gh" | bash "$SIT/s9.sh" --scrub)"
! grep -q PLANTED <<<"$out" && grep -q 'plain words' <<<"$out" && pass "8 --scrub hides a token and a key, keeps the rest" || fail "8 --scrub: $out"

# 8. S9 at tick level: hit + controls 3, 5 and 6
s9screen() {  # s9screen <pane> <clock> [extra line]
  { cat "$FX/s9-unknown-dialog.pane"; echo " log: $s9tok"; [[ -n "${3:-}" ]] && echo "$3"; echo "  ⏵⏵ bypass permissions on · $2"; } > "$T/tmux/screen.$1"
}
s9agent() {  # s9agent <id> <pid> <poke epoch>
  agent "$1" %1 "$2"
  jq -n --arg p "$(iso $(($3 - 60)))" --arg u "$(iso $(($3 - 3600)))" --arg id "$1" --argjson pid "$2" \
    '{v: 1, id: $id, pid: $pid, harness: "claude", state: "idle", ts: $p, progress_ts: $p, turn_since: $u, calls: []}' > "$S/$1/heartbeat.json"
  mkdir -p "$S/$1/lifetime"; echo "$(iso "$3") note" > "$S/$1/lifetime/input.log"
}
P=$((T0 - 630))
reset_box; s9agent c-951 4051 "$P"
s9screen %1 08:00:00
NOW=$((P + 30)) TICK=400 wd >/dev/null
s9screen %1 08:05:00 ": 'SPOOL c-951: note from c-002 (task 9b3e7d10)'"
NOW=$((P + 300)) TICK=400 wd >/dev/null
s9screen %1 08:10:30
echo "$(iso $((P + 300))) note" >> "$S/c-951/lifetime/input.log"
out="$(NOW=$((P + 630)) TICK=400 wd)"; settle
grep -q 'c-951 HIT S9 input=630s .*-> snapshot;takeover$' <<<"$out" && grep -qx 'takeover c-951 S9' "$T/takeovers" &&
  pass "8 control 6: a ticking status row and a second poke echo: still S9, snapshot + takeover" || fail "8 tick S9: $out / $(cat "$T/takeovers" 2>/dev/null)"
grep -q -- "--to orchestrator --kind note --task wd-c-951 .*$D/wd/c-951.s9.pane" "$T/sent" && grep -q wibbler "$D/wd/c-951.s9.pane" &&
  ! grep -q PLANTED "$D/wd/c-951.s9.pane" &&
  pass "8 S9 sends the orchestrator the path of a scrubbed snapshot" || fail "8 S9 note: $(cat "$T/sent" 2>/dev/null)"
[[ ! -s "$T/tmux/log" ]] && pass "8 S9 types nothing into the unknown dialog" || fail "8 S9 keys: $(cat "$T/tmux/log")"
NOW=$((P + 660)) TICK=400 wd >/dev/null; settle
[[ "$(grep -c . "$T/takeovers")" == 1 && "$(grep -c 'wd-c-951' "$T/sent")" == 1 ]] && pass "8 S9 one snapshot and one takeover per episode" || fail "8 S9 twice: $(cat "$T/takeovers") / $(cat "$T/sent")"
reset_box; s9agent c-953 4053 "$P"
s9screen %1 08:00:00
NOW=$((P + 30)) TICK=400 wd >/dev/null
sed 's/Recalibrate the flux wibbler/Recalibrating the flux wibbler/' "$FX/s9-unknown-dialog.pane" > "$T/tmux/screen.%1"
NOW=$((P + 300)) TICK=400 wd >/dev/null
out="$(NOW=$((P + 630)) TICK=400 wd)"
grep -q 'c-953 OK' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "8 control 3 (tick): the pane body changed once after the poke: no S9" || fail "8 tick control 3: $out"
# S9 held while S2 is pending (c-205 2026-10-24, n=15 ticks, SPL-3278): the
# usage limit hit on the tick S9 confirmed; S9 confirms in 1 tick, S2 in 2,
# so the seat was restarted on its limit. Its control is c-951 above (same ticks, no S2).
reset_box; s9agent c-954 4054 "$P"
s9screen %1 08:00:00
NOW=$((P + 30)) TICK=400 wd >/dev/null
s9screen %1 08:05:00 ": 'SPOOL c-954: note from c-002 (task 9b3e7d10)'"
NOW=$((P + 300)) TICK=400 wd >/dev/null
s9screen %1 08:10:30
echo "$(iso $((P + 300))) note" >> "$S/c-954/lifetime/input.log"
jq '.api_error = "Claude usage limit reached. Your limit will reset at 11pm"' "$S/c-954/heartbeat.json" > "$T/hb.json" && mv "$T/hb.json" "$S/c-954/heartbeat.json"
out="$(NOW=$((P + 630)) TICK=400 wd)"; settle
grep -q 'c-954 OK (pending S2 1/2: kind=limit heartbeat' <<<"$out" && [[ ! -s "$T/takeovers" ]] &&
  pass "8 S9 a pending S2 kind=limit holds S9 on that tick: no takeover" || fail "8 S9 over pending S2: $out / $(cat "$T/takeovers" 2>/dev/null)"
out="$(NOW=$((P + 660)) TICK=400 wd)"; settle
grep -q 'c-954 HIT S2 kind=limit .*no restart' <<<"$out" && [[ ! -s "$T/takeovers" ]] &&
  pass "8 S9 the next tick: S2 confirmed wins, no restart" || fail "8 S9 then S2: $out / $(cat "$T/takeovers" 2>/dev/null)"
# S9 held while the last turn ends waiting on an order (SPL-9180; deb
# 2026-12-22, 147 "would takeover" on c-040, holding on c-001's order for a
# release GO). The same ticks as c-951; the control's last turn ends done.
s9turn() {  # s9turn <pid> <epoch> <text>: the transcript's last turn, ended
  jq -nc --arg t "$(iso "$2")" --arg x "$3" \
    '{type: "assistant", timestamp: $t, message: {stop_reason: "end_turn", content: [{type: "text", text: $x}]}}' > "$T/tr.$1"
}
s9wait() {  # s9wait <id> <pid> <last turn text>: the c-951 ticks; prints the last tick
  reset_box; s9agent "$1" "$2" "$P"; s9turn "$2" $((P - 120)) "$3"
  s9screen %1 08:00:00
  NOW=$((P + 30)) TICK=400 wd >/dev/null
  s9screen %1 08:05:00 ": 'SPOOL $1: note from c-002 (task 9b3e7d10)'"
  NOW=$((P + 300)) TICK=400 wd >/dev/null
  s9screen %1 08:10:30
  echo "$(iso $((P + 300))) note" >> "$S/$1/lifetime/input.log"
  NOW=$((P + 630)) TICK=400 wd; settle
}
out="$(s9wait c-955 4055 "Pushed review/c-955. Holding on c-001's order for a release GO; I'm idle until it arrives.")"
grep -q "c-955 OK (S9 held: last turn waits on an order: .*release GO; I'm idle until it arrives.)" <<<"$out" && [[ ! -s "$T/takeovers" ]] &&
  pass "8 S9 a last turn that ends waiting on an order holds S9: no takeover" || fail "8 S9 over an order wait: $out / $(cat "$T/takeovers" 2>/dev/null)"
out="$(s9wait c-956 4056 "Pushed review/c-956. The tests are green and the result went to c-001.")"
grep -q 'c-956 HIT S9 input=630s .*-> snapshot;takeover$' <<<"$out" && grep -qx 'takeover c-956 S9' "$T/takeovers" &&
  pass "8 S9 control: a last turn that ends done, not waiting: S9, takeover" || fail "8 S9 order-wait control: $out / $(cat "$T/takeovers" 2>/dev/null)"

# control 5: an unread file nobody poked is poked ONCE, then the window runs
reset_box; agent c-952 %1 4052
jq -n --arg p "$(iso $((T0 - 3600)))" --arg u "$(iso $((T0 - 7190)))" '{v: 1, id: "c-952", pid: 4052, harness: "claude", state: "idle", ts: $p, progress_ts: $p, turn_since: $u, calls: []}' > "$S/c-952/heartbeat.json"
mkdir -p "$S/c-952/lifetime"; echo "$(iso $((T0 - 7200))) note" > "$S/c-952/lifetime/input.log"
echo '{"v":1,"kind":"note","from":"c-002","to":"c-952","body":"fyi"}' > "$S/c-952/inbox/h.json"
touch -d "@$((T0 - 300))" "$S/c-952/inbox/h.json"
out1="$(wd)"; out2="$(NOW=$((T0 + 30)) wd)"
grep -q 'c-952 OK (S9 poked once' <<<"$out1" && [[ "$(grep -c -- '--poke-only --from .* --to c-952' "$T/sent")" == 1 ]] && ! grep -q 'S9 poked' <<<"$out2" &&
  pass "8 control 5 (tick): no S9, the unread file poked once over two ticks" || fail "8 tick control 5: $out1 / $out2 / $(cat "$T/sent" 2>/dev/null)"
out="$(DRY=1 NOW=$((T0 + 60)) wd)"
rm -f "$D/wd/c-952.s9.poked"; out="$(DRY=1 NOW=$((T0 + 90)) wd)"
grep -q 'would poke an unpoked inbox file (dry run)' <<<"$out" && [[ "$(grep -c -- '--to c-952' "$T/sent")" == 1 ]] && pass "8 control 5: a dry run only says it would poke" || fail "8 dry poke: $out"

# 8. spool-send.sh logs a poke that reached the pane in <id>/lifetime/input.log
if command -v tmux >/dev/null; then
  SR="$T/ss"; SOCK="$T/ss.sock"; mkdir -p "$SR/c-961/inbox" "$SR/c-962/inbox"
  tmux -S "$SOCK" -f /dev/null new-session -d -s t -n home -x 200 -y 50 'sleep 600'
  p1="$(tmux -S "$SOCK" new-window -d -t t: -n c-961 -P -F '#{pane_id}' 'sleep 600')"
  p2="$(tmux -S "$SOCK" new-window -d -t t: -n c-962 -P -F '#{pane_id}' 'bash --norc')"
  p3="$(tmux -S "$SOCK" new-window -d -t t: -n c-963 -P -F '#{pane_id}' "sh -c 'cat $FX/s9-unknown-dialog.pane; sleep 600'")"
  mkdir -p "$SR/c-963/inbox"
  printf 'c-961\tclaude\t%s\t/x\t20260101T000000Z\nc-962\tclaude\t%s\t/x\t20260101T000000Z\nc-963\tclaude\t%s\t/x\t20260101T000000Z\n' "$p1" "$p2" "$p3" > "$SR/registry.tsv"
  # the panes are up: each runs its command and c-963 shows its dialog (SPL-5525)
  pane_cmd() { tmux -S "$SOCK" display -p -t "$1" '#{pane_current_command}' 2>/dev/null; }
  panes_up() { [[ "$(pane_cmd "$p1")" == sleep && "$(pane_cmd "$p2")" == bash ]] && [[ "$(tmux -S "$SOCK" capture-pane -p -t "$p3" 2>/dev/null)" == *[![:space:]]* ]]; }
  wait_event 10 panes_up || fail "8 the tmux panes did not come up: $(pane_cmd "$p1") $(pane_cmd "$p2")"
  ssend() { env -u TMUX -u TMUX_PANE -u SPOOL_AGENT_ID -u SPOOL_BOX_ENV SPOOL_TEST=1 SPOOL_ROOT="$SR" SPOOL_TMUX_SOCKET="$SOCK" \
    SPOOL_BOX_USER="$(id -un)" SPOOL_AGENT_USER="$(id -un)" SPOOL_BOX_TAG="" \
    bash "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/spool-send.sh" --poke-only --from c-900 --to "$1" >/dev/null 2>&1; }
  ssend c-961; r1=$?; ssend c-962; r2=$?; ssend c-963; r3=$?
  [[ "$r1" == 0 ]] && grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z poke$' "$SR/c-961/lifetime/input.log" &&
    pass "8 spool-send.sh: a poke shown in the pane appends '<ts> poke' to input.log" || fail "8 input.log: rc=$r1 $(cat "$SR/c-961/lifetime/input.log" 2>&1)"
  [[ "$r2" != 0 && ! -e "$SR/c-962/lifetime/input.log" ]] && pass "8 spool-send.sh control: a poke refused (bare shell, rc=$r2) logs nothing" || fail "8 input.log control: rc=$r2"
  [[ "$r3" == 6 ]] && grep -qE '^[0-9T:Z-]+ refused-poke$' "$SR/c-963/lifetime/input.log" 2>/dev/null &&
    pass "8 spool-send.sh: the frozen dialog's cursor row refuses the poke (rc=6), logged as refused-poke" || fail "8 refused: rc=$r3 $(cat "$SR/c-963/lifetime/input.log" 2>&1)"
  tmux -S "$SOCK" kill-server 2>/dev/null || true
else
  echo "SKIP 8 spool-send.sh input.log: no tmux on this box"
fi

# 9. a dead seat: expected seats are checked with no window and no process
reset_box; rm -rf "$S/agents" "$S/peer/seats"; mkdir -p "$S/agents"
printf 'LEASE_ORCH=c-001\nLEASE_MASTER=c-002\n' > "$D/lease.conf"
echo '{"id":"c-003","session_name":"c-003@box1"}' > "$S/agents/c-003.json"
echo '{"id":"c-002","session_name":"c-002@box2"}' > "$S/agents/c-002.json"
echo '{"id":"c-005","session_name":"c-005@box1"}' > "$S/agents/c-005.json"
echo '{"id":"c-004","session_name":"c-004@box2"}' > "$S/agents/c-004.json"
echo "c-004 claude" > "$S/peer/seats"
printf 'c-001\tclaude\t%%71\t/tmp\t20270115T070000Z\nc-950\tclaude\t%%72\t/tmp\t20270115T070000Z\nc-951\tclaude\t%%73\t/tmp\t20270115T070000Z\n' > "$S/registry.tsv"
mkdir -p "$S/c-951/lifetime"; touch -d "@$((T0 - 60))" "$S/c-951/lifetime/done"
mkdir -p "$S/c-003/inbox"; touch -d "@$((T0 - 900))" "$S/c-003/inbox/m1.json"
NOW=$T0 out1="$(wd)"; NOW=$((T0 + 30)) out2="$(wd)"; settle
[[ "$(cut -f1 "$D/wd/tick/agents" | tr '\n' ' ')" == "c-001 c-002 c-003 c-004 " ]] && grep -qx "c-001	-	-" "$D/wd/tick/agents" &&
  pass "9 the expected seats are listed with no window and no process (lease.conf, peer/seats, this box's seat record)" ||
  fail "9 expected: $(tr '\n' ';' < "$D/wd/tick/agents")"
grep -q 'c-001 OK (pending S3 1/2: pane %71 is gone, registry row open' <<<"$out1" && grep -q 'c-001 HIT S3 .*-> takeover$' <<<"$out2" &&
  grep -qx 'takeover c-001 S3' "$T/takeovers" && pass "9 a dead seat (row open, window and process gone): S3, then a takeover" || fail "9 dead seat: $out1 / $out2"
grep -qE 'c-95[01]' <<<"$out2$(cat "$T/takeovers")" && fail "9 a lane was checked: $out2" ||
  pass "9 control: a lane with an open row (c-950) and a finished one (c-951) are not checked: nothing resurrected"
grep -q 'c-005' "$D/wd/tick/agents" && fail "9 a lane's record c-005 was listed" || pass "9 control: a lane id's record is no seat record"
grep -q '^c-003 OK$' <<<"$out2" && ! grep -q 'takeover c-003' "$T/takeovers" &&
  pass "9 control: an expected seat with no open row and a waiting inbox: OK (S3 alone, no S1)" || fail "9 S1 on a windowless seat: $out2"
# the retry: the stub takeover never starts a session, so S3 hits on
reset_box; rm -rf "$S/agents" "$S/peer/seats" "$S/registry.tsv"; agent c-960 %1 -
TICK=2000 NOW=$T0 wd >/dev/null; TICK=2000 NOW=$((T0 + 30)) wd >/dev/null; settle
out="$(TICK=2000 NOW=$((T0 + 90)) wd)"
grep -q 'c-960 HIT S3 .*-> takeover done 60s ago' <<<"$out" && [[ "$(grep -c . "$T/takeovers")" == 1 ]] &&
  pass "9 control: within WD_TAKEOVER_RETRY of a takeover nothing is retried" || fail "9 no early retry: $out / $(cat "$T/takeovers")"
out="$(TICK=2000 NOW=$((T0 + 330)) wd)"; settle
grep -q 'c-960 HIT S3 .*-> takeover$' <<<"$out" && [[ "$(grep -c . "$T/takeovers")" == 2 ]] && grep -q 'TAKEOVER-FAILED c-960 S3: still no live session 300s' "$D/wd.log" &&
  pass "9 a takeover whose session is dead again 300 s later: failed, retried in the same episode" || fail "9 retry: $out / $(cat "$T/takeovers")"
out="$(RESTART_MAX_PER_HOUR=2 TICK=2000 NOW=$((T0 + 630)) wd)"; settle
grep -q 'c-960 HIT S3 .*takeover not done: held out: 2 restarts' <<<"$out" && [[ "$(grep -c . "$T/takeovers")" == 2 ]] &&
  [[ "$(grep -c -- '--to orchestrator --kind note --ask blocker --task wd-c-960' "$T/sent")" == 1 ]] && [[ -s "$D/wd/c-960.heldout" ]] &&
  pass "9 the third in an hour: held out, ONE blocker to the orchestrator" || fail "9 cap: $out / $(cat "$T/sent" 2>/dev/null)"
out="$(RESTART_MAX_PER_HOUR=2 TICK=2000 NOW=$((T0 + 960)) wd)"
grep -q 'c-960 HIT S3 .*would takeover (held out' <<<"$out" && [[ "$(grep -c -- '--kind note --ask blocker --task wd-c-960' "$T/sent")" == 1 ]] &&
  pass "9 held out: no loop, no second blocker" || fail "9 after cap: $out"

# 10. mistral (spec 110 T013b) at tick level
mreset() { reset_box; rm -rf "$S"/m-*; }
# the pid lookup counts "Vibe CLI" (two words in ps); control: another comm
mreset; agent m-970 %1 4070 "Vibe CLI"
out="$(wd)"
grep -qx "m-970	4070	%1" "$D/wd/tick/agents" && grep -q '^m-970 OK' <<<"$out" && grep -qx '4070 [0-9]* 3600 vibe' "$D/wd/tick/ps" &&
  pass "10 an m- lane whose harness reads 'Vibe CLI' is checked with its pid (dump comm vibe)" || fail "10 vibe pid: $(cat "$D/wd/tick/agents") / $out"
mreset; agent m-971 %1 4071 python3
out="$(wd)"
grep -qx "m-971	-	%1" "$D/wd/tick/agents" && grep -q 'm-971 OK (pending S3 1/2' <<<"$out" &&
  pass "10 control: the same lane under another comm has no harness pid (S3 pending)" || fail "10 vibe control: $(cat "$D/wd/tick/agents") / $out"
# a dead key: S2 kind=auth, no restart over 4 ticks (a job waits 300 s too),
# ONE blocker to the dispatch lease holder
mreset; agent m-972 %1 4072 "Vibe CLI" 3600 "$MF/pane-mistral-auth.txt"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-972","body":"do"}' > "$S/m-972/inbox/j.json"; touch -d "@$((T0 - 300))" "$S/m-972/inbox/j.json"
echo "c-002@box1 $T0" > "$D/lease"
for k in 0 1 2 3; do NOW=$((T0 + 30 * k)) out="$(wd)"; done; settle
grep -q 'm-972 HIT S2 kind=auth pane: Invalid API key' <<<"$out" && pass "10 vibe's dead key: HIT S2 kind=auth" || fail "10 auth: $out"
[[ ! -s "$T/takeovers" ]] && pass "10 an auth lane is left alone: no respawn in 4 ticks, a job waiting" || fail "10 auth took over: $(cat "$T/takeovers")"
[[ "$(grep -c -- '--to c-002@box1 --kind note --task wd-m-972' "$T/sent")" == 1 ]] && grep -q 'API key is refused' "$T/sent" &&
  pass "10 ONE blocker to the dispatcher (the lease holder)" || fail "10 auth blocker: $(cat "$T/sent" 2>/dev/null)"
grep -q '^HIT S2 kind=auth ' "$D/wd/ctx/m-972/out.s2" && pass "10 ctx/m-972/out.s2 carries 'HIT S2 kind=auth' (lane-mix's read)" || fail "10 out.s2: $(cat "$D/wd/ctx/m-972/out.s2" 2>/dev/null)"
mreset; agent m-973 %1 4073 "Vibe CLI" 3600 "$MF/pane-mistral-auth.txt"
for k in 0 1; do NOW=$((T0 + 30 * k)) wd >/dev/null; done; settle
grep -q -- '--to orchestrator --kind note --ask blocker --task wd-m-973' "$T/sent" && pass "10 control: no dispatch lease: the blocker goes to the orchestrator" || fail "10 no lease: $(cat "$T/sent" 2>/dev/null)"
# spec 132: agy's kind=auth is a missing login, not a refused key. The same
# shape as m-972 (4 ticks, one blocker, no restart), the wording differs.
reset_box; rm -rf "$S"/a-*
agent a-980 %1 4080 agy 3600 "$FX/s2-agy-login.pane"
echo '{"v":1,"kind":"task","from":"c-002","to":"a-980","body":"do"}' > "$S/a-980/inbox/j.json"; touch -d "@$((T0 - 300))" "$S/a-980/inbox/j.json"
echo "c-002@box1 $T0" > "$D/lease"
for k in 0 1 2 3; do NOW=$((T0 + 30 * k)) out="$(wd)"; done; settle
grep -q 'a-980 HIT S2 kind=auth pane: You are currently not signed in' <<<"$out" && pass "10 agy's missing login: HIT S2 kind=auth" || fail "10 agy auth: $out"
[[ ! -s "$T/takeovers" ]] && pass "10 an agy auth lane is left alone: no respawn" || fail "10 agy auth took over: $(cat "$T/takeovers")"
[[ "$(grep -c -- '--to c-002@box1 --kind note --task wd-a-980' "$T/sent")" == 1 ]] && grep -q 'login required (agy)' "$T/sent" &&
  grep -q 'The owner logs in' "$T/sent" && ! grep -q 'API key is refused' "$T/sent" && ! grep -q 're-keys' "$T/sent" &&
  pass "10 ONE blocker says login required (agy), not a refused key" || fail "10 agy blocker: $(cat "$T/sent" 2>/dev/null)"
# the idle mid-task lane of m-595: no file, empty prompt, a job unread; it rings
mreset; agent m-974 %1 4074 "Vibe CLI"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-974","body":"do"}' > "$S/m-974/inbox/j.json"; touch -d "@$((T0 - 130))" "$S/m-974/inbox/j.json"
out="$(wd)"
grep -q 'm-974 HIT S1 age=130 .*-> ring' <<<"$out" && grep -q -- '--poke-only --from .* --to m-974' "$T/sent" &&
  pass "10 an idle m- lane with an unread job rings" || fail "10 ring: $out"
# a tool runs (heartbeat working + tool + tool_since: a prompt queued behind
# the call; its pid the Vibe CLI pid): S1 HELD, never taken over
mreset; agent m-975 %1 4075 "Vibe CLI"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-975","body":"do"}' > "$S/m-975/inbox/j.json"; touch -d "@$((T0 - 400))" "$S/m-975/inbox/j.json"
jq -n --arg p "$(iso $((T0 - 600)))" --arg s "$(iso $((T0 - 120)))" \
  '{v: 1, id: "m-975", harness: "mistral", pid: 4075, state: "working", ts: $s, progress_ts: $p, tool: "bash", tool_since: $s, calls: []}' > "$S/m-975/heartbeat.json"
for k in 0 1; do NOW=$((T0 + 30 * k)) out="$(wd)"; done; settle
grep -q '^m-975 OK' <<<"$out" && grep -q '^S1 HELD tool=bash' "$D/wd/ctx/m-975/out.s1" && [[ ! -s "$T/takeovers" ]] && pass "10 a vibe lane in a tool call (heartbeat pid = Vibe CLI pid) is not taken over" || fail "10 held: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-976 %1 4076 "Vibe CLI"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-976","body":"do"}' > "$S/m-976/inbox/j.json"; touch -d "@$((T0 - 400))" "$S/m-976/inbox/j.json"
jq -n --arg p "$(iso $((T0 - 600)))" --arg s "$(iso $((T0 - 120)))" \
  '{v: 1, id: "m-976", harness: "mistral", pid: 9999, state: "working", ts: $s, progress_ts: $p, tool: "bash", tool_since: $s, calls: []}' > "$S/m-976/heartbeat.json"
out="$(wd)"; settle
# SPL-4015: a heartbeat whose .pid is another process's is not read at all
# (progress unknown: S1 rings, the g-366 rule), so it cannot hold either
grep -q '^m-976 HIT S1 ' <<<"$out" && ! grep -q '^S1 HELD' "$D/wd/ctx/m-976/out.s1" && [[ ! -e "$D/wd/ctx/m-976/heartbeat" ]] &&
  pass "10 control: the heartbeat of another pid is not read and does not hold: S1 hits" || fail "10 hold control: $out"
# m-617 / m-618 (c-001@sat 2026-10-09): a Stop mid-plan, the prompt idle, the
# inbox empty. A wake at 130 s; the wake starts no turn: taken over at 250 s
vhb() {  # vhb <id> <pid> <progress epoch> <ts epoch>: vibe's heartbeat after a Stop
  jq -n --arg p "$(iso "$3")" --arg s "$(iso "$4")" --argjson pid "$2" --arg id "$1" \
    '{v: 1, id: $id, harness: "vibe", pid: $pid, event: "Stop", state: "idle", ts: $s, progress_ts: $p, tool: null, tool_since: null, calls: []}' > "$S/$1/heartbeat.json"
}
mreset; agent m-977 %1 4077 "Vibe CLI" 3600 "$FX/vibe-idle-plan.pane"; vhb m-977 4077 $((T0 - 130)) $((T0 - 110))
out="$(wd)"
grep -q 'm-977 HIT S1 age=130 plan ▶ 1/7 .*-> ring$' <<<"$out" && grep -q -- '--poke-only --from .* --to m-977' "$T/sent" && [[ ! -s "$T/takeovers" ]] &&
  pass "10 an idle vibe lane with its plan open, inbox empty: woken at 130 s" || fail "10 plan wake: $out"
vhb m-977 4077 $((T0 - 130)) $((T0 + 20))
NOW=$((T0 + 120)) out="$(wd)"; settle
grep -qx 'takeover m-977 S1' "$T/takeovers" && grep -q 'm-977 HIT S1 age=250 plan ' <<<"$out" &&
  pass "10 the wake started no turn (a Stop, no progress): taken over at 250 s" || fail "10 plan takeover: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-978 %1 4078 "Vibe CLI" 3600 "$FX/vibe-idle-plan.pane"; vhb m-978 4078 $((T0 - 130)) $((T0 - 110))
wd >/dev/null; vhb m-978 4078 $((T0 + 100)) $((T0 + 110))
NOW=$((T0 + 120)) out="$(wd)"; settle
grep -q '^m-978 OK' <<<"$out" && [[ ! -s "$T/takeovers" ]] && pass "10 control: the wake started a turn (progress after the ring): OK, no takeover" || fail "10 plan control: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-979 %1 4079 "Vibe CLI" 3600 "$FX/vibe-idle-done.pane"; vhb m-979 4079 $((T0 - 600)) $((T0 - 590))
out="$(wd)"; settle
grep -q '^m-979 OK' <<<"$out" && [[ ! -s "$T/sent" && ! -s "$T/takeovers" ]] && pass "10 control: the same lane with its list complete: no wake, no takeover" || fail "10 done control: $out"
# SPL-3737: a standing seat (lifetime/standing, the lane rotation's marker)
# idle on its monitor plan, inbox empty, 300 s since progress: no ring, no
# takeover. Control: a job in its inbox, the same seat is taken over as before
mreset; agent m-980 %1 4080 "Vibe CLI" 3600 "$FX/vibe-idle-monitor.pane"; vhb m-980 4080 $((T0 - 300)) $((T0 - 290))
mkdir -p "$S/m-980/lifetime"; : > "$S/m-980/lifetime/standing"
out="$(wd)"; settle
grep -q '^m-980 OK' <<<"$out" && [[ ! -s "$T/sent" && ! -s "$T/takeovers" ]] && grep -q '^S1 IDLE standing seat' "$D/wd/ctx/m-980/out.s1" &&
  pass "10 a standing seat idle on its monitor plan, inbox empty: no ring, no takeover" || fail "10 standing: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; agent m-981 %1 4081 "Vibe CLI" 3600 "$FX/vibe-idle-monitor.pane"; vhb m-981 4081 $((T0 - 300)) $((T0 - 290))
mkdir -p "$S/m-981/lifetime"; : > "$S/m-981/lifetime/standing"
echo '{"v":1,"kind":"task","from":"c-002","to":"m-981","body":"do"}' > "$S/m-981/inbox/j.json"; touch -d "@$((T0 - 30))" "$S/m-981/inbox/j.json"
out="$(wd)"; settle
grep -qx 'takeover m-981 S1' "$T/takeovers" && grep -q 'm-981 HIT S1 age=300 plan ' <<<"$out" &&
  pass "10 control: the standing seat with a job in its inbox is taken over as before" || fail "10 standing control: $out / $(cat "$T/takeovers" 2>/dev/null)"
# SPL-3737: a lane idling for its verdict: its result to c-001 is in its
# outbox, no job came after it (a rotation ACK to itself is no job, an older
# archived task is before it): no ring, no takeover. Control: a send-back
# archived after the result, the lane is taken over as before
rw_lane() {  # rw_lane <id> <pid>: an idle vibe lane on its plan, its result out at T0-400
  agent "$1" %1 "$2" "Vibe CLI" 3600 "$FX/vibe-idle-plan.pane"; vhb "$1" "$2" $((T0 - 300)) $((T0 - 290))
  mkdir -p "$S/$1/outbox" "$S/$1/archive"
  echo '{"v":1,"kind":"task","from":"c-001","to":"'"$1"'","task_id":"dispatch-1d76d339","body":"do"}' > "$S/$1/archive/a.json"
  echo '{"v":1,"kind":"result","from":"'"$1"'","to":"c-001@box1","task_id":"dispatch-1d76d339","body":"landed"}' > "$S/$1/outbox/r.json"
  echo '{"v":1,"kind":"result","from":"'"$1"'","to":"'"$1"'","task_id":"lane-rotate-x","body":"ACK rotation"}' > "$S/$1/outbox/s.json"
  echo '{"v":1,"kind":"result","from":"'"$1"'","to":"'"$1"'","task_id":"lane-rotate-x","body":"ACK rotation"}' > "$S/$1/archive/s.json"
  touch -d "@$((T0 - 3000))" "$S/$1/archive/a.json"; touch -d "@$((T0 - 400))" "$S/$1/outbox/r.json"
  touch -d "@$((T0 - 100))" "$S/$1/outbox/s.json" "$S/$1/archive/s.json"
}
mreset; rw_lane m-982 4082
out="$(wd)"; settle
grep -q '^m-982 OK' <<<"$out" && [[ ! -s "$T/sent" && ! -s "$T/takeovers" ]] && grep -q '^S1 IDLE result sent .*dispatch-1d76d339' "$D/wd/ctx/m-982/out.s1" &&
  pass "10 a lane idle on its plan with its result out and no later job: no ring, no takeover" || fail "10 result wait: $out / $(cat "$T/takeovers" 2>/dev/null)"
mreset; rw_lane m-983 4083
echo '{"v":1,"kind":"reject","from":"c-001","to":"m-983","task_id":"dispatch-1d76d339","body":"SEND-BACK"}' > "$S/m-983/archive/b.json"; touch -d "@$((T0 - 200))" "$S/m-983/archive/b.json"
out="$(wd)"; settle
grep -qx 'takeover m-983 S1' "$T/takeovers" && grep -q 'm-983 HIT S1 age=300 plan ' <<<"$out" &&
  pass "10 control: a send-back archived after the result, the lane is taken over as before" || fail "10 result-wait control: $out / $(cat "$T/takeovers" 2>/dev/null)"

# 11. S2 kind=limit: one wake once the reset + WD_LIMIT_GRACE passed
L0="$(date -u -d 2026-10-08T20:13:47Z +%s)"; LR="$(date -u -d 2026-10-08T22:50:00Z +%s)"
limit_pane() { printf '● Routed.\n\n  ⎿  Usage limit reached · %s\n\n────\n❯ %s\n────\n' "$1" "${2:-}" > "$T/limit.pane"; }
# at <epoch>: a tick at <epoch> of a loop that ticked all along (no resume grace)
at() { mkdir -p "$D/wd"; echo $(( $1 - 30 )) > "$D/wd/last.tick"; NOW=$1 wd; }
wakes() { cat "$T/sent" 2>/dev/null | grep -c -- "--poke-only --from .* --to $1\$" || true; }
reset_box; limit_pane 'resets 1:50am (Europe/Helsinki)'; agent c-980 %1 4080 claude 3600 "$T/limit.pane"
at $L0 >/dev/null; out="$(at $((L0 + 30)))"
grep -q 'c-980 HIT S2 kind=limit .*-> not able until the reset 2026-10-08T22:50:00Z + 120s; no restart; blocker$' <<<"$out" &&
  [[ "$(cat "$D/wd/c-980.ep.S2.reset")" == "$LR" ]] && pass "11 1:50am (Europe/Helsinki) on 2026-10-08 is 22:50Z, stored once" || fail "11 tz: $out / $(cat "$D/wd/c-980.ep.S2.reset" 2>/dev/null)"
[[ "$(grep -c -- '--to orchestrator --kind note --ask blocker --task wd-c-980 --body WATCHDOG (093 S2 kind=limit): c-980 is on its usage limit until 2026-10-08T22:50:00Z' "$T/sent")" == 1 ]] &&
  pass "11 ONE blocker to the orchestrator names the seat and the reset" || fail "11 blocker: $(cat "$T/sent" 2>/dev/null)"
out="$(at $((LR + 60)))"
[[ "$(wakes c-980)" == 0 ]] && grep -q 'c-980 HIT S2 .*not able until the reset' <<<"$out" && pass "11 (a) reset + 60 s (under the 120 s grace): no wake" || fail "11 (a): $out / $(cat "$T/sent" 2>/dev/null)"
out="$(DRY=1 at $((LR + 130)))"
[[ "$(wakes c-980)" == 0 ]] && grep -q 'c-980 HIT S2 .*would wake (dry run)' <<<"$out" && pass "11 a dry run past the grace only says 'would wake'" || fail "11 dry: $out"
out="$(at $((LR + 130)))"
[[ "$(wakes c-980)" == 1 ]] && grep -q 'c-980 HIT S2 .*-> wake$' <<<"$out" && ! grep -q C-c "$T/tmux/log" 2>/dev/null &&
  [[ ! -s "$T/takeovers" ]] && pass "11 (b) reset + 130 s, still on the limit: ONE wake (a ring, no takeover)" || fail "11 (b): $out / $(cat "$T/sent" 2>/dev/null)"
out="$(at $((LR + 160)))"
[[ "$(wakes c-980)" == 1 ]] && grep -q 'c-980 HIT S2 .*wake done 30s ago' <<<"$out" && pass "11 (b) the next tick: no second wake" || fail "11 (b) twice: $out"
cp "$FX/idle.pane" "$T/tmux/screen.%1"
at $((LR + 190)) >/dev/null
[[ ! -e "$D/wd/c-980.ep.S2.reset" && ! -e "$D/wd/c-980.ep.S2.wake" ]] && pass "11 the episode's end clears the stored reset and the wake flag" || fail "11 episode end: $(echo "$D/wd"/c-980.*)"
# a box holding text is cleared first (S6's repoke shape: C-c, then ring)
reset_box; limit_pane 'resets 1:50am (Europe/Helsinki)'; agent c-981 %1 4081 claude 3600 "$T/limit.pane"; echo 'half a line' > "$T/tmux/input.%1"
for n in $L0 $((L0 + 30)) $((LR + 130)); do out="$(at "$n")"; done
[[ "$(wakes c-981)" == 1 ]] && grep -qx 'keys %1 C-c' "$T/tmux/log" && pass "11 a box holding text: C-c, then the wake" || fail "11 repoke: $out / $(cat "$T/tmux/log" 2>/dev/null)"
# the same on a COOKED pane tty (isig: su --pty left so after a SIGSTOP,
# c-893 2026-12-08, SPL-7530): C-c there is SIGINT to su, which ends the
# seat. No key, no ring, the message stays; the verdict says why.
reset_box; limit_pane 'resets 1:50am (Europe/Helsinki)'; agent c-984 %1 4084 claude 3600 "$T/limit.pane"; echo 'half a line' > "$T/tmux/input.%1"
echo 'speed 38400 baud; line = 0; isig icanon iexten echo' > "$T/tmux/tty.%1"
for n in $L0 $((L0 + 30)) $((LR + 130)); do out="$(at "$n")"; done
rm -f "$T/tmux/tty.%1"
[[ "$(wakes c-984)" == 0 ]] && ! grep -q C-c "$T/tmux/log" 2>/dev/null && grep -q 'c-984 HIT S2 .*wake not done: pane %1 tty is not raw' <<<"$out" &&
  pass "11 a box holding text on a cooked tty (isig): no C-c, no ring, the verdict says why" || fail "11 cooked repoke: $out / $(cat "$T/tmux/log" 2>/dev/null)"
# (c) an unreadable reset: a bounded back-off (WD_LIMIT_BACKOFF, 3600 s from
# the episode's first tick), then the ONE wake; one wd.log line names the text
reset_box; limit_pane 'resets 1:50am (Mars/Base)'; agent c-982 %1 4082 claude 3600 "$T/limit.pane"
for n in $L0 $((L0 + 30)) $((L0 + 3600)); do out="$(at "$n")"; done
B0="$(date -u -d "@$((L0 + 30 + 3600))" +%FT%TZ)"
[[ "$(wakes c-982)" == 0 ]] && grep -q "c-982 HIT S2 kind=limit .*-> not able until the reset $B0 (back-off: no reset time read) + 120s; no restart; blocker done " <<<"$out" &&
  pass "11 (c) an unreadable reset (an unknown zone): no wake inside the back-off" || fail "11 (c) back-off: $out"
for n in $((L0 + 3800)) $((L0 + 86400)); do out="$(at "$n")"; done
[[ "$(wakes c-982)" == 1 ]] && [[ ! -s "$T/takeovers" ]] &&
  [[ "$(cat "$D/wd.log"* | grep -c "LIMIT-RESET-UNREAD c-982: .*resets 1:50am (Mars/Base).*back-off 3600s")" == 1 ]] &&
  pass "11 (c) ... ONE wake past the back-off + grace, none later in the day, no takeover, ONE wd.log line naming the text" || fail "11 (c): $out / $(cat "$D/wd.log"* | grep LIMIT)"
# (d) agy's quota banner (SPL-3022): "Resets in 13h53m38s." is relative, read
# from the tick that first sees it; ONE blocker names that reset, no takeover
reset_box; rm -rf "$S"/a-*; agent a-981 %1 4081 agy 3600 "$FX/s2-agy-quota.pane"
at $L0 >/dev/null; out="$(at $((L0 + 30)))"
AQ=$(( L0 + 30 + 13 * 3600 + 53 * 60 + 38 ))
grep -q 'a-981 HIT S2 kind=limit pane: Individual quota reached, Resets in 13h53m38s\. .*not able until the reset' <<<"$out" &&
  [[ "$(cat "$D/wd/a-981.ep.S2.reset" 2>/dev/null)" == "$AQ" ]] && [[ ! -s "$T/takeovers" ]] &&
  [[ "$(grep -c -- "--kind note --ask blocker --task wd-a-981 --body WATCHDOG (093 S2 kind=limit): a-981 is on its usage limit until $(date -u -d "@$AQ" +%FT%TZ):" "$T/sent")" == 1 ]] &&
  pass "11 (d) agy's 'Resets in 13h53m38s' is the tick + 50018 s, ONE blocker, no takeover" || fail "11 (d) agy quota: $out / $(cat "$D/wd/a-981.ep.S2.reset" 2>/dev/null) / $(cat "$T/sent" 2>/dev/null)"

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
