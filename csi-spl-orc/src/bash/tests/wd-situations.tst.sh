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
#  Split (SPL-9086, no file over ~120 s): cases 8..11 are in
#  wd-situations-stuck.tst.sh and 12..16 in wd-situations-limits.tst.sh;
#  each copies this preamble and the helpers it calls.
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


grep -q ERR-TRAP "$T/all.out" && fail "no tick may fire ./run's ERR trap: $(grep -m3 ERR-TRAP "$T/all.out")" || pass "no tick fired ./run's ERR trap"

echo "wd-situations: $fails failure(s)"
exit $(( fails > 0 ))
